import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var styles: StyleStore
    @Environment(\.scenePhase) private var phase

    enum Filter: String, CaseIterable, Identifiable {
        case all = "الكل", reading = "أقرأه الحين", religious = "كتب دينية", novel = "روايات", done = "خلصته"
        var id: String { rawValue }
        func has(_ b: Book) -> Bool {
            switch self {
            case .all: true
            case .reading: b.reading
            case .religious: b.shelf == .religious
            case .novel: b.shelf == .novel
            case .done: b.finished
            }
        }
    }
    enum Pick: Identifiable {
        case books(Shelf), text(UUID)
        var id: String {
            switch self { case .books(let s): s.rawValue; case .text(let id): id.uuidString }
        }
        var types: [UTType] { if case .text = self { [.plainText] } else { [.pdf, .epub, .plainText] } }
        var many: Bool { if case .text = self { false } else { true } }
    }
    struct Opened: Identifiable { let id: UUID }

    @State private var filter = Filter.all
    @State private var query = ""
    @State private var pick: Pick?
    @State private var showWords = false
    @State private var opened: Opened?
    @State private var editing: Book?
    @State private var deleting: Book?
    @State private var shot = ""

    private var shown: [Book] {
        let q = TextParser.folded(query).trimmingCharacters(in: .whitespaces)
        return library.books
            .filter { filter.has($0) && (q.isEmpty || TextParser.folded($0.title + " " + $0.author).contains(q)) }
            .sorted { ($0.opened ?? $0.added) > ($1.opened ?? $1.added) }
    }
    private var current: Book? { library.books.filter(\.reading).max { $0.opened! < $1.opened! } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !library.waiting.isEmpty { arrivals }
                    if let current, query.isEmpty, filter == .all { resume(current) }
                    if query.isEmpty, filter == .all, library.minutesToday > 0 || library.streak > 0 { habit }
                    if !library.books.isEmpty { chips }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 16, alignment: .top)], spacing: 22) {
                        ForEach(shown) { b in cell(b) }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 30)
            }
            .overlay {
                if library.books.isEmpty, library.waiting.isEmpty {
                    ContentUnavailableView {
                        Label("مكتبتك فاضية", systemImage: "books.vertical")
                    } description: {
                        Text("ضيف أول كتاب من ملفاتك.")
                    } actions: { Menu("ضيف كتاب") { addMenu }.buttonStyle(.borderedProminent) }
                } else if shown.isEmpty, !library.books.isEmpty {
                    ContentUnavailableView("ما في كتب هني", systemImage: "books.vertical")
                }
            }
            .navigationTitle("مكتبتي")
            .searchable(text: $query, prompt: "اسم الكتاب أو المؤلف")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showWords = true } label: { Image(systemName: "character.book.closed") }.accessibilityLabel("كلماتي")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu { addMenu } label: { Image(systemName: "plus") }.accessibilityLabel("ضيف كتاب")
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let busy = library.busy {
                HStack(spacing: 10) { ProgressView(); Text(busy).monospacedDigit() }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule()).padding(.bottom, 20)
            }
        }
        .sheet(item: $pick) { p in
            FilePicker(types: p.types, many: p.many) { urls in
                pick = nil
                guard !urls.isEmpty else { return }
                Task {
                    switch p {
                    case .books(let shelf): await library.add(urls, to: shelf)
                    case .text(let id):
                        if await !library.attach(urls[0], to: id) {
                            library.message = "هالملف ما فيه أرقام صفحات، فما أقدر أربطه بالكتاب."
                        }
                    }
                }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $opened) { ReaderView(id: $0.id, shot: shot) }
        .sheet(item: $editing) { EditSheet(book: $0) }
        .sheet(isPresented: $showWords) { WordsSheet() }
        .alert("تحذف الكتاب؟", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { b in
            Button("احذف", role: .destructive) { library.delete(b.id) }
            Button("إلغاء", role: .cancel) {}
        } message: { b in Text("«\(b.title)» ينحذف من التطبيق مع إشاراته وتظليله.") }
        .alert("تنبيه", isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button("تمام") {}
        } message: { Text(library.message ?? "") }
        .onOpenURL { url in
            let shelf: Shelf = url.pathExtension.lowercased() == "pdf" ? .religious : .novel
            Task { await library.add([url], to: shelf) }
        }
        .onChange(of: phase) { _, now in if now == .active, library.busy == nil { library.findWaiting() } }
        #if DEBUG
        .task { await pose() }
        #endif
    }

    @ViewBuilder private var addMenu: some View {
        ForEach(Shelf.allCases) { s in
            Button("ضيف إلى \(s.name)") { pick = .books(s) }
        }
    }

    private var arrivals: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("وصلت ملفات جديدة: \(library.waiting.count)").font(.headline)
            HStack {
                ForEach(Shelf.allCases) { s in
                    Button("ضيفها إلى \(s.name)") { let w = library.waiting; Task { await library.add(w, to: s) } }
                        .buttonStyle(.bordered)
                }
            }
            .font(.subheadline)
            .disabled(library.busy != nil)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    Button(f.rawValue) { filter = f }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .foregroundStyle(filter == f ? Color(.systemBackground) : .primary)
                        .background(filter == f ? Color.primary : Color(.secondarySystemBackground), in: Capsule())
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == f ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }

    private func resume(_ b: Book) -> some View {
        Button { opened = Opened(id: b.id) } label: {
            HStack(spacing: 14) {
                Cover(book: b).frame(width: 62)
                VStack(alignment: .leading, spacing: 6) {
                    Text("كمّل قراءة").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                    Text(b.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    ProgressView(value: min(max(b.progress, 0), 1))
                    Text(spot(b)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var habit: some View {
        HStack(spacing: 18) {
            Label("اليوم \(library.minutesToday) دقيقة", systemImage: "clock")
            if library.streak > 0 { Label("أيام ورا بعض: \(library.streak)", systemImage: "flame") }
        }
        .font(.subheadline).foregroundStyle(.secondary)
    }

    private func spot(_ b: Book) -> String {
        let percent = "\(Int((b.progress * 100).rounded()))٪"
        return b.pages > 0 ? "صفحة \(max(b.place.page, 1)) من \(b.pages) · \(percent)" : percent
    }

    private func cell(_ b: Book) -> some View {
        Button { opened = Opened(id: b.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Cover(book: b)
                Text(b.title).font(.footnote.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(b.finished ? "خلصته" : b.opened == nil ? "جديد" : "\(Int((b.progress * 100).rounded()))٪")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("تعديل", systemImage: "pencil") { editing = b }
            Button(b.finished ? "رجعه لـ أقرأه الحين" : "خلصته", systemImage: b.finished ? "arrow.uturn.backward" : "checkmark") {
                library.update(b.id) { $0.finished.toggle() }
            }
            if b.kind == .pdf, !b.hasText {
                Button("ضيف ملف النص", systemImage: "text.badge.plus") { pick = .text(b.id) }
            }
            Button("حذف", systemImage: "trash", role: .destructive) { deleting = b }
        }
    }

    #if DEBUG
    /// Used only by the "Check in simulator" workflow: adds the sample books and opens the view to photograph.
    private func pose() async {
        guard let name = UserDefaults.standard.string(forKey: "shot") else { return }
        if !library.waiting.isEmpty { await library.add(library.waiting, to: .religious) }
        print("BOOKS", library.books.map { "\($0.title)|\($0.author)|\($0.kind)|text=\($0.hasText)|pages=\($0.pages)|\($0.place)|marks=\($0.marks.count)" }, library.message ?? "")
        fflush(stdout)
        shot = name
        if name.hasPrefix("library") { return }
        if name == "picker" { pick = .books(.novel); print("SHOT picker"); fflush(stdout); return }
        if name == "words" { showWords = true; print("SHOT words"); fflush(stdout); return }
        let dark = name == "dark" || name == "pagedark"
        styles.style.back = dark ? "000000" : "F6ECD7"
        styles.style.ink = dark ? "BDBDBF" : "3B2F20"
        try? await Task.sleep(for: .milliseconds(600))
        let kind: BookKind = ["dark", "search", "meaning"].contains(name) ? .epub : .pdf
        if let b = library.books.first(where: { $0.kind == kind }) { opened = Opened(id: b.id) }
    }
    #endif
}

struct Cover: View {
    let book: Book
    @State private var image: UIImage?

    private var tint: Color {
        let hues = [0.58, 0.07, 0.38, 0.93, 0.72, 0.13]
        return Color(hue: hues[book.title.unicodeScalars.reduce(0) { ($0 &+ Int($1.value)) % 997 } % hues.count], saturation: 0.42, brightness: 0.45)
    }

    var body: some View {
        Color.clear
            .aspectRatio(0.7, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    tint.overlay(Text(book.title).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).lineLimit(5).minimumScaleFactor(0.6).padding(8))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.primary.opacity(0.12)))
            .accessibilityHidden(true)
            .task(id: book.id) {
                let path = Library.cover(book.id).path
                image = await Task.detached { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
            }
    }
}
