import SwiftUI

/// The interface language. English unless the reader picks Arabic in Settings.
enum Lang {
    static var arabic = UserDefaults.standard.string(forKey: "language") == "ar"
}
func L(_ english: String, _ arabic: String) -> String { Lang.arabic ? arabic : english }
func percent(_ f: Double) -> String { let n = Int((f * 100).rounded()); return L("\(n)%", "\(n)٪") }

@MainActor
final class AppSettings: ObservableObject {
    enum Look: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var name: String {
            switch self {
            case .system: L("Automatic", "تلقائي")
            case .light: L("Light", "فاتح")
            case .dark: L("Dark", "داكن")
            }
        }
    }
    enum Sort: String, CaseIterable, Identifiable {
        case recent, title, author, added
        var id: String { rawValue }
        var name: String {
            switch self {
            case .recent: L("Recently read", "آخر قراءة")
            case .title: L("Title", "اسم الكتاب")
            case .author: L("Author", "المؤلف")
            case .added: L("Date added", "تاريخ الإضافة")
            }
        }
    }
    struct Accent: Identifiable { let hex, en, ar: String; var id: String { hex } }
    static let accents = [
        Accent(hex: "B86B29", en: "Amber", ar: "عنبري"), Accent(hex: "2F6FDE", en: "Blue", ar: "أزرق"),
        Accent(hex: "1B8585", en: "Teal", ar: "فيروزي"), Accent(hex: "37854A", en: "Green", ar: "أخضر"),
        Accent(hex: "C03F39", en: "Red", ar: "أحمر"), Accent(hex: "BF4680", en: "Pink", ar: "وردي"),
        Accent(hex: "7A4FC2", en: "Purple", ar: "بنفسجي"), Accent(hex: "5B6470", en: "Graphite", ar: "رصاصي")]

    private static let store = UserDefaults.standard

    @Published var arabic: Bool {
        didSet { Self.store.set(arabic ? "ar" : "en", forKey: "language"); applyLanguage() }
    }
    @Published var look: Look { didSet { Self.store.set(look.rawValue, forKey: "look"); applyLook() } }
    @Published var accent: String { didSet { Self.store.set(accent, forKey: "accent") } }
    @Published var sort: Sort { didSet { Self.store.set(sort.rawValue, forKey: "sort") } }
    @Published var list: Bool { didSet { Self.store.set(list, forKey: "list") } }
    @Published var goal: Int { didSet { Self.store.set(goal, forKey: "goal") } }
    /// Dark mode turns the reading page black too.
    @Published var darkPages: Bool { didSet { Self.store.set(darkPages, forKey: "darkPages") } }

    init() {
        arabic = Lang.arabic
        look = Self.store.string(forKey: "look").flatMap(Look.init) ?? .system
        accent = Self.store.string(forKey: "accent") ?? "B86B29"
        sort = Self.store.string(forKey: "sort").flatMap(Sort.init) ?? .recent
        list = Self.store.bool(forKey: "list")
        goal = Self.store.object(forKey: "goal") as? Int ?? 20
        darkPages = Self.store.object(forKey: "darkPages") as? Bool ?? true
        applyLanguage()
    }

    /// A little brighter on dark backgrounds, so it stays readable.
    var tint: Color {
        let base = UIColor(hex: accent)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? base.lighter(0.28) : base })
    }

    private func applyLanguage() {
        Lang.arabic = arabic
        // The system's own words (Copy, Cancel) follow at the next launch.
        Self.store.set([arabic ? "ar" : "en"], forKey: "AppleLanguages")
        UIView.appearance().semanticContentAttribute = arabic ? .forceRightToLeft : .forceLeftToRight
    }

    func applyLook() {
        let style: UIUserInterfaceStyle = look == .dark ? .dark : look == .light ? .light : .unspecified
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.overrideUserInterfaceStyle = style }
        }
    }
}

extension UIColor {
    func lighter(_ by: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r + (1 - r) * by, green: g + (1 - g) * by, blue: b + (1 - b) * by, alpha: a)
    }
}

extension View {
    /// Screens shown over others take their direction from the launch language, so each is told the chosen one.
    func inAppLanguage() -> some View {
        environment(\.layoutDirection, Lang.arabic ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: Lang.arabic ? "ar" : "en"))
    }
}

/// Which tab is showing, and which book is open.
@MainActor
final class Router: ObservableObject {
    enum Tab: Hashable { case library, notebook, words, settings }
    struct Opened: Identifiable { let id: UUID; var place: Place? }
    @Published var tab = Tab.library
    @Published var opened: Opened?
    func open(_ id: UUID, at place: Place? = nil) { opened = Opened(id: id, place: place) }
}
