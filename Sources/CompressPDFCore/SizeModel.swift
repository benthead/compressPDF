import Foundation

/// Sampling and extrapolation for compressed-size estimates.
///
/// Pages are grouped into strata of equal page count by how much data each
/// page holds (content streams + images), so heavy pages such as photos are
/// always represented, however the document is laid out. Two nested samples
/// are compressed: one page per stratum (A), then two per stratum (A+B). The
/// difference gives the compressed cost of an average page; the rest is the
/// fixed cost (fonts and other resources shared by all pages).
public enum SizeModel {

    /// 1-based page numbers for sample A and the extra pages of sample B.
    public static func choosePages(weights: [Int64], strata: Int = 6) -> (a: [Int], b: [Int]) {
        let n = weights.count
        guard n > 0 else { return ([], []) }
        let order = weights.indices.sorted { (weights[$0], $0) < (weights[$1], $1) }
        let k = min(strata, n)
        var a: [Int] = [], b: [Int] = []
        for s in 0..<k {
            let lo = s * n / k, hi = (s + 1) * n / k   // [lo, hi)
            let size = hi - lo
            guard size > 0 else { continue }
            a.append(order[lo + size / 2] + 1)
            if size > 1 { b.append(order[lo + size / 4 == lo + size / 2 ? lo : lo + size / 4] + 1) }
        }
        return (a.sorted(), b.sorted())
    }

    /// Total compressed size for `totalPages`, from two nested samples.
    public static func extrapolate(totalPages: Int,
                                   pagesA: Int, compressedA: Int64,
                                   pagesAB: Int, compressedAB: Int64) -> Int64 {
        guard pagesAB > pagesA else {
            // One sample only: scale it linearly.
            return Int64(Double(compressedA) * Double(totalPages) / Double(max(pagesA, 1)))
        }
        var perPage = Double(compressedAB - compressedA) / Double(pagesAB - pagesA)
        // Noise can make the difference tiny or negative; fall back to the average.
        perPage = max(perPage, Double(compressedAB) / Double(pagesAB) * 0.25)
        let fixed = max(0, Double(compressedAB) - perPage * Double(pagesAB))
        return Int64((fixed + perPage * Double(totalPages)).rounded())
    }

    /// Per-page data weights from `qpdf --json=2 --json-key=pages --json-key=qpdf` output.
    public static func pageWeights(qpdfJSON data: Data) -> [Int64]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = root["pages"] as? [[String: Any]],
              let qpdf = root["qpdf"] as? [Any], qpdf.count > 1,
              let objects = qpdf[1] as? [String: Any] else { return nil }

        func length(_ ref: String) -> Int64 {
            guard let obj = objects["obj:\(ref)"] as? [String: Any],
                  let stream = obj["stream"] as? [String: Any],
                  let dict = stream["dict"] as? [String: Any] else { return 0 }
            switch dict["/Length"] {
            case let n as NSNumber: return n.int64Value
            case let r as String:   // indirect: "12 0 R"
                return ((objects["obj:\(r)"] as? [String: Any])?["value"] as? NSNumber)?.int64Value ?? 0
            default: return 0
            }
        }

        return pages.map { page in
            let contents = (page["contents"] as? [String] ?? []).reduce(0) { $0 + length($1) }
            let images = (page["images"] as? [[String: Any]] ?? [])
                .compactMap { $0["object"] as? String }
                .reduce(0) { $0 + length($1) }
            return contents + images
        }
    }
}
