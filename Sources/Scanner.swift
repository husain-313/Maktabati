import PDFKit
import UIKit
import Vision

/// A word on a page, and where it is (0 to 1, from the bottom left).
struct PageWord: Codable, Sendable {
    var t: String
    var box: CGRect
    var line: Int
}

/// Reads the words off a scanned book's pages, on the phone.
actor PageScanner {
    private let pdf: PDFDocument
    private let languages: [String]

    /// The languages of these books that this phone can read.
    static func languages() -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let known = (try? request.supportedRecognitionLanguages()) ?? []
        return ["ar", "en-US"].compactMap { want in known.first { $0 == want || $0.hasPrefix(want + "-") } }
    }

    init?(url: URL) {
        guard let pdf = PDFDocument(url: url) else { return nil }
        self.pdf = pdf
        languages = Self.languages()
    }

    private typealias Piece = (box: CGRect, text: VNRecognizedText)

    /// nil when the page couldn't be read, empty when nothing is written on it.
    func read(_ index: Int) -> (blocks: [Block], words: [PageWord])? {
        autoreleasepool {
            guard let page = pdf.page(at: index) else { return nil }
            var size = page.bounds(for: .cropBox).size
            if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            let scale = 2000 / max(size.width, size.height, 1)
            let image = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
            guard let cg = image.cgImage else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = languages
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true
            guard (try? VNImageRequestHandler(cgImage: cg).perform([request])) != nil else { return nil }
            let rows = Self.rows((request.results ?? []).compactMap { r in r.topCandidates(1).first.map { (box: r.boundingBox, text: $0) } })
            let words = rows.enumerated().flatMap { n, row in row.flatMap { Self.words($0, line: n) } }
            return (TextParser.paragraphs(Self.lines(rows), page: index + 1), words)
        }
    }

    /// Joins pieces of the same printed line, in reading order.
    private static func rows(_ found: [Piece]) -> [[Piece]] {
        var rows: [[Piece]] = []
        for piece in found.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = rows.last?.first, abs(last.box.midY - piece.box.midY) < min(last.box.height, piece.box.height) * 0.5 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            let arabic = row.contains { $0.text.string.isArabic }
            return row.sorted { arabic ? $0.box.midX > $1.box.midX : $0.box.midX < $1.box.midX }
        }
    }

    /// The text of each line, with a blank one where the page leaves a gap between paragraphs.
    private static func lines(_ rows: [[Piece]]) -> [String] {
        var out: [String] = []
        var bottom: CGFloat?
        let heights = rows.compactMap { $0.map(\.box.height).max() }.sorted()
        let usual = heights.isEmpty ? 0 : heights[heights.count / 2]
        for row in rows {
            let top = row.map(\.box.maxY).max() ?? 0
            if let bottom, bottom - top > usual * 1.3 { out.append("") }
            out.append(row.map(\.text.string).joined(separator: " "))
            bottom = row.map(\.box.minY).min()
        }
        return out
    }

    private static func words(_ piece: Piece, line: Int) -> [PageWord] {
        let s = piece.text.string
        let parts = s.split(whereSeparator: \.isWhitespace)
        guard parts.count > 1 else { return parts.map { PageWord(t: String($0), box: piece.box, line: line) } }
        let boxes = parts.map { (try? piece.text.boundingBox(for: $0.startIndex..<$0.endIndex))?.boundingBox }
        // Some languages only get a box for the whole line. Then each word's share is worked out from its letters.
        let real = boxes.allSatisfy { $0 != nil && $0!.width < piece.box.width * 0.9 } && Set(boxes.map { Int($0!.midX * 2000) }).count == parts.count
        let arabic = s.isArabic
        let letters = CGFloat(max(s.count, 1))
        return parts.enumerated().map { i, part in
            var box = piece.box
            if real, let b = boxes[i] {
                box = CGRect(x: b.minX, y: piece.box.minY, width: b.width, height: piece.box.height)
            } else {
                let from = CGFloat(s.distance(from: s.startIndex, to: part.startIndex)) / letters
                let wide = CGFloat(part.count) / letters * piece.box.width
                box = CGRect(x: arabic ? piece.box.maxX - from * piece.box.width - wide : piece.box.minX + from * piece.box.width,
                             y: piece.box.minY, width: wide, height: piece.box.height)
            }
            return PageWord(t: String(part), box: box, line: line)
        }
    }
}

/// The words of a book's pages: remembered, or read when a page is looked at.
@MainActor
final class PageWords {
    private let id: UUID
    private let url: URL
    private var scanner: PageScanner?
    private var known: [Int: [PageWord]] = [:]
    private var working: [Int: Task<[PageWord], Never>] = [:]

    init(id: UUID, url: URL) { self.id = id; self.url = url }

    nonisolated static func file(_ id: UUID, _ page: Int) -> URL { Library.folder(id).appending(path: "words/\(page).json") }
    nonisolated static func save(_ words: [PageWord], _ id: UUID, _ page: Int) {
        let to = file(id, page)
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(words).write(to: to, options: .atomic)
    }

    func ready(_ page: Int) -> [PageWord]? {
        if known[page] == nil {
            known[page] = (try? Data(contentsOf: Self.file(id, page))).flatMap { try? JSONDecoder().decode([PageWord].self, from: $0) }
        }
        return known[page]
    }

    func page(_ page: Int) async -> [PageWord] {
        if let words = ready(page) { return words }
        if let task = working[page] { return await task.value }
        if scanner == nil { scanner = PageScanner(url: url) }
        guard let scanner else { return [] }
        let id = self.id
        let task = Task { () -> [PageWord] in
            guard let found = await scanner.read(page - 1) else { return [] }
            Self.save(found.words, id, page)
            return found.words
        }
        working[page] = task
        let words = await task.value
        working[page] = nil
        if !words.isEmpty { known[page] = words }
        return words
    }
}

struct Scan: Equatable { var id: UUID; var done: Int; var total: Int }

extension Library {
    /// Goes on with books whose reading was cut short when the app was closed.
    func resumeScans() async {
        for b in books where b.kind == .pdf && !b.hasText && FileManager.default.fileExists(atPath: Self.folder(b.id).appending(path: "scan.json").path) {
            await scanText(b.id)
        }
    }

    /// Gives a scanned book its text. Stops and picks up again where it was, so a long book can take several sittings.
    func scanText(_ id: UUID) async {
        guard scan == nil, let book = book(id), book.kind == .pdf, !book.hasText else { return }
        guard !PageScanner.languages().isEmpty, let scanner = PageScanner(url: Self.file(book)) else {
            message = L("This phone can't read text from these pages.", "هالجهاز ما يقدر يقرأ النص من هالصفحات.")
            return
        }
        let partial = Self.folder(id).appending(path: "scan.json")
        var pages = (try? Data(contentsOf: partial)).flatMap { try? JSONDecoder().decode([[Block]].self, from: $0) } ?? []
        scan = Scan(id: id, done: pages.count, total: book.pages)
        defer { scan = nil }
        var failed = 0
        while pages.count < book.pages {
            guard self.book(id) != nil else { return }
            // iOS doesn't let an app in the background do this work.
            while UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .seconds(1)) }
            UIApplication.shared.isIdleTimerDisabled = true
            let n = pages.count
            var result = await scanner.read(n)
            if result == nil { result = await scanner.read(n) }
            if result == nil { failed += 1 }
            pages.append(result?.blocks ?? [])
            if let words = result?.words { PageWords.save(words, id, n + 1) }
            scan?.done = pages.count
            if failed > 5, failed * 2 > pages.count { break }
            if pages.count % 10 == 0 || pages.count == 1 { try? JSONEncoder().encode(pages).write(to: partial, options: .atomic) }
        }
        UIApplication.shared.isIdleTimerDisabled = false
        let blocks = pages.flatMap { $0 }
        guard pages.count == book.pages, !blocks.isEmpty, Self.write(blocks, id) else {
            try? FileManager.default.removeItem(at: partial)
            message = L("No text could be read from this book.", "ما قدرت أقرأ نص من هالكتاب.")
            return
        }
        try? FileManager.default.removeItem(at: partial)
        update(id) { $0.hasText = true }
    }
}
