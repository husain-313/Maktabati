import SwiftUI
import UIKit

/// A word looked up while reading, with the sentence it came from.
struct Word: Codable, Identifiable, Sendable {
    var id = UUID()
    var text: String
    var sentence: String
    var book: String
    var date = Date()
    var known: Bool?
}

/// What was picked in the text, on its way to the dictionary or the translator.
struct Picked {
    var text: String
    var sentence: String

    /// Dictionaries list words without tashkeel or the punctuation around them.
    private static func plain(_ s: String) -> String {
        var v = String.UnicodeScalarView()
        for u in s.unicodeScalars where !(0x064B...0x0652).contains(u.value) && u.value != 0x0640 { v.append(u) }
        return String(v).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
    }

    init?(text: String, sentence: String) {
        self.text = Self.plain(text)
        self.sentence = sentence
        if self.text.isEmpty { return nil }
    }

    init?(_ range: NSRange, in block: String) {
        let ns = block as NSString
        guard range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
        text = Self.plain(ns.substring(with: range))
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

/// The share menu. Picking Claude there uses the reader's own Claude app and plan, with no key in this app.
/// It is shown by UIKit itself: inside a SwiftUI sheet, it closes on its own when another app opens and can leave an
/// empty sheet over the book that takes every touch.
@MainActor
enum ShareMenu {
    static func show(_ text: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              var top = (scene.keyWindow ?? scene.windows.first)?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let menu = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        // An iPad shows it as a bubble, which needs a place.
        menu.popoverPresentationController?.sourceView = top.view
        menu.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        menu.popoverPresentationController?.permittedArrowDirections = []
        top.present(menu, animated: true)
    }
}

struct WordsView: View {
    @EnvironmentObject var library: Library
    @State private var lookup: Lookup?
    @State private var reviewing = false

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
                    ContentUnavailableView(L("No words yet", "ما عندك كلمات للحين"), systemImage: "character.book.closed",
                                           description: Text(L("Select a word while reading and tap Meaning or Translate. It's kept here with its sentence.", "حدد كلمة وأنت تقرأ واضغط «المعنى» أو «ترجمة»، وتنحفظ هني مع جملتها.")))
                }
            }
            .navigationTitle(L("Words", "كلماتي"))
            .toolbar {
                if !library.words.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: library.words.map { "\($0.text): \($0.sentence)" }.joined(separator: "\n\n"))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if library.words.contains(where: { $0.known != true }) {
                    Button(L("Review my words", "راجع كلماتي"), systemImage: "rectangle.on.rectangle") { reviewing = true }
                        .buttonStyle(.borderedProminent).controlSize(.large).padding(.bottom, 8)
                }
            }
            .sheet(isPresented: $reviewing) { ReviewSheet().inAppLanguage() }
            .sheet(item: $lookup) { DictionarySheet(text: $0.text).ignoresSafeArea() }
        }
    }
}

/// Flashcards of the words not known yet.
struct ReviewSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var cards: [Word] = []
    @State private var at = 0
    @State private var hint = false
    @State private var lookup: Lookup?

    var body: some View {
        NavigationStack {
            Group {
                if at < cards.count {
                    card(cards[at])
                } else {
                    ContentUnavailableView(L("Review finished", "خلصت المراجعة"), systemImage: "checkmark.circle", description: Text(L("Words you didn't know come back next time.", "الكلمات اللي ما عرفتها ترجع لك المرة الجاية.")))
                }
            }
            .navigationTitle(at < cards.count ? L("\(at + 1) of \(cards.count)", "\(at + 1) من \(cards.count)") : L("Review", "المراجعة"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Done", "تم")) { dismiss() } } }
            .sheet(item: $lookup) { DictionarySheet(text: $0.text).ignoresSafeArea() }
        }
        .onAppear { if cards.isEmpty { cards = library.words.filter { $0.known != true }.shuffled() } }
    }

    private func card(_ w: Word) -> some View {
        VStack(spacing: 22) {
            Spacer()
            Text(w.text).font(.largeTitle.bold()).multilineTextAlignment(.center)
            if hint {
                Text(w.sentence).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else {
                Button(L("Show the sentence", "شوف الجملة")) { hint = true }
            }
            Button(L("Meaning", "المعنى"), systemImage: "character.book.closed") { lookup = Lookup(text: w.text) }
            Spacer()
            HStack(spacing: 12) {
                Button { next(w, known: false) } label: { Text(L("Didn't know", "ما عرفتها")).frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                Button { next(w, known: true) } label: { Text(L("Knew it", "عرفتها")).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(24)
    }

    private func next(_ w: Word, known: Bool) {
        library.setKnown(w.id, known)
        hint = false
        at += 1
    }
}
