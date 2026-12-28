#!/bin/bash
# End-to-end check of a built app bundle, run in a scrubbed environment so
# only the bundled tools are used. Generates its own sample PDFs.
#   scripts/smoke-test.sh ["build/Compress PDF.app"]
# Optional checkers (not bundled): veraPDF for PDF/A, qpdf for linearization.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/Compress PDF.app}"
BIN="$APP/Contents/MacOS/CompressPDF"
GS="$APP/Contents/Helpers/gs"
QPDF="$APP/Contents/Helpers/qpdf"
VERAPDF="$(command -v verapdf || true)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILS=0

# PDFKit text extraction helper.
cat > "$WORK/pdftext.swift" <<'EOF'
import PDFKit
let d = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1]))
print(d?.string ?? "")
EOF
swiftc -O -o "$WORK/pdftext" "$WORK/pdftext.swift" 2>/dev/null || { echo "swiftc failed"; exit 1; }

# Samples: a vector text page, and a "scan" (image-only) of it.
cat > "$WORK/text.ps" <<'EOF'
%!PS
/Times-Roman findfont dup length dict begin {1 index /FID ne {def}{pop pop} ifelse} forall
/Encoding ISOLatin1Encoding def currentdict end /TR exch definefont pop
/TR findfont 16 scalefont setfont
72 720 moveto (The quick brown fox jumps over the lazy dog.) show
72 694 moveto (Le ch\342teau de Versailles accueille des visiteurs.) show
72 668 moveto (Compress PDF smoke test sentence number three.) show
showpage
EOF
env -i "$GS" -q -sDEVICE=pdfwrite -dNOPAUSE -dBATCH -sOutputFile="$WORK/text.pdf" "$WORK/text.ps"
env -i "$GS" -q -sDEVICE=pdfimage24 -r200 -dNOPAUSE -dBATCH -sOutputFile="$WORK/scan.pdf" "$WORK/text.pdf"

check() { # name input expect-text [--pdfa N] [other options]
    local name="$1" input="$2" expect="$3"; shift 3
    local out="$WORK/$name.pdf" status="ok" notes=""
    if ! env -i HOME="$HOME" PATH=/usr/bin:/bin "$BIN" "$input" "$out" "$@" >"$WORK/$name.log" 2>&1; then
        status="FAIL"; notes="$(tail -3 "$WORK/$name.log" | tr '\n' ' ')"
    else
        local text; text="$("$WORK/pdftext" "$out")"
        if [[ -n "$expect" ]] && ! grep -q "$expect" <<<"$text"; then status="FAIL"; notes="text '$expect' missing"; fi
        if [[ " $* " == *" --pdfa "* && -n "$VERAPDF" ]]; then
            "$VERAPDF" --format text "$out" 2>/dev/null | grep -q '^PASS' && notes+=" veraPDF:PASS" || { status="FAIL"; notes+=" veraPDF:FAIL"; }
        fi
        if [[ " $* " == *" --linearize "* ]]; then
            "$QPDF" --check-linearization "$out" 2>&1 | grep -q 'no linearization errors' && notes+=" linearized" || { status="FAIL"; notes+=" linearization:FAIL"; }
        fi
    fi
    [[ $status == ok ]] || FAILS=$((FAILS + 1))
    printf "%-4s %-22s %s\n" "$status" "$name" "$notes"
}

echo "Testing $APP"
check compress        "$WORK/text.pdf" "quick brown fox"
check screen-images   "$WORK/scan.pdf" ""                   --screen-images
check linearize       "$WORK/text.pdf" "quick brown fox"    --linearize
check pdfa1           "$WORK/text.pdf" "quick brown fox"    --pdfa 1
check pdfa2-lin       "$WORK/text.pdf" "château"            --pdfa 2 --linearize
check pdfa3           "$WORK/text.pdf" "quick brown fox"    --pdfa 3
check ocr-vision      "$WORK/scan.pdf" "quick brown fox"    --ocr vision
check ocr-vision-fra  "$WORK/scan.pdf" "château"            --ocr vision --lang fra --pdfa 2 --linearize
check ocr-tesseract   "$WORK/scan.pdf" "quick brown fox"    --ocr tesseract
check ocr-tess-pdfa1  "$WORK/scan.pdf" "quick brown fox"    --ocr tesseract --pdfa 1
[[ -z "$VERAPDF" ]] && echo "(veraPDF not installed: PDF/A compliance not checked)"
echo "$FAILS failure(s)"
exit $((FAILS > 0))
