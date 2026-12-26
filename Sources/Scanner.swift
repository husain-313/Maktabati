import PDFKit
import UIKit
import Vision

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

    /// nil when the page couldn't be read, empty when nothing is written on it.
    func read(_ index: Int) -> [Block]? {
        autoreleasepool {
            guard let page = pdf.page(at: index) else { return nil }
            let box = page.bounds(for: .cropBox)
            let scale = 2000 / max(box.width, box.height, 1)
            let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .cropBox)
            guard let cg = image.cgImage else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = languages
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true
            guard (try? VNImageRequestHandler(cgImage: cg).perform([request])) != nil else { return nil }
            let found = (request.results ?? []).compactMap { r in r.topCandidates(1).first.map { (box: r.boundingBox, text: $0.string) } }
            return TextParser.paragraphs(Self.lines(found), page: index + 1)
        }
    }

    /// Joins pieces of the same printed line, in reading order, and marks the gaps between paragraphs.
    private static func lines(_ found: [(box: CGRect, text: String)]) -> [String] {
        var rows: [[(box: CGRect, text: String)]] = []
        for piece in found.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = rows.last?.first, abs(last.box.midY - piece.box.midY) < min(last.box.height, piece.box.height) * 0.5 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        var out: [String] = []
        var bottom: CGFloat?
        let heights = rows.compactMap { $0.map(\.box.height).max() }.sorted()
        let usual = heights.isEmpty ? 0 : heights[heights.count / 2]
        for row in rows {
            let arabic = row.contains { $0.text.isArabic }
            let top = row.map(\.box.maxY).max() ?? 0
            if let bottom, bottom - top > usual * 1.3 { out.append("") }
            out.append(row.sorted { arabic ? $0.box.midX > $1.box.midX : $0.box.midX < $1.box.midX }.map(\.text).joined(separator: " "))
            bottom = row.map(\.box.minY).min()
        }
        return out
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
            pages.append(result ?? [])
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
