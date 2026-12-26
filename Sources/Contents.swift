import PDFKit
import UIKit

/// A line of the book's table of contents.
struct Chapter: Identifiable, Sendable {
    var id: Int
    var title: String
    var level = 0
    var place: Place

    /// The contents list saved inside a PDF. Many scans have none.
    static func outline(_ url: URL) async -> [Chapter] {
        await Task.detached(priority: .userInitiated) { () -> [Chapter] in
            guard let pdf = PDFDocument(url: url), let root = pdf.outlineRoot else { return [] }
            var out: [Chapter] = []
            func walk(_ item: PDFOutline, _ level: Int) {
                guard level < 6 else { return }
                for i in 0..<item.numberOfChildren {
                    guard out.count < 3000, let child = item.child(at: i) else { return }
                    let name = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty, let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page {
                        let n = pdf.index(for: page)
                        if n != NSNotFound { out.append(Chapter(id: out.count, title: name, level: level, place: Place(block: -1, frac: 0, page: n + 1))) }
                    }
                    walk(child, level + 1)
                }
            }
            walk(root, 0)
            return out
        }.value
    }
}

/// Where the print is on each page, so the empty paper around it can be left out.
enum PageMargins {
    /// `box` is a share of the page (0 to 1, from the bottom left). No box: nothing is printed there.
    struct Ink: Codable, Sendable { var box: CGRect?; var picture = false }

    static func load(_ id: UUID, _ url: URL) async -> [Ink] {
        await Task.detached(priority: .userInitiated) { () -> [Ink] in
            let file = Library.folder(id).appending(path: "margins.json")
            let count = PDFDocument(url: url)?.pageCount ?? 0
            if let d = try? Data(contentsOf: file), let known = try? JSONDecoder().decode([Ink].self, from: d), known.count == count { return known }
            guard count > 0 else { return [] }
            // PDFDocument isn't safe to share, so each worker opens its own.
            let workers = min(3, count)
            let all = await withTaskGroup(of: [(Int, Ink)].self) { group in
                for w in 0..<workers {
                    group.addTask {
                        guard let pdf = PDFDocument(url: url) else { return [] }
                        return stride(from: w, to: count, by: workers).map { n in (n, autoreleasepool { pdf.page(at: n).map(ink) ?? Ink() }) }
                    }
                }
                var out = [Ink](repeating: Ink(), count: count)
                for await part in group { for (n, i) in part { out[n] = i } }
                return out
            }
            try? JSONEncoder().encode(all).write(to: file, options: .atomic)
            return all
        }.value
    }

    /// What to show of each page. Right and left pages are set differently in print, so each side has its own frame, of one size.
    /// Nothing written is ever cut off: a turned page that needs more room gets it, and a scrolled book uses the widest page for all.
    static func frames(_ ink: [Ink], flips: Bool) -> [CGRect] {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        func frame(_ side: Int) -> CGRect? {
            let boxes = ink.enumerated().filter { $0.offset % 2 == side && !$0.element.picture }.compactMap(\.element.box)
            guard !boxes.isEmpty else { return nil }
            func edge(_ v: [CGFloat], _ share: Double) -> CGFloat { v.sorted()[Int((Double(v.count - 1) * share).rounded())] }
            let low = flips ? 0.05 : 0, high = 1 - low
            let x = edge(boxes.map(\.minX), low), y = edge(boxes.map(\.minY), low)
            return CGRect(x: x, y: y, width: max(edge(boxes.map(\.maxX), high) - x, 0.1), height: max(edge(boxes.map(\.maxY), high) - y, 0.1))
        }
        guard let first = frame(0) ?? frame(1) else { return ink.map { _ in whole } }
        let sides = [first, frame(1) ?? first]
        let size = CGSize(width: max(sides[0].width, sides[1].width), height: max(sides[0].height, sides[1].height))
        return ink.enumerated().map { n, i in
            if i.picture && flips { return whole }
            var r = sides[n % 2]
            r = r.insetBy(dx: (r.width - size.width) / 2, dy: (r.height - size.height) / 2)
            if flips, let own = i.box { r = r.union(own) }
            return r.insetBy(dx: -0.02, dy: -0.012).intersection(whole)
        }
    }

    private static func ink(_ page: PDFPage) -> Ink {
        var size = page.bounds(for: .cropBox).size
        if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        let scale = 600 / max(size.width, size.height, 1)
        guard let cg = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox).cgImage else { return Ink() }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 255, count: w * h)
        let drawn = px.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn, w > 20, h > 20 else { return Ink(box: CGRect(x: 0, y: 0, width: 1, height: 1)) }
        // Old paper isn't white: print is what is clearly darker than most of the page.
        var shades = [Int](repeating: 0, count: 256)
        for v in px { shades[Int(v)] += 1 }
        var paper = 255, seen = 0
        while paper > 0 { seen += shades[paper]; if seen > w * h / 4 { break }; paper -= 1 }
        let limit = UInt8(Double(paper) * 0.72)
        var columns = [Int](repeating: 0, count: w), rows = [Int](repeating: 0, count: h), dark = 0
        for y in 0..<h { for x in 0..<w where px[y * w + x] < limit { columns[x] += 1; rows[y] += 1; dark += 1 } }
        if paper < 90 || dark > w * h * 3 / 10 { return Ink(box: CGRect(x: 0, y: 0, width: 1, height: 1), picture: true) }

        /// First and last place with print, past the black edge a scanner leaves. Single specks don't count.
        func ends(_ v: [Int], _ across: Int) -> (Int, Int)? {
            var a = 0, b = v.count - 1
            while a < v.count / 12, v[a] * 10 > across * 3 { a += 1 }
            while b > v.count - v.count / 12, v[b] * 10 > across * 3 { b -= 1 }
            func printed(_ i: Int) -> Bool { v[max(i - 1, 0)] + v[i] + v[min(i + 1, v.count - 1)] >= 4 }
            while a < b, !printed(a) { a += 1 }
            while b > a, !printed(b) { b -= 1 }
            return a < b ? (a, b) : nil
        }
        guard let (left, right) = ends(columns, h), let (top, bottom) = ends(rows, w) else { return Ink() }
        // Rows count from the top of the picture, places on a page from the bottom.
        return Ink(box: CGRect(x: CGFloat(left) / CGFloat(w), y: 1 - CGFloat(bottom + 1) / CGFloat(h),
                               width: CGFloat(right + 1 - left) / CGFloat(w), height: CGFloat(bottom + 1 - top) / CGFloat(h)))
    }
}
