import SwiftUI

struct ReaderStyle: Codable, Equatable {
    var font = "NotoNaskhArabic-Regular"
    var size = 22.0
    var bold = false
    var line = 0.5
    var margin = 22.0
    var justify = true
    var back = "F6ECD7"
    var ink = "3B2F20"
    /// nil = leave the screen as it is.
    var brightness: Double?
    /// Tapping the sides turns the page. Optional, so older saved settings still load.
    var tapTurns: Bool?
    var turns: Bool { tapTurns ?? true }

    struct Theme: Identifiable { let name, back, ink: String; var id: String { back } }
    static let themes = [
        Theme(name: "أبيض", back: "FFFFFF", ink: "1B1B1D"),
        Theme(name: "ورقي", back: "F6ECD7", ink: "3B2F20"),
        Theme(name: "أخضر", back: "DCE8D8", ink: "22301F"),
        Theme(name: "رمادي", back: "38383B", ink: "E2E2E4"),
        Theme(name: "كحلي", back: "14213A", ink: "D5DEEE"),
        Theme(name: "أسود", back: "000000", ink: "BDBDBF"),
    ]

    struct Face: Identifiable { let name, regular, heavy: String; var id: String { regular } }
    static let faces = [
        Face(name: "نسخ", regular: "NotoNaskhArabic-Regular", heavy: "NotoNaskhArabic-Regular"),
        Face(name: "أميري", regular: "Amiri-Regular", heavy: "Amiri-Bold"),
        Face(name: "شهرزاد", regular: "ScheherazadeNew-Regular", heavy: "ScheherazadeNew-Bold"),
        Face(name: "تجوال", regular: "Tajawal-Regular", heavy: "Tajawal-Bold"),
        Face(name: "خط الآيفون", regular: "system", heavy: "system"),
    ]

    func uiFont(heading: Bool = false) -> UIFont {
        let heavy = bold || heading
        let points = heading ? size * 1.2 : size
        guard font != "system", let face = Self.faces.first(where: { $0.regular == font }),
              let f = UIFont(name: heavy ? face.heavy : face.regular, size: points) else {
            return .systemFont(ofSize: points, weight: heavy ? .bold : .regular)
        }
        guard heavy, face.heavy == face.regular else { return f }
        // Noto Naskh is one variable font: 0x77676874 is its 'wght' axis.
        let axis = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        return UIFont(descriptor: f.fontDescriptor.addingAttributes([axis: [NSNumber(value: 0x7767_6874): 700]]), size: points)
    }

    var backColor: UIColor { UIColor(hex: back) }
    var inkColor: UIColor { UIColor(hex: ink) }
    var isDark: Bool { backColor.luminance < 0.4 }
}

@MainActor
final class StyleStore: ObservableObject {
    @Published var style: ReaderStyle {
        didSet { if let d = try? JSONEncoder().encode(style) { UserDefaults.standard.set(d, forKey: "style") } }
    }
    init() {
        style = UserDefaults.standard.data(forKey: "style").flatMap { try? JSONDecoder().decode(ReaderStyle.self, from: $0) } ?? ReaderStyle()
    }
}

extension UIColor {
    convenience init(hex: String) {
        let v = UInt32(hex, radix: 16) ?? 0
        self.init(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    private var parts: (CGFloat, CGFloat, CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1))
    }
    var hex: String {
        let (r, g, b) = parts
        return String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
    var luminance: CGFloat {
        let (r, g, b) = parts
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
    static let highlights: [UIColor] = [.systemYellow, .systemGreen, .systemPink]
}

struct StyleSheet: View {
    @EnvironmentObject var store: StyleStore
    let textMode: Bool

    private func color(_ path: WritableKeyPath<ReaderStyle, String>) -> Binding<Color> {
        Binding(get: { Color(UIColor(hex: store.style[keyPath: path])) },
                set: { store.style[keyPath: path] = UIColor($0).hex })
    }

    var body: some View {
        Form {
            Section("الإضاءة") {
                HStack {
                    Image(systemName: "sun.min").accessibilityHidden(true)
                    Slider(value: Binding(get: { store.style.brightness ?? Double(UIScreen.main.brightness) },
                                          set: { store.style.brightness = $0 }), in: 0.01...1)
                        .accessibilityLabel("الإضاءة")
                    Image(systemName: "sun.max").accessibilityHidden(true)
                }
                if store.style.brightness != nil {
                    Button("خلها على إضاءة الجهاز") { store.style.brightness = nil }
                }
            }
            Section(textMode ? "الخلفية ولون الخط" : "الخلفية") {
                HStack(spacing: 0) {
                    ForEach(ReaderStyle.themes) { t in
                        Button {
                            store.style.back = t.back
                            store.style.ink = t.ink
                        } label: {
                            VStack(spacing: 5) {
                                Circle().fill(Color(UIColor(hex: t.back)))
                                    .overlay(Text("ع").foregroundStyle(Color(UIColor(hex: t.ink))))
                                    .overlay(Circle().stroke(store.style.back == t.back ? Color.accentColor : .secondary.opacity(0.4),
                                                             lineWidth: store.style.back == t.back ? 3 : 1))
                                    .frame(width: 42, height: 42)
                                Text(t.name).font(.caption2)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                if textMode {
                    ColorPicker("لون خلفية من عندك", selection: color(\.back), supportsOpacity: false)
                    ColorPicker("لون خط من عندك", selection: color(\.ink), supportsOpacity: false)
                }
            }
            if textMode {
                Section("الخط") {
                    Picker("نوع الخط", selection: $store.style.font) {
                        ForEach(ReaderStyle.faces) { f in Text(f.name).tag(f.regular) }
                    }
                    row("الحجم", $store.style.size, 14...46, small: "textformat.size.smaller", large: "textformat.size.larger")
                    row("المسافة بين الأسطر", $store.style.line, 0...1.4, small: "text.alignright", large: "line.3.horizontal")
                    row("الهوامش", $store.style.margin, 8...64, small: "rectangle", large: "rectangle.inset.filled")
                    Toggle("خط عريض", isOn: $store.style.bold)
                    Toggle("ضبط أطراف الأسطر", isOn: $store.style.justify)
                }
                Section {
                    Toggle("قلب الصفحة بلمسة", isOn: Binding(get: { store.style.turns }, set: { store.style.tapTurns = $0 }))
                } footer: { Text("المس طرف الشاشة للصفحة الثانية، والوسط يطلع الأزرار.") }
            }
        }
    }

    private func row(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, small: String, large: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.subheadline)
            HStack {
                Image(systemName: small).accessibilityHidden(true)
                Slider(value: value, in: range).accessibilityLabel(name)
                Image(systemName: large).accessibilityHidden(true)
            }
            .foregroundStyle(.secondary)
        }
    }
}
