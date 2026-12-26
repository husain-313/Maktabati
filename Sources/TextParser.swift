import Foundation

enum TextParser {
    // MARK: Plain text

    static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let s = String(data: data, encoding: .utf16) { return s }
        if let s = String(data: data, encoding: .utf8) { return s }
        let arabic = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsArabic.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: arabic)) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    /// One kind of line ending, and none of the invisible marks OCR leaves behind.
    static func clean(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        var returns = false
        for u in s.unicodeScalars {
            switch u.value {
            case 0x0D: returns = true; continue
            case 0x0A: returns = false; out.append(u); continue
            case 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF, 0x0C: continue
            default: break
            }
            if returns { out.append("\n"); returns = false }
            out.append(u)
        }
        return String(out)
    }

    static func blocks(text raw: String) -> [Block] {
        let lines = clean(raw).split(separator: "\n", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard lines.contains(where: { pageNumber($0) != nil }) else {
            return paragraphs(lines, page: 0)
        }
        var out: [Block] = []
        var page = 0
        var current: [String] = []
        for line in lines {
            if let n = pageNumber(line) {
                if page > 0 { out += paragraphs(current, page: page) }
                page = n
                current = []
            } else {
                current.append(line)
            }
        }
        if page > 0 { out += paragraphs(current, page: page) }
        return out
    }

    /// "===== صفحة 12 =====" -> 12
    static func pageNumber(_ line: String) -> Int? {
        guard line.hasPrefix("====="), line.contains("صفحة") else { return nil }
        return Int(line.filter { $0.isASCII && $0.isNumber })
    }

    /// Splits at blank lines, and joins lines that were only cut at the width of a printed page.
    static func paragraphs(_ lines: [String], page: Int) -> [Block] {
        let full = lines.filter { !$0.isEmpty }
        guard !full.isEmpty else { return [] }
        let lengths = full.map(\.count).sorted()
        let median = lengths[lengths.count / 2]
        let long = lengths[min(lengths.count - 1, lengths.count * 9 / 10)]
        // Real wrapped text has lines of about the same, moderate length. Poetry is short, normal text is long.
        let wrapped = median >= 35 && long <= 130 && Double(median) > Double(long) * 0.55
        var out: [Block] = []
        var buffer = ""
        var last = 0
        func flush() {
            if !buffer.isEmpty { out.append(Block(t: buffer, p: page)) }
            buffer = ""
        }
        for line in lines {
            if line.isEmpty { flush(); continue }
            if !buffer.isEmpty {
                let ended = buffer.last.map { ".؟?!:".contains($0) } ?? false
                let short = Double(last) < Double(median) * 0.7
                let numbered = line.first?.isNumber ?? false
                if !wrapped || short || (numbered && ended) || (ended && last < median) { flush() }
            }
            buffer += buffer.isEmpty ? line : " " + line
            last = line.count
        }
        flush()
        return out
    }

    // MARK: HTML (chapters of an EPUB)

    private static let skipped: Set<String> = ["head", "style", "script", "svg"]
    private static let breaking: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "tr", "table", "blockquote",
        "section", "article", "body", "hr", "pre", "dd", "dt", "figure", "aside", "header", "footer"]

    static func blocks(html: String) -> [Block] {
        let b = Array(html.utf8)
        let lt = UInt8(ascii: "<"), gt = UInt8(ascii: ">"), slash = UInt8(ascii: "/")
        var out: [Block] = []
        var buffer: [UInt8] = []
        var heading = false
        var i = 0

        func flush() {
            defer { buffer.removeAll(keepingCapacity: true) }
            // 0x0B marks a <br>
            let lines = buffer.split(separator: 0x0B, omittingEmptySubsequences: false).map { part in
                clean(entities(String(decoding: part, as: UTF8.self)))
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            let full = lines.filter { !$0.isEmpty }
            guard !full.isEmpty else { return }
            if heading {
                out.append(Block(t: full.joined(separator: "\n"), h: true))
            } else if full.count < 4 {
                out.append(Block(t: full.joined(separator: "\n")))
            } else {
                out += paragraphs(lines, page: 0)
            }
        }
        func find(_ pattern: String, from: Int) -> Int? {
            let p = Array(pattern.utf8)
            var k = from
            while k + p.count <= b.count {
                if b[k] == p[0] {
                    var same = true
                    for j in 0..<p.count {
                        let c = b[k + j]
                        let low = (c >= 65 && c <= 90) ? c + 32 : c
                        if low != p[j] { same = false; break }
                    }
                    if same { return k }
                }
                k += 1
            }
            return nil
        }

        while i < b.count {
            guard b[i] == lt else { buffer.append(b[i]); i += 1; continue }
            if i + 3 < b.count, b[i + 1] == UInt8(ascii: "!"), b[i + 2] == UInt8(ascii: "-") {
                i = (find("-->", from: i + 4) ?? b.count) + 3
                continue
            }
            guard let end = b[i...].firstIndex(of: gt) else { break }
            var k = i + 1
            let closing = k < end && b[k] == slash
            if closing { k += 1 }
            var nameBytes: [UInt8] = []
            while k < end, (b[k] >= 48 && b[k] <= 57) || (b[k] | 32 >= 97 && b[k] | 32 <= 122) {
                nameBytes.append(b[k])
                k += 1
            }
            let name = String(decoding: nameBytes, as: UTF8.self).lowercased()
            let selfClosing = b[end - 1] == slash
            i = end + 1
            if skipped.contains(name) {
                if !closing && !selfClosing { i = find("</" + name, from: i) ?? b.count }
            } else if name == "br" {
                buffer.append(0x0B)
            } else if breaking.contains(name) {
                flush()
                if name.count == 2, name.first == "h", name != "hr" { heading = !closing && !selfClosing }
            }
        }
        flush()
        return out
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "laquo": "«", "raquo": "»",
        "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "hellip": "…", "mdash": "—", "ndash": "–",
        "zwnj": "\u{200C}", "zwj": "\u{200D}", "lrm": "", "rlm": "", "copy": "©", "bull": "•", "middot": "·", "shy": ""]

    static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var rest = Substring(s)
        while let a = rest.firstIndex(of: "&") {
            out += rest[..<a]
            let after = rest.index(after: a)
            if let semi = rest[after...].prefix(12).firstIndex(of: ";") {
                let name = String(rest[after..<semi])
                var value: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    value = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if name.hasPrefix("#") {
                    value = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    value = named[name]
                }
                if let value {
                    out += value
                    rest = rest[rest.index(after: semi)...]
                    continue
                }
            }
            out += "&"
            rest = rest[after...]
        }
        return out + rest
    }

    // MARK: Search

    /// Folds what people don't type: tashkeel, tatweel, hamza forms, ى and ة, Arabic digits. nil = dropped.
    static func fold(_ u: Unicode.Scalar) -> Unicode.Scalar? {
        switch u.value {
        case 0x064B...0x065F, 0x0670, 0x0640, 0x0610...0x061A, 0x06D6...0x06ED, 0x200B...0x200F: return nil
        case 0x0622, 0x0623, 0x0625, 0x0671: return "ا"
        case 0x0649, 0x06CC, 0x0626: return "ي"
        case 0x0624: return "و"
        case 0x0629: return "ه"
        case 0x06A9: return "ك"
        case 0x0660...0x0669: return Unicode.Scalar(u.value - 0x0660 + 48)
        case 0x06F0...0x06F9: return Unicode.Scalar(u.value - 0x06F0 + 48)
        case 65...90: return Unicode.Scalar(u.value + 32)
        case 0x0A: return " "
        default: return u
        }
    }

    static func folded(_ s: String) -> String {
        var v = String.UnicodeScalarView()
        for u in s.unicodeScalars { if let f = fold(u) { v.append(f) } }
        return String(v)
    }

    /// The words around a hit found at `offset` in the folded text.
    static func snippet(_ s: String, foldedOffset offset: Int) -> String {
        let all = Array(s.unicodeScalars)
        var kept = 0, at = 0
        for (i, u) in all.enumerated() {
            if fold(u) != nil {
                if kept == offset { at = i; break }
                kept += 1
            }
        }
        var from = max(0, at - 45)
        while from > 0, from < at, all[from] != " " { from += 1 }
        let to = min(all.count, at + 110)
        var v = String.UnicodeScalarView()
        v.append(contentsOf: all[from..<to])
        let body = String(v).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return (from > 0 ? "… " : "") + body + (to < all.count ? " …" : "")
    }
}
