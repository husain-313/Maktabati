import AppleArchive
import Foundation
import System
import UIKit

/// One file with everything: books, places, highlights, notes, words, categories and reading days.
enum Backup {
    struct Extras: Codable { var days: [String: Int]; var shelves: [String]; var style: Data? }
    enum Problem: Error { case write, read, empty }

    static func pack(_ folder: URL, to file: URL) throws {
        try? FileManager.default.removeItem(at: file)
        guard let out = ArchiveByteStream.fileStream(path: FilePath(file.path), mode: .writeOnly, options: [.create, .truncate], permissions: FilePermissions(rawValue: 0o644)) else { throw Problem.write }
        defer { try? out.close() }
        guard let small = ArchiveByteStream.compressionStream(using: .lzfse, writingTo: out) else { throw Problem.write }
        defer { try? small.close() }
        guard let encoder = ArchiveStream.encodeStream(writingTo: small), let keys = ArchiveHeader.FieldKeySet("TYP,PAT,DAT,MTM") else { throw Problem.write }
        defer { try? encoder.close() }
        try encoder.writeDirectoryContents(archiveFrom: FilePath(folder.path), keySet: keys)
    }

    static func unpack(_ file: URL, to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let source = ArchiveByteStream.fileStream(path: FilePath(file.path), mode: .readOnly, options: [], permissions: FilePermissions(rawValue: 0o644)) else { throw Problem.read }
        defer { try? source.close() }
        guard let large = ArchiveByteStream.decompressionStream(readingFrom: source) else { throw Problem.read }
        defer { try? large.close() }
        guard let decoder = ArchiveStream.decodeStream(readingFrom: large) else { throw Problem.read }
        defer { try? decoder.close() }
        guard let writer = ArchiveStream.extractStream(extractingTo: FilePath(folder.path), flags: [.ignoreOperationNotPermitted]) else { throw Problem.read }
        defer { try? writer.close() }
        _ = try ArchiveStream.process(readingFrom: decoder, writingTo: writer)
    }
}

extension Library {
    /// The finished file, or nil after saying what went wrong.
    func makeBackup() async -> URL? {
        guard busy == nil else { return nil }
        busy = L("Making the backup", "أجهز النسخة الاحتياطية")
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = nil; UIApplication.shared.isIdleTimerDisabled = false }
        let extras = Backup.Extras(days: days, shelves: shelves, style: UserDefaults.standard.data(forKey: "style"))
        let day = Date().formatted(.iso8601.year().month().day())
        let file = URL.temporaryDirectory.appending(path: "Maktabati \(day).maktabati")
        let done = await Task.detached(priority: .userInitiated) { () -> Bool in
            do {
                try JSONEncoder().encode(extras).write(to: Self.root.appending(path: "extras.json"), options: .atomic)
                try Backup.pack(Self.root, to: file)
                return true
            } catch { return false }
        }.value
        guard done else {
            try? FileManager.default.removeItem(at: file)
            message = L("Couldn't make the backup. Check that the phone has free space.", "ما قدرت أسوي النسخة. تأكد إن في الجهاز مساحة فاضية.")
            return nil
        }
        return file
    }

    /// Adds what the backup has to what is here. Nothing already in the library is lost.
    func restoreBackup(_ file: URL) async {
        guard busy == nil else { return }
        busy = L("Restoring", "أرجّع النسخة")
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = nil; UIApplication.shared.isIdleTimerDisabled = false }
        let folder = URL.temporaryDirectory.appending(path: "restore-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: file) }
        let saved = await Task.detached(priority: .userInitiated) { () -> (books: [Book], words: [Word], extras: Backup.Extras?)? in
            func load<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
                (try? Data(contentsOf: folder.appending(path: name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
            }
            guard (try? Backup.unpack(file, to: folder)) != nil, let books = load("library.json", [Book].self) else { return nil }
            return (books, load("words.json", [Word].self) ?? [], load("extras.json", Backup.Extras.self))
        }.value
        guard let saved else {
            message = L("This isn't a Maktabati backup, or it is damaged.", "هالملف مو نسخة احتياطية من مكتبتي، أو إنه خربان.")
            return
        }
        var added = 0, failed = 0
        for old in saved.books {
            if book(old.id) != nil {
                update(old.id) { now in
                    now.highlights += old.highlights.filter { h in !now.highlights.contains { $0.id == h.id } }
                    now.marks += old.marks.filter { m in !now.marks.contains { $0.id == m.id } }
                }
            } else if (try? FileManager.default.moveItem(at: folder.appending(path: old.id.uuidString), to: Self.folder(old.id))) != nil {
                put(old)
                added += 1
            } else {
                failed += 1
            }
        }
        take(words: saved.words, days: saved.extras?.days ?? [:], shelves: saved.extras?.shelves ?? [])
        message = failed == 0 ? L("Backup restored. Books added: \(added)", "رجعت النسخة. كتب انضافت: \(added)")
                              : L("Books added: \(added). Couldn't restore: \(failed)", "كتب انضافت: \(added). ما رجعت: \(failed)")
    }
}
