import SwiftUI

struct MarksSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    let headings: [(Int, String)]
    let open: (Place) -> Void

    @State private var tab = 0
    /// The mark or highlight whose note is being written.
    @State private var editing: UUID?
    @State private var note = ""

    var body: some View {
        let book = library.book(id)
        let marks = book?.marks ?? []
        let highlights = (book?.highlights ?? []).sorted { ($0.block, $0.start) < ($1.block, $1.start) }
        NavigationStack {
            List {
                if tab == 0 {
                    ForEach(marks) { m in
                        Button { pick(m.place) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                if !m.note.isEmpty { Text(m.note).font(.headline) }
                                if !m.snippet.isEmpty { Text(m.snippet).lineLimit(2).foregroundStyle(m.note.isEmpty ? .primary : .secondary) }
                                Text(line(m.place.page, m.date)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("حذف", role: .destructive) { library.update(id) { $0.marks.removeAll { $0.id == m.id } } }
                            Button("ملاحظة") { note = m.note; editing = m.id }.tint(.orange)
                        }
                        .contextMenu { Button("اكتب ملاحظة", systemImage: "square.and.pencil") { note = m.note; editing = m.id } }
                    }
                } else if tab == 1 {
                    ForEach(highlights) { h in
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
                            Button("حذف", role: .destructive) { library.update(id) { $0.highlights.removeAll { $0.id == h.id } } }
                            Button("ملاحظة") { note = h.note ?? ""; editing = h.id }.tint(.orange)
                        }
                        .contextMenu { Button("اكتب ملاحظة", systemImage: "square.and.pencil") { note = h.note ?? ""; editing = h.id } }
                    }
                } else {
                    ForEach(headings, id: \.0) { n, name in
                        Button(name) { pick(Place(block: n, frac: 0, page: 0)) }
                    }
                }
            }
            .foregroundStyle(.primary)
            .overlay {
                if tab == 0, marks.isEmpty {
                    ContentUnavailableView("ما حطيت إشارة للحين", systemImage: "bookmark", description: Text("اضغط «وقفت هنا» وأنت تقرأ، وترجع لمكانك من هني."))
                } else if tab == 1, highlights.isEmpty {
                    ContentUnavailableView("ما ظللت شي للحين", systemImage: "highlighter", description: Text("اضغط ضغطة طويلة على النص، حدد الجملة، واختر «تظليل»."))
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("القائمة", selection: $tab) {
                    Text("إشاراتي").tag(0)
                    Text("التظليل").tag(1)
                    if !headings.isEmpty { Text("الفهرس").tag(2) }
                }
                .pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
                .background(.bar)
            }
            .navigationTitle(book?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("تم") { dismiss() } }
                if tab == 1, !highlights.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: ([book?.title ?? ""] + highlights.map { "«\($0.text)»" + ($0.page > 0 ? " (صفحة \($0.page))" : "") + ($0.note.map { $0.isEmpty ? "" : "\n" + $0 } ?? "") }).joined(separator: "\n\n"))
                    }
                }
            }
            .alert("ملاحظة", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { target in
                TextField("مثلاً: بداية باب العلم", text: $note)
                Button("حفظ") {
                    library.update(id) { b in
                        if let i = b.marks.firstIndex(where: { $0.id == target }) { b.marks[i].note = note }
                        if let i = b.highlights.firstIndex(where: { $0.id == target }) { b.highlights[i].note = note }
                    }
                }
                Button("إلغاء", role: .cancel) {}
            }
        }
    }

    private func pick(_ p: Place) { dismiss(); open(p) }

    private func line(_ page: Int, _ date: Date) -> String {
        (page > 0 ? "صفحة \(page) · " : "") + date.formatted(date: .abbreviated, time: .shortened)
    }
}

struct SearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let blocks: [Block]
    var start = ""
    let open: (Place) -> Void

    struct Hit: Identifiable, Sendable { let id: Int; let page: Int; let text: String }
    static let limit = 300

    @State private var query = ""
    @State private var hits: [Hit] = []
    @State private var folded: [String]?
    @State private var searched = ""

    var body: some View {
        NavigationStack {
            List {
                if !hits.isEmpty {
                    Section(hits.count == Self.limit ? "أول \(Self.limit) نتيجة" : "عدد النتائج: \(hits.count)") {
                        ForEach(hits) { h in
                            Button { dismiss(); open(Place(block: h.id, frac: 0, page: h.page)) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(h.text)
                                    if h.page > 0 { Text("صفحة \(h.page)").font(.caption).foregroundStyle(.secondary) }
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
                        ContentUnavailableView("ابحث في الكتاب", systemImage: "magnifyingglass", description: Text("اكتب بدون تشكيل ولا همزات، عادي."))
                    } else {
                        ContentUnavailableView("ما لقيت «\(searched)»", systemImage: "magnifyingglass", description: Text("جرب كلمة أقصر، يمكن الكلمة انقرت غلط من صورة الكتاب."))
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "كلمة أو جملة")
            .navigationTitle("بحث")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("تم") { dismiss() } } }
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

    var body: some View {
        NavigationStack {
            Form {
                TextField("اسم الكتاب", text: $book.title, axis: .vertical)
                TextField("المؤلف", text: $book.author)
                Picker("الرف", selection: $book.shelf) { ForEach(Shelf.allCases) { Text($0.name).tag($0) } }
            }
            .navigationTitle("تعديل الكتاب")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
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
