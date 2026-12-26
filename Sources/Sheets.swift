import SwiftUI

struct MarksSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    /// Headings found in the text, for a file without its own contents list.
    let headings: [Chapter]
    let file: URL?
    let place: Place
    let open: (Place) -> Void

    @State var tab = 0
    /// The PDF's own contents list; nil until it has been read.
    @State private var outline: [Chapter]?
    /// The mark or highlight whose note is being written.
    @State private var editing: UUID?
    @State private var note = ""

    var body: some View {
        let book = library.book(id)
        let marks = book?.marks ?? []
        let highlights = (book?.highlights ?? []).sorted { ($0.page, $0.block, $0.start) < ($1.page, $1.block, $1.start) }
        let chapters = outline.flatMap { $0.isEmpty ? nil : $0 } ?? headings
        let here = chapters.last { $0.place.block >= 0 && place.block >= 0 ? $0.place.block <= place.block : $0.place.page <= max(place.page, 1) }?.id
        NavigationStack {
            List {
                if tab == 0 {
                    ForEach(marks) { markRow($0) }
                } else if tab == 1 {
                    ForEach(highlights) { highlightRow($0) }
                } else {
                    ForEach(chapters) { chapterRow($0, current: $0.id == here) }
                }
            }
            .foregroundStyle(.primary)
            .overlay {
                if tab == 0, marks.isEmpty {
                    ContentUnavailableView(L("No bookmarks yet", "ما حطيت إشارة للحين"), systemImage: "bookmark", description: Text(L("Tap Bookmark while reading, and come back to it from here.", "اضغط «وقفت هنا» وأنت تقرأ، وترجع لمكانك من هني.")))
                } else if tab == 2, outline == nil, headings.isEmpty {
                    ProgressView()
                } else if tab == 2, chapters.isEmpty {
                    ContentUnavailableView(L("No contents list", "ما فيه فهرس"), systemImage: "list.bullet.indent", description: Text(L("This file came without one. Bookmark the start of a chapter to come back to it.", "هالملف جاي بدون فهرس. حط إشارة على بداية الفصل عشان ترجع له.")))
                } else if tab == 1, highlights.isEmpty {
                    ContentUnavailableView(L("No highlights yet", "ما ظللت شي للحين"), systemImage: "highlighter", description: Text(L("Press and hold on the text, select a sentence, then choose Highlight.", "اضغط ضغطة طويلة على النص، حدد الجملة، واختر «تظليل».")))
                }
            }
            .safeAreaInset(edge: .top) {
                Picker(L("List", "القائمة"), selection: $tab) {
                    Text(L("Bookmarks", "إشاراتي")).tag(0)
                    Text(L("Highlights", "التظليل")).tag(1)
                    Text(L("Contents", "الفهرس")).tag(2)
                }
                .pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
                .background(.bar)
            }
            .task { if outline == nil { if let file { outline = await Chapter.outline(file) } else { outline = [] } } }
            .navigationTitle(book?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Done", "تم")) { dismiss() } }
                if tab == 1, !highlights.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: shared(book?.title ?? "", highlights))
                    }
                }
            }
            .alert(L("Note", "ملاحظة"), isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { target in
                TextField(L("For example: a passage to reread", "مثلاً: بداية باب العلم"), text: $note)
                Button(L("Save", "حفظ")) {
                    library.update(id) { b in
                        if let i = b.marks.firstIndex(where: { $0.id == target }) { b.marks[i].note = note }
                        if let i = b.highlights.firstIndex(where: { $0.id == target }) { b.highlights[i].note = note }
                    }
                }
                Button(L("Cancel", "إلغاء"), role: .cancel) {}
            }
        }
    }

    private func chapterRow(_ c: Chapter, current: Bool) -> some View {
        Button { pick(c.place) } label: {
            HStack {
                Text(c.title).fontWeight(current ? .semibold : .regular).foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Spacer()
                if c.place.page > 0 { Text("\(c.place.page)").font(.footnote).monospacedDigit().foregroundStyle(.secondary) }
            }
            .padding(.leading, CGFloat(c.level) * 16)
        }
    }

    private func markRow(_ m: Mark) -> some View {
        Button { pick(m.place) } label: {
            VStack(alignment: .leading, spacing: 4) {
                if !m.note.isEmpty { Text(m.note).font(.headline) }
                if !m.snippet.isEmpty { Text(m.snippet).lineLimit(2).foregroundStyle(m.note.isEmpty ? .primary : .secondary) }
                Text(line(m.place.page, m.date)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .swipeActions {
            Button(L("Delete", "حذف"), role: .destructive) { library.update(id) { $0.marks.removeAll { $0.id == m.id } } }
            Button(L("Note", "ملاحظة")) { write(m.note, on: m.id) }.tint(.orange)
        }
        .contextMenu { Button(L("Write a note", "اكتب ملاحظة"), systemImage: "square.and.pencil") { write(m.note, on: m.id) } }
    }

    private func highlightRow(_ h: Highlight) -> some View {
        Button { pick(Place(block: h.block, frac: 0, page: h.page)) } label: {
            HStack(alignment: .top, spacing: 10) {
                Capsule().fill(Color(UIColor.highlights[min(max(h.color, 0), 2)])).frame(width: 4)
                VStack(alignment: .leading, spacing: 4) {
                    Text(h.text).lineLimit(5)
                    if let n = h.note, !n.isEmpty { Label(n, systemImage: "note.text").font(.subheadline).foregroundStyle(.secondary) }
                    Text(line(h.page, h.date)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions {
            Button(L("Delete", "حذف"), role: .destructive) { library.update(id) { $0.highlights.removeAll { $0.id == h.id } } }
            Button(L("Note", "ملاحظة")) { write(h.note ?? "", on: h.id) }.tint(.orange)
        }
        .contextMenu { Button(L("Write a note", "اكتب ملاحظة"), systemImage: "square.and.pencil") { write(h.note ?? "", on: h.id) } }
    }

    private func write(_ old: String, on target: UUID) { note = old; editing = target }

    private func shared(_ title: String, _ all: [Highlight]) -> String {
        var parts = [title]
        for h in all {
            var s = "«" + h.text + "»"
            if h.page > 0 { s += L(" (page \(h.page))", " (صفحة \(h.page))") }
            if let n = h.note, !n.isEmpty { s += "\n" + n }
            parts.append(s)
        }
        return parts.joined(separator: "\n\n")
    }

    private func pick(_ p: Place) { dismiss(); open(p) }

    private func line(_ page: Int, _ date: Date) -> String {
        (page > 0 ? L("Page \(page) · ", "صفحة \(page) · ") : "") + date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: Lang.arabic ? "ar" : "en")))
    }
}

struct SearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let blocks: [Block]
    var start = ""
    let open: (Place) -> Void

    struct Hit: Identifiable, Sendable { let id: Int; let page: Int; let text: String }
    nonisolated static let limit = 300

    @State private var query = ""
    @State private var hits: [Hit] = []
    @State private var folded: [String]?
    @State private var searched = ""

    var body: some View {
        NavigationStack {
            List {
                if !hits.isEmpty {
                    Section(hits.count == Self.limit ? L("First \(Self.limit) results", "أول \(Self.limit) نتيجة") : L("Results: \(hits.count)", "عدد النتائج: \(hits.count)")) {
                        ForEach(hits) { h in
                            Button { dismiss(); open(Place(block: h.id, frac: 0, page: h.page)) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(h.text)
                                    if h.page > 0 { Text(L("Page \(h.page)", "صفحة \(h.page)")).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .overlay {
                if hits.isEmpty {
                    if searched.isEmpty {
                        ContentUnavailableView(L("Search this book", "ابحث في الكتاب"), systemImage: "magnifyingglass", description: Text(L("Arabic vowel marks and hamzas don't matter.", "اكتب بدون تشكيل ولا همزات، عادي.")))
                    } else {
                        ContentUnavailableView(L("No results for “\(searched)”", "ما لقيت «\(searched)»"), systemImage: "magnifyingglass", description: Text(L("Try a shorter word. Text read from a scan can have mistakes.", "جرب كلمة أقصر، يمكن الكلمة انقرت غلط من صورة الكتاب.")))
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Word or phrase", "كلمة أو جملة"))
            .navigationTitle(L("Search", "بحث"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Done", "تم")) { dismiss() } } }
        }
        .onAppear { if !start.isEmpty { query = start } }
        .task(id: query) { await search() }
    }

    private func search() async {
        let q = TextParser.folded(query).trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { hits = []; searched = ""; return }
        try? await Task.sleep(for: .milliseconds(300))
        if Task.isCancelled { return }
        let blocks = self.blocks
        let ready: [String]
        if let folded { ready = folded } else {
            ready = await Task.detached(priority: .userInitiated) { blocks.map { TextParser.folded($0.t) } }.value
            folded = ready
        }
        if Task.isCancelled { return }
        let found = await Task.detached(priority: .userInitiated) { () -> [Hit] in
            var out: [Hit] = []
            for (i, s) in ready.enumerated() {
                let ns = s as NSString
                let r = ns.range(of: q, options: .literal)
                guard r.location != NSNotFound else { continue }
                let offset = ns.substring(to: r.location).unicodeScalars.count
                out.append(Hit(id: i, page: blocks[i].p, text: TextParser.snippet(blocks[i].t, foldedOffset: offset)))
                if out.count == Self.limit { break }
            }
            return out
        }.value
        if Task.isCancelled { return }
        hits = found
        searched = query
    }
}

struct EditSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State var book: Book
    @State private var newShelf = ""

    private func addShelf() {
        if let name = library.addShelf(newShelf) { book.shelf = name; newShelf = "" }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(L("Title", "اسم الكتاب"), text: $book.title, axis: .vertical)
                TextField(L("Author", "المؤلف"), text: $book.author)
                Picker(L("Category", "التصنيف"), selection: $book.shelf) {
                    Text(L("None", "بدون")).tag(String?.none)
                    ForEach(library.shelves, id: \.self) { Text($0).tag(Optional($0)) }
                }
                HStack {
                    TextField(L("New category", "تصنيف جديد"), text: $newShelf).onSubmit(addShelf)
                    Button(L("Add", "ضيف"), action: addShelf).disabled(newShelf.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle(L("Edit book", "تعديل الكتاب"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "إلغاء")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save", "حفظ")) {
                        let new = book
                        library.update(book.id) { $0.title = new.title; $0.author = new.author; $0.shelf = new.shelf }
                        dismiss()
                    }
                    .disabled(book.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Add, rename, reorder and delete the reader's own categories.
struct ShelvesView: View {
    @EnvironmentObject var library: Library
    @State private var new = ""
    @State private var renaming: String?
    @State private var name = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField(L("New category", "تصنيف جديد"), text: $new).onSubmit(add)
                    Button(L("Add", "ضيف"), action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: { Text(L("For example: Novels, Religious, History, Work.", "مثلاً: روايات، كتب دينية، تاريخ، شغل.")) }
            Section {
                ForEach(library.shelves, id: \.self) { s in
                    Button { name = s; renaming = s } label: {
                        LabeledContent(s, value: "\(library.books.filter { $0.shelf == s }.count)")
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { at in at.map { library.shelves[$0] }.forEach(library.removeShelf) }
                .onMove(perform: library.moveShelves)
            } footer: {
                if !library.shelves.isEmpty { Text(L("Tap to rename. Deleting a category keeps its books.", "اضغط على التصنيف عشان تغير اسمه. إذا حذفته تبقى كتبه.")) }
            }
        }
        .navigationTitle(L("Categories", "التصنيفات")).navigationBarTitleDisplayMode(.inline)
        .toolbar { if !library.shelves.isEmpty { EditButton() } }
        .alert(L("Rename category", "غيّر اسم التصنيف"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { old in
            TextField(L("Name", "الاسم"), text: $name)
            Button(L("Save", "حفظ")) { library.renameShelf(old, to: name) }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        }
    }

    private func add() { if library.addShelf(new) != nil { new = "" } }
}
