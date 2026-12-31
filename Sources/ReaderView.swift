import SwiftUI
import Translation

struct ReaderView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var styles: StyleStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    let id: UUID
    /// Where to open the book, when it isn't where the reader left off.
    var start: Place?
    #if DEBUG
    private var shot: String { UserDefaults.standard.string(forKey: "shot") == nil ? "" : UserDefaults.standard.string(forKey: "pose") ?? "" }
    #else
    private let shot = ""
    #endif

    enum Panel: String, Identifiable { case style, marks, search; var id: String { rawValue } }

    @State private var blocks: [Block] = []
    @State private var loaded = false
    @State private var mode = ReadMode.text
    @State private var place = Place()
    @State private var jump = Jump(place: Place())
    @State private var back: Place?
    /// Where the last jump ended up.
    @State private var landed = Place()
    @State private var bars = true
    @State private var panel: Panel?
    @State private var toast: String?
    @State private var askPage = false
    @State private var typedPage = ""
    @State private var slider = 0.0
    @State private var sliding = false
    @State private var screen: CGFloat?
    @State private var lookup: Lookup?
    @State private var tick = Date()
    @State private var offerScan = false
    @State private var noting: UUID?
    @State private var noteText = ""
    @State private var translating = false
    @State private var toTranslate = ""
    /// Words before each paragraph, for the time left.
    @State private var counts: [Int] = []
    @State private var headings: [Int] = []

    private var book: Book? { library.book(id) }
    private var style: ReaderStyle {
        var s = styles.style
        if settings.darkPages, scheme == .dark, !s.isDark { s.back = "000000"; s.ink = "BDBDBF" }
        return s
    }
    private var pages: Int { max(book?.pages ?? 0, 1) }

    var body: some View {
        ZStack {
            Color(style.backColor).ignoresSafeArea()
            if let book, loaded {
                if mode == .text {
                    TextReader(blocks: blocks, style: style, highlights: book.highlights, jump: jump,
                               onPlace: moved,
                               onTap: toggleBars,
                               onHighlight: { h in library.update(id) { $0.highlights.append(h) } },
                               onUnhighlight: { ids in library.update(id) { $0.highlights.removeAll { ids.contains($0.id) } } },
                               onMark: addMark,
                               onMeaning: showMeaning, onTranslate: showTranslation, onAsk: { showQuestion($0, book) },
                               onNote: startNote, onTurn: hideBars)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    PageReader(id: id, url: Library.file(book), style: style, highlights: book.highlights, jump: jump,
                               arabic: book.title.isArabic || blocks.prefix(20).contains { $0.t.isArabic },
                               onPage: { moved(Place(block: -1, frac: 0, page: $0)) }, onTap: toggleBars,
                               actions: PageActions(
                                highlight: { h in library.update(id) { $0.highlights.append(h) } },
                                unhighlight: { ids in library.update(id) { $0.highlights.removeAll { ids.contains($0.id) } } },
                                meaning: showMeaning, translate: showTranslation, ask: { showQuestion($0, book) }, mark: addMark, say: say, note: startNote, turned: hideBars))
                        .ignoresSafeArea(edges: .bottom)
                }
            } else {
                ProgressView().tint(Color(style.inkColor))
            }
        }
        .overlay(alignment: .top) { if bars { top } }
        .overlay(alignment: .topLeading) { if !bars { wayOut } }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let toast {
                    Text(toast).font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                }
                if let back {
                    HStack(spacing: 14) {
                        Button { self.back = nil; go(back, keep: false) } label: { Label(L("Back to my place", "ارجع مكاني"), systemImage: "arrow.uturn.backward") }
                        Button { self.back = nil } label: { Image(systemName: "xmark") }.accessibilityLabel(L("Hide", "إخفاء"))
                    }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                }
                if bars { bottom }
            }
        }
        .environment(\.colorScheme, style.isDark ? .dark : .light)
        .animation(.easeOut(duration: 0.18), value: bars)
        .animation(.easeOut(duration: 0.18), value: toast)
        .statusBarHidden(!bars)
        .persistentSystemOverlays(bars ? .automatic : .hidden)
        .sheet(item: $lookup) { DictionarySheet(text: $0.text).ignoresSafeArea().presentationDetents([.medium, .large]) }
        .translationPresentation(isPresented: $translating, text: toTranslate)
        .alert(L("Note", "ملاحظة"), isPresented: Binding(get: { noting != nil }, set: { if !$0 { noting = nil } }), presenting: noting) { target in
            TextField(L("Write a note", "اكتب ملاحظة"), text: $noteText, axis: .vertical)
            Button(L("Save", "حفظ")) {
                let note = noteText
                library.update(id) { b in if let i = b.highlights.firstIndex(where: { $0.id == target }) { b.highlights[i].note = note } }
            }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        } message: { target in Text(String((book?.highlights.first { $0.id == target }?.text ?? "").prefix(120))) }
        .task { await open() }
        .onChange(of: book?.hasText) { _, now in
            guard now == true, loaded, blocks.isEmpty else { return }
            Task {
                await loadText()
                say(L("Text is ready: you can search and change the font", "النص جاهز، تقدر تبحث وتغير الخط"))
            }
        }
        .confirmationDialog(L("These pages are pictures", "هالصفحات صور"), isPresented: $offerScan, titleVisibility: .visible) {
            Button(L("Read the text", "اقرأ النص")) { Task { await library.scanText(id) } }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        } message: {
            Text(L("You can already select and highlight on the page. Reading the whole book adds search, and a text view with your own font. It works offline. Keep the app open; you can go on reading.",
                   "تقدر تحدد وتظلل على الصفحة من الحين. قراءة الكتاب كامل تضيف البحث، وعرض النص بالخط اللي تبيه. يشتغل بدون نت. خل التطبيق مفتوح، وتقدر تكمل قراءة."))
        }
        .onAppear { screen = UIScreen.main.brightness; light(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { unlight(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: style.brightness) { light() }
        .onChange(of: phase) { _, now in if now == .active { light(); tick = Date() } else if now == .background { unlight() } }
        .sheet(item: $panel) { p in
            Group {
                switch p {
                case .style:
                    NavigationStack { StyleSheet(textMode: mode == .text).navigationTitle(L("Reading page", "شكل القراءة")).navigationBarTitleDisplayMode(.inline) }
                        .presentationDetents([.medium, .large])
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                case .marks:
                    MarksSheet(id: id, headings: chapters, file: book?.kind == .pdf ? book.map(Library.file) : nil, place: place, tab: shot == "contents" ? 2 : 0) { go($0, flash: true) }
                case .search:
                    SearchSheet(blocks: blocks, start: shot == "search" ? "القراءة" : "") { go($0, flash: true) }
                }
            }
            .inAppLanguage()
        }
        .alert(L("Go to page", "روح لصفحة"), isPresented: $askPage) {
            TextField(L("Page number", "رقم الصفحة"), text: $typedPage).keyboardType(.numberPad)
            Button(L("Go", "روح")) {
                if let n = Int(TextParser.folded(typedPage)) { go(Place(block: -1, frac: 0, page: min(max(n, 1), pages))) }
            }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        } message: { Text(L("1 to \(pages)", "من 1 إلى \(pages)")) }
    }

    // MARK: Bars

    private var top: some View {
        HStack(spacing: 4) {
            icon("chevron.backward", L("Back to library", "رجوع للمكتبة")) { dismiss() }
            Text(book?.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1).frame(maxWidth: .infinity)
            if book?.hasText == true { icon("magnifyingglass", L("Search this book", "بحث في الكتاب")) { panel = .search } }
            icon("list.bullet", L("Contents, bookmarks and highlights", "الفهرس والإشارات والتظليل")) { panel = .marks }
        }
        .padding(.horizontal, 8)
        .background(.bar)
    }

    /// Always there while the bars are hidden, in the empty strip above the page.
    private var wayOut: some View {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        return Button { dismiss() } label: {
            Image(systemName: "chevron.backward").font(.subheadline.weight(.semibold)).foregroundStyle(Color(style.inkColor))
                .frame(width: 32, height: 32).background(Color(style.inkColor).opacity(0.12), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(0.75)
        .accessibilityLabel(L("Back to library", "رجوع للمكتبة"))
        .padding(.leading, pad ? 8 : 20)
        .padding(.top, pad ? 0 : 10)
        .ignoresSafeArea(edges: .top)
    }

    private var bottom: some View {
        VStack(spacing: 4) {
            Slider(value: $slider, in: 0...1) { active in
                sliding = active
                if !active { seek(slider) }
            }
            .accessibilityLabel(L("Your place in the book", "مكانك في الكتاب"))
            HStack(spacing: 4) {
                icon("textformat.size", L("Reading page", "شكل القراءة")) { panel = .style }
                if book?.kind == .pdf, book?.hasText == false {
                    icon("text.viewfinder", L("Read the text", "اقرأ النص")) { if library.scan == nil { offerScan = true } }
                }
                if book?.kind == .pdf, book?.hasText == true, !blocks.isEmpty {
                    icon(mode == .text ? "doc.richtext" : "text.alignright", mode == .text ? L("Original page", "الصفحة الأصلية") : L("Text", "النص")) { swap() }
                }
                Spacer()
                Button {
                    typedPage = ""
                    askPage = (book?.pages ?? 0) > 0
                } label: {
                    VStack(spacing: 2) {
                        Text(whereAmI).font(.footnote).monospacedDigit()
                        if let scan = library.scan, scan.id == id {
                            Text(L("Reading text: \(scan.done) of \(scan.total)", "أقرأ النص: \(scan.done) من \(scan.total)")).font(.caption2).foregroundStyle(.tint)
                        } else if let timeLeft, !sliding { Text(timeLeft).font(.caption2).foregroundStyle(.secondary) }
                    }
                    .frame(minHeight: 44)
                }
                    .buttonStyle(.plain)
                Spacer()
                Button { addMark(place) } label: { Label(L("Bookmark", "وقفت هنا"), systemImage: "bookmark.fill").font(.subheadline.weight(.semibold)) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .background(alignment: .top) { Rectangle().fill(.bar).ignoresSafeArea() }
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.title3).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .accessibilityLabel(label)
    }

    private var whereAmI: String {
        let at = sliding ? slider : fraction(place)
        let share = percent(at)
        guard let n = book?.pages, n > 0 else { return share }
        let page = sliding ? target(slider).page : place.page
        return L("Page \(max(page, 1)) of \(n)", "صفحة \(max(page, 1)) من \(n)") + " · " + share
    }

    private func ask(_ p: Picked, _ book: Book) -> String {
        let from = "أقرأ كتاب «\(book.title)»" + (book.author.isEmpty ? "" : " (\(book.author))") + "."
        if p.isWord { return "\(from)\nاشرح لي بالعربي معنى «\(p.text)» في هذه الجملة:\n«\(p.sentence)»" }
        return "\(from)\nاشرح لي هذا المقطع بالعربي وبشكل مبسط:\n«\(p.text)»"
    }

    /// At an ordinary 180 words a minute, to the end of the chapter, or of the book when it has none.
    private var timeLeft: String? {
        guard mode == .text, counts.count == blocks.count + 1, place.block >= 0, place.block < blocks.count else { return nil }
        let next = headings.first { $0 > place.block }
        let inPlace = Double(counts[place.block + 1] - counts[place.block]) * place.frac
        let minutes = Int(((Double(counts[next ?? blocks.count] - counts[place.block]) - inPlace) / 180).rounded(.up))
        let what = headings.isEmpty ? L("in book", "للكتاب") : L("in chapter", "للفصل")
        let long = minutes >= 60
        let time = long ? L("\(minutes / 60) h \(minutes % 60) min", "\(minutes / 60) س و\(minutes % 60) د") : L("\(max(minutes, 1)) min", "\(max(minutes, 1)) د")
        return L("About \(time) left \(what)", "باقي \(what) \(time) تقريباً")
    }

    // MARK: Moving

    private var chapters: [Chapter] {
        headings.map { Chapter(id: $0, title: blocks[$0].t, place: Place(block: $0, frac: 0, page: blocks[$0].p)) }
    }

    private func loadText() async {
        let id = self.id
        blocks = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: Library.textFile(id))).flatMap { try? JSONDecoder().decode([Block].self, from: $0) } ?? []
        }.value
        let all = blocks
        counts = await Task.detached(priority: .userInitiated) {
            var sum = 0
            return [0] + all.map { sum += $0.t.split(whereSeparator: \.isWhitespace).count; return sum }
        }.value
        headings = all.indices.filter { all[$0].h }
    }

    private func showMeaning(_ p: Picked) {
        library.keep(p, from: book?.title ?? "")
        lookup = Lookup(text: p.text)
    }
    private func showTranslation(_ p: Picked) {
        if p.isWord { library.keep(p, from: book?.title ?? "") }
        toTranslate = p.text
        translating = true
    }
    private func startNote(_ h: Highlight) { noteText = h.note ?? ""; noting = h.id }
    private func hideBars() { if bars, shot.isEmpty { bars = false } }
    private func showQuestion(_ p: Picked, _ book: Book) { ShareMenu.show(ask(p, book)) }

    private func open() async {
        guard !loaded, let book else { return }
        if book.hasText { await loadText() }
        mode = blocks.isEmpty ? .page : book.mode
        if mode == .page, book.kind != .pdf { dismiss(); library.message = L("This book's file is missing. Delete it and add it again.", "ملف هالكتاب ناقص. احذفه وضيفه مرة ثانية."); return }
        place = resolved(start ?? book.place)
        if start != nil, book.opened != nil { back = book.place }
        slider = fraction(place)
        jump = Jump(place: place, flash: start != nil)
        landed = place
        loaded = true
        tick = Date()
        library.update(id) { $0.opened = Date() }
        // A turned page fills the screen, so the bars would sit on its first and last lines.
        if style.flips { Task { try? await Task.sleep(for: .seconds(3)); if panel == nil, !askPage, !sliding { hideBars() } } }
        #if DEBUG
        await pose()
        #endif
    }

    /// Fills in whichever half of a place the current mode needs.
    private func resolved(_ p: Place) -> Place {
        var p = p
        if mode == .text, !blocks.isEmpty {
            if p.block < 0 {
                p.block = p.page > 1 ? (blocks.firstIndex { $0.p >= p.page } ?? blocks.count - 1) : 0
                p.frac = 0
            }
            p.block = min(p.block, blocks.count - 1)
            p.page = blocks[p.block].p
        } else {
            p.page = max(p.page, 1)
        }
        return p
    }

    private func fraction(_ p: Place) -> Double {
        if mode == .text { return blocks.isEmpty ? 0 : min(1, (Double(max(p.block, 0)) + p.frac) / Double(max(blocks.count - 1, 1))) }
        return pages > 1 ? Double(max(p.page, 1) - 1) / Double(pages - 1) : 0
    }

    private func target(_ f: Double) -> Place {
        if mode == .text {
            let n = Int(f * Double(max(blocks.count - 1, 0)))
            return Place(block: n, frac: 0, page: blocks.isEmpty ? 0 : blocks[n].p)
        }
        return Place(block: -1, frac: 0, page: Int((f * Double(pages - 1)).rounded()) + 1)
    }

    private func moved(_ p: Place) {
        // The text position is worth keeping while its page is still the one on screen.
        if p.block < 0, place.block >= 0, place.page == p.page { return }
        // A page left open longer than five minutes is somebody who walked away.
        library.read(seconds: Int(min(Date().timeIntervalSince(tick), 300)))
        tick = Date()
        place = p
        // Somebody who reads on from there has a new place: the way back is no longer needed.
        if back != nil, p.page > 0 ? abs(p.page - landed.page) > 10 : abs(p.block - landed.block) > 60 { back = nil }
        if !sliding { slider = fraction(p) }
        let f = fraction(p), m = mode
        library.update(id) { $0.place = p; $0.progress = f; $0.mode = m }
    }

    private func go(_ p: Place, flash: Bool = false, keep: Bool = true) {
        // Several jumps in a row all lead back to where the reading was.
        if keep, back == nil { back = place }
        let p = resolved(p)
        landed = p
        moved(p)
        jump = Jump(place: p, flash: flash)
        if flash { bars = false }
    }

    private func seek(_ f: Double) { go(target(f)) }

    private func swap() {
        mode = mode == .text ? .page : .text
        let p = resolved(place)
        place = p
        jump = Jump(place: p)
        slider = fraction(p)
        let f = slider, m = mode
        library.update(id) { $0.place = p; $0.progress = f; $0.mode = m }
    }

    private func toggleBars() { bars.toggle() }

    private func addMark(_ p: Place) {
        let text = p.block >= 0 && p.block < blocks.count ? String(blocks[p.block].t.prefix(140)) : ""
        library.update(id) { $0.marks.insert(Mark(place: p, snippet: text), at: 0) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        say(L("Bookmarked", "حطيت إشارة هنا"))
    }

    private func say(_ s: String) {
        toast = s
        Task { try? await Task.sleep(for: .seconds(1.8)); if toast == s { toast = nil } }
    }

    // MARK: Screen

    private func light() {
        if let b = style.brightness { UIScreen.main.brightness = b } else { unlight() }
    }
    private func unlight() { if let screen { UIScreen.main.brightness = screen } }

    #if DEBUG
    /// Poses for the pictures the "Check in simulator" workflow takes.
    private func pose() async {
        guard !shot.isEmpty else { return }
        try? await Task.sleep(for: .seconds(1))
        switch shot {
        case "text":
            go(Place(block: -1, frac: 0, page: 3), keep: false)
            let n = place.block + 1
            library.update(id) { $0.highlights = [Highlight(block: n, start: 0, length: 30, text: String(blocks[n].t.prefix(30)), color: 0, page: 3)] }
            addMark(place)
        case "resume": bars = false
        case "scan":
            print("LANGUAGES", PageScanner.languages())
            let began = Date()
            await library.scanText(id)
            for _ in 0..<170 where blocks.isEmpty { try? await Task.sleep(for: .seconds(0.5)) }
            print("SECONDS", Int(Date().timeIntervalSince(began)))
            if !blocks.isEmpty { swap() }
            print("SCANNED", blocks.prefix(3).map(\.t), library.message ?? "")
        case "page", "touchpage", "flippage", "flipfreeze", "trimpage", "fliptrim": if mode == .text { swap() }
        case "fliptext", "fliptextfreeze": if mode == .page { swap() }
        case "fliptextback":
            if mode == .page { swap() }
            go(Place(block: -1, frac: 0, page: 4), keep: false)
            bars = true
        case "style": panel = .style
        case "search": panel = .search
        case "marks": panel = .marks
        case "contents":
            panel = .marks
            try? await Task.sleep(for: .seconds(4))
        case "meaning":
            if let i = blocks.firstIndex(where: { !$0.h }), let p = Picked(NSRange(location: 0, length: 7), in: blocks[i].t) {
                library.keep(p, from: book?.title ?? "")
                lookup = Lookup(text: p.text)
                print("PICKED [\(p.text)] [\(p.sentence)]")
            }
        default: break
        }
        print("SHOT \(shot) blocks=\(blocks.count) place=\(place) mode=\(mode) first=\(blocks.prefix(4).map { "\($0.p):\($0.t.count)" })")
        fflush(stdout)
    }
    #endif
}
