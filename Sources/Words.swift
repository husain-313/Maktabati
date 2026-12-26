import SwiftUI
import UIKit

/// A word looked up while reading, with the sentence it came from.
struct Word: Codable, Identifiable, Sendable {
    var id = UUID()
    var text: String
    var sentence: String
    var book: String
    var date = Date()
}

/// What was picked in the text, on its way to the dictionary or the translator.
struct Picked {
    var text: String
    var sentence: String

    init?(_ range: NSRange, in block: String) {
        let ns = block as NSString
        guard range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
        // Dictionaries list words without tashkeel or the punctuation around them.
        var plain = String.UnicodeScalarView()
        for u in ns.substring(with: range).unicodeScalars where !(0x064B...0x0652).contains(u.value) && u.value != 0x0640 { plain.append(u) }
        text = String(plain).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
        guard !text.isEmpty else { return nil }

        let ends = CharacterSet(charactersIn: ".!?؟\n")
        let before = ns.rangeOfCharacter(from: ends, options: .backwards, range: NSRange(location: 0, length: range.location))
        let from = max(before.location == NSNotFound ? 0 : NSMaxRange(before), range.location - 120)
        let tail = NSMaxRange(range)
        let after = ns.rangeOfCharacter(from: ends, range: NSRange(location: tail, length: ns.length - tail))
        let to = min(after.location == NSNotFound ? ns.length : NSMaxRange(after), tail + 120)
        sentence = ns.substring(with: ns.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: to - from)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// More than a few words is a phrase: that gets translated, not looked up.
    var isWord: Bool { text.split(separator: " ").count <= 3 }
}

struct Lookup: Identifiable { let id = UUID(); let text: String }

/// The dictionaries that come with the iPhone. They work offline once downloaded.
struct DictionarySheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: text) }
    func updateUIViewController(_ v: UIReferenceLibraryViewController, context: Context) {}
}

struct WordsSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var lookup: Lookup?

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.words) { w in
                    Button { lookup = Lookup(text: w.text) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(w.text).font(.headline)
                            if w.sentence != w.text { Text(w.sentence).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                            Text(w.book).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { library.removeWords($0) }
            }
            .overlay {
                if library.words.isEmpty {
                    ContentUnavailableView("ما عندك كلمات للحين", systemImage: "character.book.closed",
                                           description: Text("حدد كلمة وأنت تقرأ واضغط «المعنى» أو «ترجمة»، وتنحفظ هني مع جملتها."))
                }
            }
            .navigationTitle("كلماتي")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("تم") { dismiss() } }
                if !library.words.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: library.words.map { "\($0.text): \($0.sentence)" }.joined(separator: "\n\n"))
                    }
                }
            }
            .sheet(item: $lookup) { DictionarySheet(text: $0.text).ignoresSafeArea() }
        }
    }
}
