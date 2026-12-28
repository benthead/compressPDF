#!/bin/bash
# Build a self-contained arm64 Ghostscript (with Tesseract OCR) for bundling
# inside CompressPDF.app. Output: vendor/gs/{bin/gs,lib/PDFA_def.ps,licenses/}
#
# Everything (zlib, png, jpeg, freetype, lcms2, openjpeg, jbig2dec, tesseract,
# leptonica, PostScript init files, URW fonts, ICC profiles) is compiled into
# the single gs binary. The build runs in a scrubbed environment so nothing
# from Homebrew/MacPorts leaks in; the result is checked with otool -L.
set -euo pipefail

GS_VERSION="${GS_VERSION:-10.08.1}"
GS_TAG="gs$(echo "$GS_VERSION" | tr -d .)"
GS_SHA256="${GS_SHA256:-a5e504299d3a605b86d7306d73f8be37a4531a492de2bccc22f4c3ff3b1c6594}"
MIN_MACOS="${MIN_MACOS:-13.0}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC_DIR="$ROOT/vendor/src"
OUT_DIR="$ROOT/vendor/gs"
TARBALL="$SRC_DIR/ghostscript-$GS_VERSION.tar.gz"
BUILD_DIR="$SRC_DIR/ghostscript-$GS_VERSION"
STAMP="$OUT_DIR/.built-$GS_VERSION"

if [[ -f "$STAMP" && -x "$OUT_DIR/bin/gs" && "${FORCE:-0}" != 1 ]]; then
    echo "Ghostscript $GS_VERSION already built ($OUT_DIR/bin/gs). FORCE=1 to rebuild."
    exit 0
fi

mkdir -p "$SRC_DIR"
if [[ ! -f "$TARBALL" ]]; then
    echo "==> Downloading Ghostscript $GS_VERSION"
    /usr/bin/curl -fSL -o "$TARBALL.part" \
        "https://github.com/ArtifexSoftware/ghostpdl-downloads/releases/download/$GS_TAG/ghostscript-$GS_VERSION.tar.gz"
    mv "$TARBALL.part" "$TARBALL"
fi

echo "==> Verifying SHA-256"
echo "$GS_SHA256  $TARBALL" | /usr/bin/shasum -a 256 -c -

rm -rf "$BUILD_DIR"
/usr/bin/tar -xzf "$TARBALL" -C "$SRC_DIR"

NCPU="$(/usr/sbin/sysctl -n hw.ncpu)"
SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
FLAGS="-arch arm64 -mmacosx-version-min=$MIN_MACOS -isysroot $SDK -O2"

echo "==> Configuring (clean environment)"
cd "$BUILD_DIR"
/usr/bin/env -i \
    HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    CC=/usr/bin/clang CXX=/usr/bin/clang++ \
    CFLAGS="$FLAGS" CXXFLAGS="$FLAGS" LDFLAGS="-arch arm64 -mmacosx-version-min=$MIN_MACOS -isysroot $SDK" \
    MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
    ./configure \
        --prefix="$BUILD_DIR/_install" \
        --host=aarch64-apple-darwin --build=aarch64-apple-darwin \
        --without-x --disable-cups --disable-gtk --disable-dbus \
        --disable-fontconfig --without-libpaper --without-libidn \
        --without-ijs --with-libiconv=native \
        --with-tesseract

echo "==> Building with $NCPU jobs"
/usr/bin/env -i \
    HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
    /usr/bin/make -j"$NCPU" so-only=no gs

GS_BIN="$BUILD_DIR/bin/gs"
[[ -x "$GS_BIN" ]] || { echo "build produced no bin/gs" >&2; exit 1; }

echo "==> Checking linkage"
BAD="$(/usr/bin/otool -L "$GS_BIN" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/)' || true)"
if [[ -n "$BAD" ]]; then
    echo "ERROR: gs links non-system libraries:" >&2
    echo "$BAD" >&2
    exit 1
fi
/usr/bin/lipo -archs "$GS_BIN"

echo "==> Checking devices"
DEVS="$(env -i "$GS_BIN" -h)"
for d in pdfwrite pdfocr24; do
    grep -qw "$d" <<<"$DEVS" || { echo "ERROR: device $d missing" >&2; exit 1; }
done

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/bin" "$OUT_DIR/lib" "$OUT_DIR/licenses"
cp "$GS_BIN" "$OUT_DIR/bin/gs"
/usr/bin/strip -x "$OUT_DIR/bin/gs"
cp lib/PDFA_def.ps "$OUT_DIR/lib/"
cp LICENSE "$OUT_DIR/licenses/Ghostscript-LICENSE.txt"
cp doc/COPYING "$OUT_DIR/licenses/Ghostscript-COPYING-AGPL3.txt" 2>/dev/null || true
cp tesseract/LICENSE "$OUT_DIR/licenses/Tesseract-LICENSE.txt"
cp leptonica/leptonica-license.txt "$OUT_DIR/licenses/Leptonica-LICENSE.txt" 2>/dev/null || \
    cp leptonica/README.html "$OUT_DIR/licenses/Leptonica-README.html" 2>/dev/null || true
cat > "$OUT_DIR/licenses/SOURCE.txt" <<EOF
The bundled Ghostscript $GS_VERSION was built, unmodified, from:
  https://github.com/ArtifexSoftware/ghostpdl-downloads/releases/download/$GS_TAG/ghostscript-$GS_VERSION.tar.gz
  SHA-256 $GS_SHA256
using scripts/build-ghostscript.sh in the CompressPDF source repository.
EOF
touch "$STAMP"
echo "==> Done: $OUT_DIR/bin/gs ($(du -h "$OUT_DIR/bin/gs" | cut -f1))"
