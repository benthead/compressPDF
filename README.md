# Compress PDF

A self-contained macOS app (Apple Silicon, macOS 13+) that compresses PDFs with
Ghostscript. It is the GUI equivalent of:

```sh
gs -sDEVICE=pdfwrite -dCompatibilityLevel=1.4 -dPDFSETTINGS=/ebook \
   -dNOPAUSE -dBATCH -sOutputFile=out.pdf in.pdf
```

It also has these export options:

- **Quality presets**: Screen, eBook (default), Printer, Prepress, Default; **compatibility** 1.4–2.0 (default 2.0, the current PDF standard).
- **Optimize Images for Screen**: 72 dpi JPEG for colour and grey images.
- **Create PDF/A**: PDF/A-1b, 2b or 3b.
- **Create Linearized PDF** (Fast Web View).
- **Embed selectable text (OCR)**:
  - **Apple Vision**: adds an invisible text layer and keeps pages as vectors, with links and forms intact.
  - **Tesseract**: rasterizes each page and adds a text layer.
- Batch processing (drag in files or folders), a preview with before/after sizes, and Replace Original (the original goes to the Trash).
- **Size estimates before compressing**, for each file and in total, updated whenever you change a setting that affects size.

Everything it needs is inside the app. It does not depend on Homebrew or on any libraries installed on the recipient's Mac.

## Download

Get the signed and notarized app from the [Releases](https://github.com/benthead/compressPDF/releases) page: open the `.dmg` and drag **Compress PDF** to Applications.

## Command line

The same binary also works headless:

```sh
"/Applications/Compress PDF.app/Contents/MacOS/CompressPDF" in.pdf out.pdf \
    [--quality ebook] [--compat 2.0] [--screen-images] [--linearize] \
    [--pdfa 1|2|3] [--ocr vision|tesseract] [--lang eng,fra] [--ocr-all-pages] [--estimate]
```

`--estimate` prints the predicted size without writing anything.

A drop-in replacement for the Linux `compressPdf` script:

```sh
alias compressPdf='"/Applications/Compress PDF.app/Contents/MacOS/CompressPDF"'
```

## Inside the bundle

| Path | What |
|---|---|
| `Contents/MacOS/CompressPDF` | SwiftUI app + CLI |
| `Contents/Helpers/gs` | Ghostscript 10.08.1, static, with built-in Tesseract/Leptonica. PostScript resources, URW fonts and ICC profiles are compiled in. |
| `Contents/Helpers/qpdf` | qpdf 12.4.4, static (linearization, and merging the OCR text layer) |
| `Contents/Resources/tessdata` | Tesseract language data (tessdata_fast) |
| `Contents/Resources/Licenses` | Licences and the source offer for every bundled component |

Every executable links only `/usr/lib` and `/System` libraries; `build-app.sh` enforces this.

### Why qpdf as well as Ghostscript

- Ghostscript's `-dFastWebView` writes hint tables that `qpdf --check-linearization` and macOS both reject, so linearization is done with `qpdf --linearize --newline-before-endstream`. The second flag keeps PDF/A files compliant.
- The Apple Vision text layer is written as a separate text-only PDF and merged with `qpdf --overlay`, so the original page content is never redrawn.

### PDF/A and selectable text

Ghostscript's PDF/A mode drops the Unicode mapping of TrueType fonts that macOS embeds (Pages, Print to PDF and so on). Text stays visible but can no longer be selected or searched. For PDF/A the app therefore passes `-sUseOCR=AsNeeded`, which lets Ghostscript rebuild the mapping with its built-in Tesseract. If text is still lost, the app warns about that file.

### Size estimates

- Documents of up to 8 pages are compressed in full in the background, so their estimate matches the result almost exactly.
- For longer documents, qpdf reports how much data each page holds, and pages are sorted into six groups by that. Two nested samples are then compressed with the same settings:
  - one page from each group;
  - two pages from each group.

  The difference between the two gives the cost of an average page. The rest is the fixed cost of fonts and other shared resources, and the total is extrapolated from both.

  Grouping by data size means photo pages are always sampled, however the document is laid out.
- In testing, estimates were within about 4% for documents with distinct pages and about 11% for mixed photo/text documents. Documents that repeat the same image on many pages compress better than estimated, because Ghostscript stores identical images once.
- OCR is not included in estimates.

### PDF 1.4 and modern colour profiles

PDF 1.4 cannot store ICC v4 colour profiles, such as the Display P3 profile in iPhone photos and Mac screenshots. With the colour-preserving presets (Printer, Prepress, Default), Ghostscript then re-renders such images at 720 dpi, which made one 8.8 MB test file grow to 357 MB. With those presets, the app therefore writes PDF 1.5 instead of 1.4, and the options panel says so. Screen, eBook and PDF/A convert colours, so they are unaffected and keep 1.4. The default is PDF 2.0, so this only matters if you choose 1.4 yourself; the Compatibility tooltip warns about it.

## Building

Requirements: Xcode 15+ (or its command-line tools) and CMake (for qpdf).

```sh
scripts/build-app.sh                 # -> build/Compress PDF.app (ad-hoc signed, for local use)
scripts/smoke-test.sh                # end-to-end test of the built bundle
swift test                           # unit tests for the argument builder
```

The first build downloads and checks (SHA-256) the Ghostscript, qpdf and libjpeg-turbo sources into `vendor/src`, then builds them in a clean environment. Later builds reuse `vendor/`. Use `FORCE=1 scripts/build-ghostscript.sh` to rebuild.

Variables for `build-app.sh`:
- `VERSION`
- `BUNDLE_ID`: set this to your own reverse-DNS id.
- `TESS_LANGS`: Tesseract languages to bundle; default `eng fra deu spa ita por`.

`smoke-test.sh` also checks PDF/A compliance if `verapdf` is installed (`brew install verapdf`).

For development, `swift run CompressPDF` finds the tools in `vendor/`. Set `COMPRESSPDF_KEEP_WORK=1` to keep each job's intermediate files.

## Releasing (Developer ID + notarization)

One-time setup:
1. Join the Apple Developer Program and create a **Developer ID Application** certificate (Xcode > Settings > Accounts > Manage Certificates).
2. Create an app-specific password at appleid.apple.com, then store the credentials:
   ```sh
   xcrun notarytool store-credentials CompressPDF-notary --apple-id you@example.com --team-id TEAMID
   ```

Each release:

```sh
DEVID="Developer ID Application: Your Name (TEAMID)" \
VERSION=1.0.0 BUNDLE_ID=com.yourdomain.CompressPDF \
scripts/release.sh --dmg
```

This builds the app and signs both helpers and the app with the hardened runtime. It then notarizes and staples the app, and leaves `dist/CompressPDF-<version>.zip`, the optional `.dmg`, and the exact Ghostscript source tarball in `dist/`.

## Licence

Copyright (C) 2026 John Benson

This program is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It is distributed WITHOUT ANY WARRANTY; see `LICENSE` for details.

Ghostscript is licensed under the **GNU AGPL v3**, so this app is AGPL-3.0 too. When you distribute the app:
- also offer its source, meaning this repository including the build scripts;
- offer the exact Ghostscript source, which `release.sh` copies to `dist/`.

qpdf, Tesseract, Leptonica, libjpeg-turbo and tessdata are under permissive licences. Their texts ship in `Contents/Resources/Licenses`.
