import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var styles: StyleStore
    @EnvironmentObject var library: Library
    @Environment(\.openURL) private var openURL
    @State private var size: String?

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    private var custom: Binding<Color> {
        Binding(get: { Color(UIColor(hex: settings.accent)) }, set: { settings.accent = UIColor($0).hex })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("Appearance", "المظهر")) {
                    Picker(L("Mode", "الوضع"), selection: $settings.look) {
                        ForEach(AppSettings.Look.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle(L("Black pages in dark mode", "صفحة سوداء مع الوضع الداكن"), isOn: $settings.darkPages)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L("App colour", "لون التطبيق"))
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8)) {
                            ForEach(AppSettings.accents) { a in
                                Button { settings.accent = a.hex } label: {
                                    Circle().fill(Color(UIColor(hex: a.hex))).frame(width: 30, height: 30)
                                        .overlay { if settings.accent == a.hex { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                                        .frame(minHeight: 40)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L(a.en, a.ar))
                            }
                        }
                    }
                    ColorPicker(L("Your own colour", "لون من عندك"), selection: custom, supportsOpacity: false)
                }
                Section(L("Language", "اللغة")) {
                    Picker(L("App language", "لغة التطبيق"), selection: $settings.arabic) {
                        Text(verbatim: "English").tag(false)
                        Text(verbatim: "العربية").tag(true)
                    }
                }
                Section(L("Reading", "القراءة")) {
                    NavigationLink(L("Categories", "التصنيفات")) { ShelvesView() }
                    NavigationLink(L("Font, colours and page", "الخط والألوان والصفحة")) {
                        StyleSheet(textMode: true, preview: true)
                            .navigationTitle(L("Reading page", "شكل القراءة")).navigationBarTitleDisplayMode(.inline)
                    }
                    Stepper(L("Daily goal: \(settings.goal) min", "هدف اليوم: \(settings.goal) دقيقة"), value: $settings.goal, in: 5...240, step: 5)
                }
                Section {
                    LabeledContent(L("Version", "النسخة"), value: version)
                    Button(L("Check for updates", "شوف التحديثات"), systemImage: "arrow.down.circle") {
                        openURL(URL(string: "https://github.com/husain-313/Maktabati/releases/latest")!)
                    }
                    NavigationLink(L("What's new", "شنو الجديد")) { NewsView() }
                } header: {
                    Text(L("Updates", "التحديثات"))
                } footer: {
                    Text(L("Opens the download page on GitHub, where you need to be signed in. Install a newer version over this one to keep your books.",
                           "يفتح صفحة التحميل في جيت هب، ولازم تكون مسجل دخولك فيها. ركب النسخة الجديدة فوق هذي عشان تبقى كتبك."))
                }
                Section(L("Storage", "التخزين")) {
                    LabeledContent(L("Books", "الكتب"), value: "\(library.books.count)")
                    LabeledContent(L("Space used", "المساحة"), value: size ?? "…")
                }
            }
            .navigationTitle(L("Settings", "الإعدادات"))
        }
        .task(id: library.books.count) {
            let bytes = await Task.detached { () -> Int64 in
                let all = FileManager.default.enumerator(at: Library.root, includingPropertiesForKeys: [.fileSizeKey])
                var sum: Int64 = 0
                while let u = all?.nextObject() as? URL { sum += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
                return sum
            }.value
            size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }
}

struct NewsView: View {
    private var news: [(String, [String])] {
        [("2.2", [L("Your own categories, and one tap to add books", "تصنيفات من عندك، وإضافة الكتب بضغطة وحدة")]),
         ("2.1", [L("Read the text off scanned pages, to select and highlight it", "قراءة النص من الصفحات المصورة، عشان تحدد وتظلل")]),
         ("2.0", [L("New look, with tabs and a settings screen", "شكل جديد بتبويبات وشاشة إعدادات"),
                  L("English and Arabic", "إنجليزي وعربي"),
                  L("Dark mode and app colours", "الوضع الداكن وألوان التطبيق"),
                  L("Notebook: highlights from every book", "دفتري: تظليلك من كل الكتب"),
                  L("Daily goal, sorting and list view", "هدف يومي وترتيب وعرض كقائمة")]),
         ("1.4", [L("Fixed the Open button when adding books", "تصليح زر فتح الملف عند إضافة كتاب")]),
         ("1.3", [L("Ask Claude about a word or passage", "اسأل كلود عن كلمة أو مقطع")]),
         ("1.2", [L("Word meanings, translation and review cards", "معاني الكلمات والترجمة وبطاقات المراجعة")])]
    }
    var body: some View {
        List { ForEach(news, id: \.0) { v, lines in Section(v) { ForEach(lines, id: \.self) { Text($0) } } } }
            .navigationTitle(L("What's new", "شنو الجديد")).navigationBarTitleDisplayMode(.inline)
    }
}
