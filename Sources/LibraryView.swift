import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var router: Router

    enum Filter: Hashable {
        case all, reading, shelf(String), done
        var name: String {
            switch self {
            case .all: L("All", "الكل")
            case .reading: L("Reading", "أقرأه الحين")
            case .shelf(let s): s
            case .done: L("Finished", "خلصته")
            }
        }
        func has(_ b: Book) -> Bool {
            switch self {
            case .all: true
            case .reading: b.reading
            case .shelf(let s): b.shelf == s
            case .done: b.finished
            }
        }
    }
    private var filters: [Filter] { [.all, .reading] + library.shelves.map(Filter.shelf) + [.done] }
    enum Pick: Identifiable {
        case books, text(UUID)
        var id: String {
            switch self { case .books: "books"; case .text(let id): id.uuidString }
        }
        var types: [UTType] { if case .text = self { [.plainText] } else { [.pdf, .epub, .plainText] } }
        var many: Bool { if case .text = self { false } else { true } }
    }

    @State private var filter = Filter.all
    @State private var query = ""
    @State private var pick: Pick?
    @State private var managing = false
    /// The book waiting for the name of a new category.
    @State private var naming: UUID?
    @State private var newShelf = ""
    @State private var editing: Book?
    @State private var deleting: Book?

    private var shown: [Book] {
        let q = TextParser.folded(query).trimmingCharacters(in: .whitespaces)
        let found = library.books.filter { filter.has($0) && (q.isEmpty || TextParser.folded($0.title + " " + $0.author).contains(q)) }
        switch settings.sort {
        case .recent: return found.sorted { ($0.opened ?? $0.added) > ($1.opened ?? $1.added) }
        case .title: return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author: return found.sorted { ($0.author, $0.title) < ($1.author, $1.title) }
        case .added: return found.sorted { $0.added > $1.added }
        }
    }
    private var current: Book? { library.books.filter(\.reading).max { $0.opened! < $1.opened! } }
    private var home: Bool { query.isEmpty && filter == .all }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !library.waiting.isEmpty { arrivals }
                    if home, let current { hero(current) }
                    if home, !library.books.isEmpty { today }
                    if home, !library.books.isEmpty { adder }
                    if !library.books.isEmpty { chips }
                    if settings.list { rows } else { grid }
                }
                .padding(.horizontal)
                .padding(.bottom, 30)
            }
            .background(Color(.systemGroupedBackground))
            .overlay {
                if library.books.isEmpty, library.waiting.isEmpty {
                    ContentUnavailableView {
                        Label(L("Your library is empty", "مكتبتك فاضية"), systemImage: "books.vertical")
                    } description: {
                        Text(L("Add your first PDF, EPUB or TXT book.", "ضيف أول كتاب، PDF أو EPUB أو TXT."))
                    } actions: { Button(L("Add a book", "ضيف كتاب")) { pick = .books }.buttonStyle(.borderedProminent) }
                }
            }
            .navigationTitle(L("Library", "مكتبتي"))
            // Under the bar: beside the buttons, an upright iPad has no room left for them.
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Title or author", "اسم الكتاب أو المؤلف"))
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Picker(L("Sort by", "الترتيب"), selection: $settings.sort) {
                            ForEach(AppSettings.Sort.allCases) { Text($0.name).tag($0) }
                        }
                        Picker(L("View as", "طريقة العرض"), selection: $settings.list) {
                            Label(L("Covers", "أغلفة"), systemImage: "square.grid.2x2").tag(false)
                            Label(L("List", "قائمة"), systemImage: "list.bullet").tag(true)
                        }
                    } label: { Image(systemName: "line.3.horizontal.decrease") }
                        .accessibilityLabel(L("Sort and view", "الترتيب والعرض"))
                    Button { pick = .books } label: { Image(systemName: "plus") }.accessibilityLabel(L("Add a book", "ضيف كتاب"))
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let scan = library.scan, library.busy == nil {
                HStack(spacing: 10) {
                    ProgressView(value: Double(scan.done), total: Double(max(scan.total, 1))).frame(width: 90)
                    Text(L("Reading text: \(scan.done) of \(scan.total)", "أقرأ النص: \(scan.done) من \(scan.total)")).font(.subheadline).monospacedDigit()
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule()).padding(.bottom, 20)
            }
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
                    case .books: await library.add(urls)
                    case .text(let id):
                        if await !library.attach(urls[0], to: id) {
                            library.message = L("This file has no page numbers, so it can't be matched to the book.", "هالملف ما فيه أرقام صفحات، فما أقدر أربطه بالكتاب.")
                        }
                    }
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $managing) {
            NavigationStack {
                ShelvesView().toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Done", "تم")) { managing = false } } }
            }
            .inAppLanguage()
        }
        .onChange(of: library.shelves) { _, now in if case .shelf(let s) = filter, !now.contains(s) { filter = .all } }
        .alert(L("New category", "تصنيف جديد"), isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { id in
            TextField(L("Name", "الاسم"), text: $newShelf)
            Button(L("Save", "حفظ")) { if let s = library.addShelf(newShelf) { library.update(id) { $0.shelf = s } } }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        }
        .sheet(item: $editing) { EditSheet(book: $0).inAppLanguage() }
        .alert(L("Delete this book?", "تحذف الكتاب؟"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { b in
            Button(L("Delete", "احذف"), role: .destructive) { library.delete(b.id) }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        } message: { b in
            Text(L("“\(b.title)” will be removed with its bookmarks and highlights.", "«\(b.title)» ينحذف من التطبيق مع إشاراته وتظليله."))
        }
        #if DEBUG
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            if UserDefaults.standard.string(forKey: "shot") == "picker" { pick = .books }
            if UserDefaults.standard.string(forKey: "shot") == "shelves" { managing = true }
        }
        #endif
    }

    // MARK: Top of the page

    private var arrivals: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("New files: \(library.waiting.count)", "وصلت ملفات جديدة: \(library.waiting.count)")).font(.headline)
            Button(L("Add to library", "ضيفها للمكتبة")) { let w = library.waiting; Task { await library.add(w) } }
                .buttonStyle(.borderedProminent)
            .font(.subheadline)
            .disabled(library.busy != nil)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func hero(_ b: Book) -> some View {
        Button { router.open(b.id) } label: {
            HStack(spacing: 18) {
                Cover(book: b).frame(width: 96).shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 8) {
                    Text(b.title).font(.title3.bold()).lineLimit(3).multilineTextAlignment(.leading)
                    if !b.author.isEmpty { Text(b.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                    ProgressView(value: min(max(b.progress, 0), 1))
                    Text(spot(b)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Label(L("Continue", "كمّل قراءة"), systemImage: "book.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Color(UIColor(hex: settings.accent)), in: Capsule())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .background {
                RoundedRectangle(cornerRadius: 22).fill(Color(.secondarySystemGroupedBackground))
                    .overlay(RoundedRectangle(cornerRadius: 22).fill(settings.tint.opacity(0.10)))
            }
        }
        .buttonStyle(.plain)
    }

    private var today: some View {
        let done = library.minutesToday, goal = max(settings.goal, 1)
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(settings.tint.opacity(0.18), lineWidth: 6)
                Circle().trim(from: 0, to: min(Double(done) / Double(goal), 1))
                    .stroke(settings.tint, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(systemName: done >= goal ? "checkmark" : "book").font(.subheadline.weight(.semibold)).foregroundStyle(settings.tint)
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("\(done) of \(goal) min today", "اليوم \(done) من \(goal) دقيقة")).font(.headline).monospacedDigit()
                Text(library.streak > 0 ? L("Days in a row: \(library.streak)", "أيام ورا بعض: \(library.streak)")
                                        : L("Read a little to start a streak", "اقرأ شوي وابدأ عداد الأيام"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    /// The plus in the corner is easy to miss.
    private var adder: some View {
        Button { pick = .books } label: {
            Label(L("Add a new book", "ضيف كتاب جديد"), systemImage: "plus.circle.fill")
                .font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .disabled(library.busy != nil)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.self) { f in
                    let on = filter == f
                    Button { filter = f } label: {
                        HStack(spacing: 6) {
                            Text(f.name)
                            Text("\(library.books.filter(f.has).count)").foregroundStyle(on ? .white.opacity(0.75) : .secondary)
                        }
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                        .padding(.horizontal, 14).frame(minHeight: 38)
                        .foregroundStyle(on ? .white : .primary)
                        .background(on ? Color(UIColor(hex: settings.accent)) : Color(.secondarySystemGroupedBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Button { managing = true } label: {
                    Image(systemName: library.shelves.isEmpty ? "folder.badge.plus" : "slider.horizontal.3").font(.subheadline)
                        .frame(width: 44, height: 38).background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }
                .accessibilityLabel(L("Categories", "التصنيفات"))
            }
        }
        .scrollClipDisabled()
    }

    private func spot(_ b: Book) -> String {
        guard b.pages > 0 else { return percent(b.progress) }
        let page = max(b.place.page, 1)
        return L("Page \(page) of \(b.pages)", "صفحة \(page) من \(b.pages)") + " · " + percent(b.progress)
    }

    // MARK: Books

    @ViewBuilder private var nothing: some View {
        if shown.isEmpty, !library.books.isEmpty {
            Text(L("No books here", "ما في كتب هني")).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
        }
    }

    private var grid: some View {
        Group {
            nothing
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 18, alignment: .top)], spacing: 24) {
                ForEach(shown) { b in
                    Button { router.open(b.id) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            Cover(book: b).shadow(color: .black.opacity(0.18), radius: 5, y: 3)
                                .overlay(alignment: .topTrailing) {
                                    if b.finished { Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .green).padding(6) }
                                }
                            Text(b.title).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            state(b)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { menu(b) }
                }
            }
        }
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            nothing
            ForEach(shown) { b in
                Button { router.open(b.id) } label: {
                    HStack(spacing: 14) {
                        Cover(book: b).frame(width: 46)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(b.title).font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                            if !b.author.isEmpty { Text(b.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                            state(b)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { menu(b) }
                Divider()
            }
        }
    }

    @ViewBuilder private func state(_ b: Book) -> some View {
        if b.reading {
            HStack(spacing: 6) {
                ProgressView(value: min(max(b.progress, 0), 1)).frame(maxWidth: 80)
                Text(percent(b.progress)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        } else {
            Text(b.finished ? L("Finished", "خلصته") : L("New", "جديد")).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func menu(_ b: Book) -> some View {
        Menu(L("Category", "التصنيف"), systemImage: "folder") {
            ForEach(library.shelves, id: \.self) { s in
                Button { library.update(b.id) { $0.shelf = b.shelf == s ? nil : s } } label: {
                    if b.shelf == s { Label(s, systemImage: "checkmark") } else { Text(s) }
                }
            }
            Divider()
            Button(L("New category", "تصنيف جديد"), systemImage: "plus") { newShelf = ""; naming = b.id }
        }
        Button(L("Edit", "تعديل"), systemImage: "pencil") { editing = b }
        Button(b.finished ? L("Mark as reading", "رجعه لـ أقرأه الحين") : L("Mark as finished", "خلصته"), systemImage: b.finished ? "arrow.uturn.backward" : "checkmark") {
            library.update(b.id) { $0.finished.toggle() }
        }
        if b.kind == .pdf, !b.hasText {
            Button(L("Read its text", "اقرأ النص من الصور"), systemImage: "text.viewfinder") { Task { await library.scanText(b.id) } }
                .disabled(library.scan != nil)
            Button(L("Add its text file", "ضيف ملف النص"), systemImage: "text.badge.plus") { pick = .text(b.id) }
        }
        Button(L("Delete", "حذف"), systemImage: "trash", role: .destructive) { deleting = b }
    }
}

struct Cover: View {
    let book: Book
    @State private var image: UIImage?

    /// Books with no cover of their own get a cloth-bound one, always the same colour for the same book.
    private var cloth: some View {
        let hues = [0.58, 0.07, 0.38, 0.95, 0.74, 0.50]
        let hue = hues[book.title.unicodeScalars.reduce(0) { ($0 &+ Int($1.value)) % 997 } % hues.count]
        return GeometryReader { g in
            let w = g.size.width
            ZStack {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.50), Color(hue: hue, saturation: 0.58, brightness: 0.28)],
                               startPoint: .top, endPoint: .bottom)
                RoundedRectangle(cornerRadius: w * 0.03).stroke(.white.opacity(0.35), lineWidth: max(w * 0.008, 0.5)).padding(w * 0.07)
                VStack(spacing: w * 0.07) {
                    Text(book.title).font(.custom("Amiri-Bold", size: w * 0.155)).lineLimit(4).minimumScaleFactor(0.5)
                    if !book.author.isEmpty, w > 70 {
                        Rectangle().fill(.white.opacity(0.4)).frame(width: w * 0.2, height: 1)
                        Text(book.author).font(.custom("Amiri-Regular", size: w * 0.1)).lineLimit(2).minimumScaleFactor(0.6).opacity(0.85)
                    }
                }
                .multilineTextAlignment(.center).foregroundStyle(.white).padding(w * 0.12)
            }
        }
    }

    var body: some View {
        Color.clear
            .aspectRatio(0.68, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } else { cloth } }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.primary.opacity(0.10)))
            .accessibilityHidden(true)
            .task(id: book.id) {
                let path = Library.cover(book.id).path
                image = await Task.detached { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
            }
    }
}
