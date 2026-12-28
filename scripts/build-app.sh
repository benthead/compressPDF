#!/bin/bash
# Assemble build/Compress PDF.app from the Swift package and vendored tools.
#   VERSION=1.0.0 BUNDLE_ID=com.example.CompressPDF TESS_LANGS="eng fra deu" scripts/build-app.sh
# The app is ad-hoc signed here so it runs locally; scripts/release.sh
# re-signs it with your Developer ID and notarizes it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"
BUNDLE_ID="${BUNDLE_ID:-com.e-m-w.CompressPDF}"
TESS_LANGS="${TESS_LANGS:-eng fra deu spa ita por}"
APP="$ROOT/build/Compress PDF.app"

cd "$ROOT"
"$ROOT/scripts/build-ghostscript.sh"
"$ROOT/scripts/build-qpdf.sh"

echo "==> Tesseract language data: $TESS_LANGS"
mkdir -p vendor/tessdata
for l in $TESS_LANGS; do
    f="vendor/tessdata/$l.traineddata"
    [[ -s "$f" ]] || /usr/bin/curl -fsSL -o "$f" "https://github.com/tesseract-ocr/tessdata_fast/raw/main/$l.traineddata"
done

[[ -f Resources/AppIcon.icns ]] || swift scripts/make-icon.swift Resources/AppIcon.icns

echo "==> Building Swift app (release, arm64)"
swift build -c release --arch arm64 --product CompressPDF
BIN="$(swift build -c release --arch arm64 --show-bin-path)/CompressPDF"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/tessdata" "$APP/Contents/Resources/Licenses"
cp "$BIN" "$APP/Contents/MacOS/CompressPDF"
cp vendor/gs/bin/gs vendor/qpdf/bin/qpdf "$APP/Contents/Helpers/"
cp vendor/gs/lib/PDFA_def.ps Resources/AppIcon.icns "$APP/Contents/Resources/"
for l in $TESS_LANGS; do cp "vendor/tessdata/$l.traineddata" "$APP/Contents/Resources/tessdata/"; done
cp vendor/gs/licenses/* vendor/qpdf/licenses/* "$APP/Contents/Resources/Licenses/"
cp LICENSE "$APP/Contents/Resources/Licenses/CompressPDF-LICENSE.txt"
cat > "$APP/Contents/Resources/Licenses/README.txt" <<EOF
Compress PDF $VERSION
Copyright (C) 2026 John Benson

Compress PDF is free software under the GNU Affero General Public License v3
(see CompressPDF-LICENSE.txt). Its complete source code, including the scripts
that build the bundled tools, is available at:

  https://github.com/benthead/compressPDF

Each release there also carries the exact Ghostscript source code this app
was built from. Bundled components and their licenses:

  Ghostscript   AGPL-3.0     Ghostscript-*.txt, SOURCE.txt (exact source)
  Tesseract     Apache-2.0   Tesseract-LICENSE.txt   (built into Ghostscript)
  Leptonica     BSD-2-Clause Leptonica-LICENSE.txt   (built into Ghostscript)
  qpdf          Apache-2.0   qpdf-LICENSE.txt
  libjpeg-turbo IJG/BSD      libjpeg-turbo-*
  tessdata_fast Apache-2.0   https://github.com/tesseract-ocr/tessdata_fast
EOF
sed -e "s/__BUNDLE_ID__/$BUNDLE_ID/" -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Checking every executable links system libraries only"
for f in "$APP/Contents/MacOS/CompressPDF" "$APP/Contents/Helpers/"*; do
    bad="$(otool -L "$f" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/)' || true)"
    [[ -z "$bad" ]] || { echo "ERROR: $f links: $bad" >&2; exit 1; }
done

echo "==> Ad-hoc signing (for local use)"
codesign --force --sign - --options runtime "$APP/Contents/Helpers/gs" "$APP/Contents/Helpers/qpdf"
codesign --force --sign - --options runtime "$APP"
codesign --verify --strict "$APP"
echo "==> Done: $APP ($(du -sh "$APP" | cut -f1))"
