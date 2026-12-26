import Foundation
import Compression

/// Just enough of a zip reader to open an EPUB.
struct Zip {
    struct Entry { var method: Int; var packed: Int; var size: Int; var offset: Int }
    let data: Data
    private(set) var entries: [String: Entry] = [:]

    private func u16(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
    private func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }

    init?(_ data: Data) {
        self.data = data
        guard data.count > 22, data.startIndex == 0 else { return nil }
        var end = data.count - 22
        let stop = max(0, data.count - 22 - 65_535)
        while end >= stop, u32(end) != 0x0605_4B50 { end -= 1 }
        guard end >= stop else { return nil }
        var p = u32(end + 16)
        for _ in 0..<u16(end + 10) {
            guard p + 46 <= data.count, u32(p) == 0x0201_4B50 else { break }
            let n = u16(p + 28)
            guard p + 46 + n <= data.count else { break }
            let name = String(decoding: data[(p + 46)..<(p + 46 + n)], as: UTF8.self)
            entries[name] = Entry(method: u16(p + 10), packed: u32(p + 20), size: u32(p + 24), offset: u32(p + 42))
            p += 46 + n + u16(p + 30) + u16(p + 32)
        }
    }

    func read(_ name: String) -> Data? {
        guard let e = entries[name], e.offset + 30 <= data.count, e.size < 200_000_000 else { return nil }
        let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
        guard start + e.packed <= data.count else { return nil }
        let packed = data.subdata(in: start..<(start + e.packed))
        if e.method == 0 { return packed }
        guard e.method == 8, e.size > 0, e.packed > 0 else { return nil }
        var out = Data(count: e.size)
        let written = out.withUnsafeMutableBytes { dst in
            packed.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, e.packed,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        return written == e.size ? out : nil
    }
}

struct Epub {
    var title = ""
    var author = ""
    var cover: Data?
    var blocks: [Block] = []

    private static func matches(_ pattern: String, _ s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: $0.numberOfRanges > 1 ? 1 : 0))
        }
    }

    private static func attribute(_ name: String, _ tag: String) -> String? {
        (matches(#"\s"# + name + #"\s*=\s*"([^"]*)""#, tag).first
            ?? matches(#"\s"# + name + #"\s*=\s*'([^']*)'"#, tag).first).map(TextParser.entities)
    }

    private static func resolve(_ href: String, in folder: String) -> String {
        let path = href.components(separatedBy: "#")[0].removingPercentEncoding ?? href
        var parts = folder.isEmpty ? [] : folder.components(separatedBy: "/")
        for piece in path.components(separatedBy: "/") {
            if piece == ".." { _ = parts.popLast() } else if piece != "." && !piece.isEmpty { parts.append(piece) }
        }
        return parts.joined(separator: "/")
    }

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url), let zip = Zip(data),
              let container = zip.read("META-INF/container.xml"),
              let opfPath = Self.matches(#"full-path\s*=\s*["']([^"']+)["']"#, TextParser.decode(container)).first,
              let opfData = zip.read(opfPath) else { return nil }
        let opf = TextParser.decode(opfData)
        let folder = (opfPath as NSString).deletingLastPathComponent

        title = TextParser.entities(Self.matches(#"<dc:title[^>]*>(.*?)</dc:title>"#, opf).first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        author = TextParser.entities(Self.matches(#"<dc:creator[^>]*>(.*?)</dc:creator>"#, opf).first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var files: [String: String] = [:]
        var coverPath: String?
        let coverID = Self.matches(#"<(?:\w+:)?meta\b[^>]*>"#, opf)
            .first { Self.attribute("name", $0) == "cover" }.flatMap { Self.attribute("content", $0) }
        for tag in Self.matches(#"<(?:\w+:)?item\b[^>]*>"#, opf) {
            guard let id = Self.attribute("id", tag), let href = Self.attribute("href", tag) else { continue }
            let path = Self.resolve(href, in: folder)
            files[id] = path
            let image = Self.attribute("media-type", tag)?.hasPrefix("image/") ?? false
            if image, id == coverID || (Self.attribute("properties", tag) ?? "").contains("cover-image") { coverPath = path }
        }
        cover = coverPath.flatMap(zip.read)
        for tag in Self.matches(#"<(?:\w+:)?itemref\b[^>]*>"#, opf) {
            guard let id = Self.attribute("idref", tag), let path = files[id], let page = zip.read(path) else { continue }
            blocks += TextParser.blocks(html: TextParser.decode(page))
        }
        if blocks.isEmpty { return nil }
    }
}
