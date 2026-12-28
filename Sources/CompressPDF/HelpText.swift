/// Tooltip text for every option. Each tip says what the option does, when
/// it helps and what it costs, so users can decide without reading a manual.
enum Tip {

    // MARK: Compression

    static let quality = """
    How strongly images are reduced. Text and vector drawings stay sharp at every setting.

    • Screen: 72 dpi images. The smallest files, for reading on screen only. Images look blurry when printed or zoomed in.
    • eBook: 150 dpi images. A good balance for email, sharing and reading on laptops and tablets. Same as the original compressPdf script.
    • Printer: 300 dpi images. For documents that will be printed at home or in the office. Larger files.
    • Prepress: 300 dpi images and the original colour information (e.g. CMYK) kept. For sending to a commercial printer. The least reduction.
    • Default: light compression that keeps image resolution. Useful to tidy up or repair a PDF with almost no quality loss.
    """

    static let compatibility = """
    The PDF version written. Newer versions don't change how the document looks; they only decide which readers can open it.

    • 2.0 (default): the current standard. Opens in Preview, Acrobat, Chrome, Firefox, Edge and every up-to-date reader.
    • 1.5 to 1.7: for readers or tools that don't accept PDF 2.0 yet, such as some older print-shop and archiving systems.
    • 1.4: only for very old readers or a workflow that demands it.

    ⚠︎ Warning about PDF 1.4: it can't store the modern colour profiles used by iPhone photos and Mac screenshots (Display P3). With Printer, Prepress and Default, which keep the original colours, Ghostscript then turns such photos into thousands of image strips, making the file up to 100 times larger and very slow to produce (one 8.8 MB test file became 357 MB). To prevent this, PDF 1.5 is used instead with those three settings. Screen and eBook convert colours, so they can write PDF 1.4 safely.
    """

    static let compatibilityRaised = """
    PDF 1.4 can't store the modern colour profiles used by iPhone photos and Mac screenshots. With Printer, Prepress and Default, which keep the original colours, Ghostscript would turn such photos into enormous files, up to 100 times larger. PDF 1.5 is therefore used instead; it opens in every reader from the last 15+ years.
    """

    static let compatibilityPDFA = "Set automatically by the PDF/A level: PDF/A-1b uses PDF 1.4, PDF/A-2b and 3b use PDF 1.7."

    static let screenImages = """
    Reduces colour and greyscale images to 72 dpi JPEG, whatever the Quality setting.

    Use it for the smallest files when images only need to look right on screen, for example photo-heavy documents for email or the web.

    Avoid it if the document will be printed or images need to be zoomed: photos become soft and can show JPEG artefacts. Black-and-white scans are kept at 300 dpi so scanned text stays readable.
    """

    // MARK: Export

    static let pdfa = """
    Creates an archival PDF/A file (ISO 19005), designed to look the same decades from now. All fonts and a colour profile are embedded, and nothing depends on outside resources.

    Use it when an archive, court, government office or library requires PDF/A, or for long-term storage.

    Skip it otherwise. Files can be somewhat larger, colours are converted to RGB, and features PDF/A forbids (e.g. JavaScript, encryption, external links to content) are removed.
    """

    static let pdfaLevel = """
    • PDF/A-1b: the oldest and strictest level (PDF 1.4, no transparency). Only choose it if it is specifically required.
    • PDF/A-2b: the usual choice. Supports transparency and modern compression.
    • PDF/A-3b: like 2b, and also allows other files (e.g. spreadsheets or XML) to be attached inside the PDF. Choose it only if requested, for example for e-invoices.
    """

    static let linearize = """
    Reorders the file so a web browser can show the first page while the rest is still downloading ("Fast Web View").

    Use it for large PDFs that will be published on a website.

    It brings no benefit for files opened from disk, shared by email or through cloud drives, and makes the file slightly larger.
    """

    // MARK: OCR

    static let ocr = """
    Recognizes the text in scanned or photographed pages and adds it as an invisible layer under the image. The page looks exactly the same, but you can select, copy and search its text (⌘F, Spotlight), and screen readers can read it.

    Use it for scans and photos of documents.

    It is not needed for PDFs exported from Word, Pages, a browser and similar apps, which already contain real text. Recognition takes a few seconds per page and is not always perfect.
    """

    static let engine = """
    • Apple Vision: macOS's built-in text recognition. Usually the most accurate. Leaves the original pages untouched: vector text stays sharp, and links and form fields keep working. Recommended.
    • Tesseract: the bundled open-source engine. Turns every page into a 300 dpi image with text on top, so vector text and drawings become pixels, links and forms are lost, and files can grow. Try it if Apple Vision gives poor results on a particular document.
    """

    static let language = """
    The main language of the document. Choosing the right one improves accuracy, especially for accents and non-Latin scripts. English is always used as a fallback for mixed-language text.
    """

    static let languageTesseract = language + "\n\nTesseract lists only the languages bundled with the app."

    static let onlyPagesWithoutText = """
    Skips pages that already have selectable text, and recognizes only the scanned ones.

    Leave it on for documents that mix real pages and scans. It is faster and avoids duplicate text when you select or search.

    Turn it off if a page's existing text is garbled or can't be selected properly, or if pages contain real text plus scanned images whose text you also want.
    """

    // MARK: Output

    static let saveTo = """
    Where the compressed files are written.

    • Same folder as original: next to each original, with the suffix below added to the name.
    • A chosen folder: all results go to one place, which is handy for batches from different folders.

    Originals are never changed or overwritten. If a file with the same name exists, a number is added.
    """

    static let changeFolder = "Pick a different folder for the compressed files."

    static let suffix = """
    Text added to the end of each file name, before ".pdf": "Report.pdf" becomes "Report-compressed.pdf".

    If you leave it empty and save to the same folder, a number is added instead, so the original is never overwritten.
    """

    // MARK: Files and actions

    static let add = "Add PDF files or whole folders to the list. You can also drag them onto the window or the Dock icon, or press ⌘O."
    static let removeFile = "Remove this file from the list. The file on disk is not touched."
    static let clearFinished = "Remove the files that are already done from the list. Their results stay on disk."
    static let compress = "Compress every file in the list that isn't done yet, with the settings on the left (⌘↩). Originals are never changed."
    static let stop = "Stop after cancelling the file in progress (Esc). Files already finished are kept."

    static let estimate = """
    Estimates are made in the background by compressing a few sample pages (or the whole file if it is short) with the current settings, so they update when you change Quality, Compatibility, image or PDF/A options.

    They are usually within 10–20% of the result. OCR is not included: Apple Vision adds very little, but Tesseract turns pages into images and can make files much larger.
    """

    // MARK: Results

    static let open = "Open the compressed file in your default PDF viewer to check it."
    static let reveal = "Show the compressed file in the Finder."
    static let replace = """
    Moves the original to the Trash and gives the compressed file its name and place.

    Use it once you've checked the result and no longer need the original. You can still restore the original from the Trash.
    """
}
