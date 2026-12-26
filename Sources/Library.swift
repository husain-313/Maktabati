import SwiftUI
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class Library: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published private(set) var words: [Word] = []
    @Published var scan: Scan?
    @Published var busy: String?
    @Published var message: String?
    /// Files copied into the app's folder from a computer, waiting to be added.
    @Published var waiting: [URL] = []

    nonisolated static let root = URL.applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory)
    nonisolated static func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }
    nonisolated static func file(_ b: Book) -> URL { folder(b.id).appending(path: "book." + b.kind.rawValue) }
    nonisolated static func textFile(_ id: UUID) -> URL { folder(id).appending(path: "text.json") }
    nonisolated static func cover(_ id: UUID) -> URL { folder(id).appending(path: "cover.jpg") }
    nonisolated private static var wordsFile: URL { root.appending(path: "words.json") }
    nonisolated private static var index: URL { root.appending(path: "library.json") }

    /// The reader's categories, in their order.
    @Published private(set) var shelves = UserDefaults.standard.stringArray(forKey: "shelves") ?? []

    init() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.index) {
            if let saved = try? JSONDecoder().decode([Book].self, from: data) {
                books = saved
                keepOldShelves()
            } else {
                // Never overwrite a list we couldn't read.
                try? FileManager.default.copyItem(at: Self.index, to: Self.root.appending(path: "library-\(Int(Date().timeIntervalSince1970)).bak"))
            }
        }
        words = (try? Data(contentsOf: Self.wordsFile)).flatMap { try? JSONDecoder().decode([Word].self, from: $0) } ?? []
        findWaiting()
    }

    // MARK: Reading time

    /// Seconds read on each day, "2026-01-31": 1200.
    @Published private(set) var days = UserDefaults.standard.dictionary(forKey: "days") as? [String: Int] ?? [:]
    private var pending = 0

    private static func key(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    func read(seconds: Int) {
        pending += seconds
        guard pending >= 5 else { return }
        days[Self.key(Date()), default: 0] += pending
        pending = 0
        UserDefaults.standard.set(days, forKey: "days")
    }
    var minutesToday: Int { (days[Self.key(Date())] ?? 0) / 60 }
    /// Days in a row with at least a minute of reading. Today may still be empty.
    var streak: Int {
        let cal = Calendar(identifier: .gregorian)
        func read(_ back: Int) -> Bool {
            guard let d = cal.date(byAdding: .day, value: -back, to: Date()) else { return false }
            return (days[Self.key(d)] ?? 0) >= 60
        }
        var n = 0
        var back = read(0) ? 0 : 1
        while read(back) { n += 1; back += 1 }
        return n
    }

    func setKnown(_ id: UUID, _ known: Bool) {
        if let i = words.firstIndex(where: { $0.id == id }) { words[i].known = known; saveWords() }
    }

    /// The newest first, each word once.
    func keep(_ p: Picked, from book: String) {
        words.removeAll { $0.text == p.text }
        words.insert(Word(text: p.text, sentence: p.sentence, book: book), at: 0)
        saveWords()
    }
    func removeWords(_ at: IndexSet) { words.remove(atOffsets: at); saveWords() }
    private func saveWords() { try? JSONEncoder().encode(words).write(to: Self.wordsFile, options: .atomic) }

    private func save() {
        do { try JSONEncoder().encode(books).write(to: Self.index, options: .atomic) }
        catch { message = L("Couldn't save your changes. Check that the phone has free space.", "ما قدرت أحفظ التغييرات. تأكد إن في الجهاز مساحة فاضية.") }
    }

    func book(_ id: UUID) -> Book? { books.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout Book) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        change(&books[i])
        save()
    }

    func delete(_ id: UUID) {
        books.removeAll { $0.id == id }
        save()
        try? FileManager.default.removeItem(at: Self.folder(id))
    }

    // MARK: Restoring a backup

    func put(_ b: Book) { books.append(b); save() }
    func take(words old: [Word], days oldDays: [String: Int], shelves oldShelves: [String]) {
        words += old.filter { w in !words.contains { $0.text == w.text } }
        saveWords()
        days.merge(oldDays) { max($0, $1) }
        UserDefaults.standard.set(days, forKey: "days")
        oldShelves.forEach { addShelf($0) }
    }

    // MARK: Categories

    /// The two fixed shelves of the first versions become ordinary categories.
    private func keepOldShelves() {
        for (old, name) in [("religious", L("Religious", "كتب دينية")), ("novel", L("Novels", "روايات"))] where books.contains(where: { $0.shelf == old }) {
            for i in books.indices where books[i].shelf == old { books[i].shelf = name }
            addShelf(name)
            save()
        }
    }
    private func saveShelves() { UserDefaults.standard.set(shelves, forKey: "shelves") }

    /// The name as it was kept, or nil when it was blank.
    @discardableResult
    func addShelf(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if !shelves.contains(name) { shelves.append(name); saveShelves() }
        return name
    }
    func renameShelf(_ old: String, to raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != old, let i = shelves.firstIndex(of: old) else { return }
        if shelves.contains(name) { shelves.remove(at: i) } else { shelves[i] = name }
        for i in books.indices where books[i].shelf == old { books[i].shelf = name }
        saveShelves()
        save()
    }
    /// The books stay, without a category.
    func removeShelf(_ name: String) {
        shelves.removeAll { $0 == name }
        for i in books.indices where books[i].shelf == name { books[i].shelf = nil }
        saveShelves()
        save()
    }
    func moveShelves(_ from: IndexSet, _ to: Int) { shelves.move(fromOffsets: from, toOffset: to); saveShelves() }

    // MARK: Adding books

    func findWaiting() {
        let known = ["pdf", "epub", "txt"]
        let all = FileManager.default.enumerator(at: .documentsDirectory, includingPropertiesForKeys: nil)
        waiting = (all?.allObjects as? [URL] ?? []).filter { known.contains($0.pathExtension.lowercased()) }
    }

    nonisolated static func baseName(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces)
    }

    func add(_ urls: [URL]) async {
        guard busy == nil else { return }
        // Texts go last, so each one finds the PDF it belongs to.
        let ordered = urls.sorted { ($0.pathExtension.lowercased() == "txt" ? 1 : 0) < ($1.pathExtension.lowercased() == "txt" ? 1 : 0) }
        var failed: [String] = []
        var added: [UUID] = []
        // Our own copies: the shared folder, and what the picker left in the temporary one.
        let ours = [URL.documentsDirectory, URL.temporaryDirectory].map { $0.resolvingSymlinksInPath().path }
        for (n, url) in ordered.enumerated() {
            let base = Self.baseName(url)
            busy = ordered.count > 1 ? L("Adding \(n + 1) of \(ordered.count)", "أضيف \(n + 1) من \(ordered.count)") : L("Adding the book", "أضيف الكتاب")
            var ok = false
            if url.pathExtension.lowercased() == "txt",
               let owner = books.first(where: { $0.kind == .pdf && !$0.hasText && $0.source == base }) {
                ok = await attach(url, to: owner.id)
            } else if let book = await Task.detached(priority: .userInitiated, operation: { Self.make(url) }).value {
                books.insert(book, at: 0)
                added.append(book.id)
                save()
                ok = true
            }
            if !ok { failed.append(base) }
            else if ours.contains(where: { url.resolvingSymlinksInPath().path.hasPrefix($0) }) { try? FileManager.default.removeItem(at: url) }
        }
        busy = nil
        findWaiting()
        // Scanned books get their text right away, without being asked.
        Task { for id in added { await scanText(id) } }
        if !failed.isEmpty { message = L("Couldn't open:\n", "ما قدرت أفتح:\n") + failed.joined(separator: "\n") }
    }

    /// Gives a scanned PDF its text ("===== صفحة N =====" files).
    @discardableResult
    func attach(_ url: URL, to id: UUID) async -> Bool {
        let done = await Task.detached(priority: .userInitiated) { () -> Bool in
            guard let data = Self.read(url) else { return false }
            let blocks = TextParser.blocks(text: TextParser.decode(data))
            guard blocks.contains(where: { $0.p > 0 }) else { return false }
            return Self.write(blocks, id)
        }.value
        if done { update(id) { $0.hasText = true; $0.place.block = -1 } }
        return done
    }

    nonisolated static func write(_ blocks: [Block], _ id: UUID) -> Bool {
        guard let data = try? JSONEncoder().encode(blocks) else { return false }
        return (try? data.write(to: textFile(id), options: .atomic)) != nil
    }

    /// Reads through the file coordinator, so files still in iCloud are downloaded first.
    nonisolated private static func read(_ url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { data = try? Data(contentsOf: $0) }
        return data
    }

    nonisolated private static func copy(_ url: URL, to target: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var ok = false
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) {
            ok = (try? FileManager.default.copyItem(at: $0, to: target)) != nil
        }
        return ok
    }

    nonisolated private static func make(_ url: URL) -> Book? {
        guard let kind = BookKind(rawValue: url.pathExtension.lowercased()) else { return nil }
        let base = baseName(url)
        let title = base.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"^#?\d+\)\s*"#, with: "", options: .regularExpression)
        var book = Book(title: title, source: base, kind: kind)
        let dir = folder(book.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var good = false
        defer { if !good { try? FileManager.default.removeItem(at: dir) } }
        guard copy(url, to: file(book)) else { return nil }

        var blocks: [Block] = []
        switch kind {
        case .txt:
            guard let data = try? Data(contentsOf: file(book)) else { return nil }
            blocks = TextParser.blocks(text: TextParser.decode(data))
            book.pages = blocks.last?.p ?? 0
            guard !blocks.isEmpty else { return nil }
        case .epub:
            guard let epub = Epub(url: file(book)) else { return nil }
            blocks = epub.blocks
            if !epub.title.isEmpty { book.title = epub.title }
            book.author = epub.author
            if let data = epub.cover, let image = UIImage(data: data) { saveCover(image, book.id) }
        case .pdf:
            guard let pdf = PDFDocument(url: file(book)), pdf.pageCount > 0, !pdf.isLocked else { return nil }
            book.pages = pdf.pageCount
            if let page = pdf.page(at: 0) { saveCover(page.thumbnail(of: CGSize(width: 420, height: 600), for: .cropBox), book.id) }
            blocks = pdfText(pdf)
            // The book as it was printed. Its text is one tap away.
            book.mode = .page
        }
        if !blocks.isEmpty {
            guard write(blocks, book.id) else { return nil }
            book.hasText = true
        }
        good = true
        return book
    }

    nonisolated private static func saveCover(_ image: UIImage, _ id: UUID) {
        let scale = min(1, 420 / max(image.size.width, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        try? small.jpegData(compressionQuality: 0.8)?.write(to: cover(id))
    }

    /// The PDF's own text, or nothing when its pages are pictures.
    nonisolated private static func pdfText(_ pdf: PDFDocument) -> [Block] {
        let n = pdf.pageCount
        let sample = stride(from: 0, to: n, by: max(1, n / 10)).map { pdf.page(at: $0)?.string?.count ?? 0 }
        guard sample.filter({ $0 > 150 }).count * 2 > sample.count else { return [] }
        var out: [Block] = []
        for i in 0..<n {
            autoreleasepool {
                let s = (pdf.page(at: i)?.string ?? "").precomposedStringWithCompatibilityMapping
                let lines = TextParser.clean(s).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                out += TextParser.paragraphs(lines, page: i + 1)
            }
        }
        return out
    }
}
