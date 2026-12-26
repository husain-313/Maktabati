import SwiftUI

/// Every highlight and bookmark, from all books, in one place.
struct NotebookView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var router: Router
    @State private var bookmarks = false
    @State private var query = ""

    private func has(_ s: String) -> Bool {
        let q = TextParser.folded(query).trimmingCharacters(in: .whitespaces)
        return q.isEmpty || TextParser.folded(s).contains(q)
    }
    private func highlights(_ b: Book) -> [Highlight] {
        b.highlights.filter { has($0.text + " " + ($0.note ?? "")) }.sorted { ($0.page, $0.block, $0.start) < ($1.page, $1.block, $1.start) }
    }
    private func marks(_ b: Book) -> [Mark] { b.marks.filter { has($0.snippet + " " + $0.note) } }
    private var books: [Book] { library.books.filter { bookmarks ? !marks($0).isEmpty : !highlights($0).isEmpty } }

    var body: some View {
        NavigationStack {
            List {
                Picker(L("Show", "اعرض"), selection: $bookmarks) {
                    Text(L("Highlights", "التظليل")).tag(false)
                    Text(L("Bookmarks", "الإشارات")).tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                ForEach(books) { b in
                    Section(b.title) {
                        if bookmarks {
                            ForEach(marks(b)) { m in
                                row(b, m.place, color: nil, text: m.snippet.isEmpty ? L("Page \(m.place.page)", "صفحة \(m.place.page)") : m.snippet, note: m.note, page: m.place.page)
                            }
                        } else {
                            ForEach(highlights(b)) { h in
                                row(b, Place(block: h.block, frac: 0, page: h.page), color: UIColor.highlights[min(max(h.color, 0), 2)], text: h.text, note: h.note ?? "", page: h.page)
                            }
                        }
                    }
                }
            }
            .overlay {
                if books.isEmpty {
                    ContentUnavailableView(query.isEmpty ? L("Nothing saved yet", "ما حفظت شي للحين") : L("No matches", "ما في نتائج"), systemImage: "highlighter",
                        description: Text(L("Press and hold on a sentence while reading, then choose Highlight.", "اضغط ضغطة طويلة على جملة وأنت تقرأ، واختر «تظليل».")))
                }
            }
            .navigationTitle(L("Notebook", "دفتري"))
            .searchable(text: $query, prompt: L("Search your notes", "ابحث في دفترك"))
        }
    }

    private func row(_ b: Book, _ place: Place, color: UIColor?, text: String, note: String, page: Int) -> some View {
        Button { router.open(b.id, at: place) } label: {
            HStack(alignment: .top, spacing: 12) {
                if let color { Capsule().fill(Color(color)).frame(width: 4) } else { Image(systemName: "bookmark.fill").foregroundStyle(.tint) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(text).lineLimit(6)
                    if !note.isEmpty { Label(note, systemImage: "note.text").font(.subheadline).foregroundStyle(.secondary) }
                    if page > 0 { Text(L("Page \(page)", "صفحة \(page)")).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .foregroundStyle(.primary)
    }
}
