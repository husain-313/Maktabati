import SwiftUI

@main
struct MaktabatiApp: App {
    @StateObject private var library = Library()
    @StateObject private var styles = StyleStore()
    @StateObject private var settings = AppSettings()
    @StateObject private var router = Router()
    @StateObject private var updater = Updater()

    var body: some Scene {
        WindowGroup {
            ZStack {
                // A new identity redraws every word when the language changes.
                RootView().id(settings.arabic)
            }
            .environment(\.layoutDirection, settings.arabic ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: settings.arabic ? "ar" : "en"))
            .tint(settings.tint)
            .onAppear { settings.applyLook() }
            #if DEBUG
            .task { await pose() }
            #endif
            .environmentObject(library)
            .environmentObject(styles)
            .environmentObject(settings)
            .environmentObject(router)
            .environmentObject(updater)
        }
    }

    #if DEBUG
    /// Used only by the "Check in simulator" workflow: adds the sample books and opens the view to photograph.
    private func pose() async {
        guard var name = UserDefaults.standard.string(forKey: "shot") else { return }
        if !library.waiting.isEmpty { await library.add(library.waiting) }
        print("BOOKS", library.books.map { "\($0.title)|\($0.author)|\($0.kind)|text=\($0.hasText)|pages=\($0.pages)|\($0.place)|marks=\($0.marks.count)" }, library.message ?? "")
        settings.arabic = name.hasPrefix("ar-")
        if settings.arabic { name.removeFirst(3) }
        let dark = name.hasSuffix("-dark")
        if dark { name.removeLast(5) }
        settings.look = dark ? .dark : .light
        UserDefaults.standard.set(name, forKey: "pose")
        styles.style.trim = name.contains("trim")
        styles.style.flip = name.hasPrefix("flip") || name == "touchtext"
        library.read(seconds: 200)
        if let b = library.books.last { let s = library.addShelf("Novels"); library.addShelf("History"); library.update(b.id) { $0.shelf = s } }
        try? await Task.sleep(for: .milliseconds(800))
        switch name {
        case "library": break
        case "list": settings.list = true
        case "settings": router.tab = .settings
        case "notebook": router.tab = .notebook
        case "words": router.tab = .words
        case "picker", "shelves": break
        case "backup":
            // Out to a file, everything deleted, and back again.
            library.update(library.books[0].id) { $0.highlights.append(Highlight(block: 0, start: 0, length: 3, text: "abc", color: 0, page: 1)) }
            func state() -> String { library.books.map { b in "\(b.title):\(b.highlights.count):\((try? Data(contentsOf: Library.file(b)))?.count ?? -1)" }.sorted().joined(separator: "|") }
            let before = state()
            let file = await library.makeBackup()
            print("BACKUP", file?.lastPathComponent ?? "none", library.message ?? "")
            library.books.map(\.id).forEach(library.delete)
            print("EMPTY", library.books.count)
            if let file { await library.restoreBackup(file) }
            print("RESTORED", before == state(), state(), library.message ?? "")
            router.tab = .settings
        default:
            settings.list = false
            let kind: BookKind = ["novel", "search", "meaning", "touchtext"].contains(name) ? .epub : .pdf
            if let b = library.books.first(where: { $0.kind == kind && ($0.source == "Scan") == (name == "scan") }) { router.open(b.id) }
            return
        }
        print("SHOT \(name)")
        fflush(stdout)
    }
    #endif
}

struct RootView: View {
    @EnvironmentObject var updater: Updater
    @EnvironmentObject var library: Library
    @EnvironmentObject var router: Router
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $router.tab) {
            LibraryView().tabItem { Label(L("Library", "المكتبة"), systemImage: "books.vertical") }.tag(Router.Tab.library)
            NotebookView().tabItem { Label(L("Notebook", "دفتري"), systemImage: "highlighter") }.tag(Router.Tab.notebook)
            WordsView().tabItem { Label(L("Words", "كلماتي"), systemImage: "character.book.closed") }.tag(Router.Tab.words)
            SettingsView().tabItem { Label(L("Settings", "الإعدادات"), systemImage: "gearshape") }.badge(updater.newer == nil ? 0 : 1).tag(Router.Tab.settings)
        }
        .fullScreenCover(item: $router.opened) { ReaderView(id: $0.id, start: $0.place).inAppLanguage() }
        .alert(L("Notice", "تنبيه"), isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button(L("OK", "تمام")) {}
        } message: { Text(library.message ?? "") }
        .onOpenURL { url in
            router.tab = .library
            Task { await library.add([url]) }
        }
        .task { await updater.peek() }
        .task { await library.resumeScans() }
        .onChange(of: phase) { _, now in if now == .active, library.busy == nil { library.findWaiting() } }
    }
}
