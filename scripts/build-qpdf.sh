#!/bin/bash
# Build a self-contained arm64 qpdf (used for linearization: Ghostscript's
# -dFastWebView writes invalid hint tables). libjpeg-turbo is linked
# statically, zlib comes from macOS, crypto uses qpdf's built-in provider.
# Output: vendor/qpdf/{bin/qpdf,licenses/}
set -euo pipefail

QPDF_VERSION="${QPDF_VERSION:-12.4.4}"
QPDF_SHA256="${QPDF_SHA256:-a01a144904e591f075ffb9e9e559efb52996279badd88ac46d662d3bbc5e36ef}"
JPEG_VERSION="${JPEG_VERSION:-3.2.2}"
JPEG_SHA256="${JPEG_SHA256:-6d47c2b56790451c118a7a5d6a905c7a0f0ca51ba7adeaf5321f576d95ed385a}"
MIN_MACOS="${MIN_MACOS:-13.0}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/vendor/src"
OUT="$ROOT/vendor/qpdf"
STAGE="$SRC/qpdf-stage"
STAMP="$OUT/.built-$QPDF_VERSION-$JPEG_VERSION"

if [[ -f "$STAMP" && -x "$OUT/bin/qpdf" && "${FORCE:-0}" != 1 ]]; then
    echo "qpdf $QPDF_VERSION already built. FORCE=1 to rebuild."
    exit 0
fi

CMAKE="$(command -v cmake || echo /Applications/CMake.app/Contents/bin/cmake)"
[[ -x "$CMAKE" ]] || { echo "cmake is required" >&2; exit 1; }

fetch() { # url file sha256
    if [[ ! -f "$2" ]]; then
        /usr/bin/curl -fSL -o "$2.part" "$1"
        mv "$2.part" "$2"
    fi
    echo "$3  $2" | /usr/bin/shasum -a 256 -c -
}

mkdir -p "$SRC"
fetch "https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/$JPEG_VERSION/libjpeg-turbo-$JPEG_VERSION.tar.gz" \
      "$SRC/libjpeg-turbo-$JPEG_VERSION.tar.gz" "$JPEG_SHA256"
fetch "https://github.com/qpdf/qpdf/releases/download/v$QPDF_VERSION/qpdf-$QPDF_VERSION.tar.gz" \
      "$SRC/qpdf-$QPDF_VERSION.tar.gz" "$QPDF_SHA256"

rm -rf "$SRC/libjpeg-turbo-$JPEG_VERSION" "$SRC/qpdf-$QPDF_VERSION" "$STAGE"
/usr/bin/tar -xzf "$SRC/libjpeg-turbo-$JPEG_VERSION.tar.gz" -C "$SRC"
/usr/bin/tar -xzf "$SRC/qpdf-$QPDF_VERSION.tar.gz" -C "$SRC"

SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
CLEAN=(/usr/bin/env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS")
COMMON=(
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_OSX_ARCHITECTURES=arm64
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS"
    -DCMAKE_OSX_SYSROOT="$SDK"
    -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++
    -DCMAKE_FIND_FRAMEWORK=NEVER
    -DCMAKE_IGNORE_PREFIX_PATH="$HOME/homebrew;/opt/homebrew;/usr/local;/opt/local"
    -DCMAKE_INSTALL_PREFIX="$STAGE"
)
NCPU="$(/usr/sbin/sysctl -n hw.ncpu)"

echo "==> libjpeg-turbo $JPEG_VERSION (static)"
"${CLEAN[@]}" "$CMAKE" -S "$SRC/libjpeg-turbo-$JPEG_VERSION" -B "$SRC/jpeg-build" "${COMMON[@]}" \
    -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TURBOJPEG=OFF -DWITH_TOOLS=OFF -DWITH_TESTS=OFF >/dev/null
"${CLEAN[@]}" "$CMAKE" --build "$SRC/jpeg-build" -j"$NCPU" --target install >/dev/null

echo "==> qpdf $QPDF_VERSION (static)"
"${CLEAN[@]}" "$CMAKE" -S "$SRC/qpdf-$QPDF_VERSION" -B "$SRC/qpdf-build" "${COMMON[@]}" \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON \
    -DREQUIRE_CRYPTO_NATIVE=ON -DUSE_IMPLICIT_CRYPTO=OFF \
    -DBUILD_DOC=OFF -DINSTALL_EXAMPLES=OFF -DINSTALL_MANUAL=OFF \
    -DLIBJPEG_H_PATH="$STAGE/include" -DLIBJPEG_LIB_PATH="$STAGE/lib/libjpeg.a" >/dev/null
"${CLEAN[@]}" "$CMAKE" --build "$SRC/qpdf-build" -j"$NCPU" --target qpdf >/dev/null

BIN="$SRC/qpdf-build/qpdf/qpdf"
[[ -x "$BIN" ]] || { echo "build produced no qpdf" >&2; exit 1; }
BAD="$(/usr/bin/otool -L "$BIN" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/)' || true)"
[[ -z "$BAD" ]] || { echo "ERROR: qpdf links non-system libraries:" >&2; echo "$BAD" >&2; exit 1; }

rm -rf "$OUT"; mkdir -p "$OUT/bin" "$OUT/licenses"
cp "$BIN" "$OUT/bin/qpdf"
/usr/bin/strip -x "$OUT/bin/qpdf"
cp "$SRC/qpdf-$QPDF_VERSION/LICENSE.txt" "$OUT/licenses/qpdf-LICENSE.txt"
cp "$SRC/libjpeg-turbo-$JPEG_VERSION/LICENSE.md" "$OUT/licenses/libjpeg-turbo-LICENSE.md"
cp "$SRC/libjpeg-turbo-$JPEG_VERSION/README.ijg" "$OUT/licenses/libjpeg-turbo-README.ijg"
touch "$STAMP"
"$OUT/bin/qpdf" --version | head -1
echo "==> Done: $OUT/bin/qpdf ($(du -h "$OUT/bin/qpdf" | cut -f1))"
