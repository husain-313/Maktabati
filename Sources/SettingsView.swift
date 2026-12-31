import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var styles: StyleStore
    @EnvironmentObject var library: Library
    @EnvironmentObject var updater: Updater
    @State private var size: String?
    @State private var backup: Updater.SharedFile?
    @State private var restoring = false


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
                    LabeledContent(L("Version", "النسخة"), value: Updater.version)
                    Button { Task { await updater.update() } } label: {
                        HStack {
                            Label(L("Update", "تحديث"), systemImage: "arrow.down.circle.fill")
                            Spacer()
                            switch updater.state {
                            case .checking, .downloading: ProgressView()
                            default: EmptyView()
                            }
                        }
                    }
                    if case .failed(let why) = updater.state {
                        Text(why).font(.subheadline).foregroundStyle(.red)
                    } else if let v = updater.saved {
                        Text(L("Version \(v) is saved in Files, On My iPhone, Maktabati", "نسخة \(v) محفوظة في الملفات، على الـiPhone، مجلد Maktabati")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    NavigationLink(L("What's new", "شنو الجديد")) { NewsView() }
                } header: {
                    Text(L("Updates", "التحديثات"))
                } footer: {
                    Text(L("Downloads the new version, then hands it to your signing app. Install it over this one to keep your books.",
                           "يحمل النسخة الجديدة ويعطيها لتطبيق التوقيع. ركبها فوق هذي عشان تبقى كتبك."))
                }
                Section {
                    Button(L("Save a backup", "احفظ نسخة احتياطية"), systemImage: "square.and.arrow.up") {
                        Task { if let file = await library.makeBackup() { backup = Updater.SharedFile(url: file) } }
                    }
                    Button(L("Restore a backup", "رجّع نسخة احتياطية"), systemImage: "arrow.counterclockwise") { restoring = true }
                    if let busy = library.busy { HStack(spacing: 10) { ProgressView(); Text(busy) }.foregroundStyle(.secondary) }
                } header: { Text(L("Backup", "النسخة الاحتياطية")) } footer: {
                    Text(L("One file with your books, highlights, notes, words and categories. Keep it in iCloud Drive or on a computer. Restoring adds to what you have and deletes nothing.",
                           "ملف واحد فيه كتبك وتظليلك وملاحظاتك وكلماتك وتصنيفاتك. احفظه في iCloud Drive أو الكمبيوتر. إرجاعه يضيف على اللي عندك وما يحذف شي."))
                }
                .disabled(library.busy != nil)
                Section(L("Storage", "التخزين")) {
                    LabeledContent(L("Books", "الكتب"), value: "\(library.books.count)")
                    LabeledContent(L("Space used", "المساحة"), value: size ?? "…")
                }
            }
            .navigationTitle(L("Settings", "الإعدادات"))
        }
        .sheet(item: $updater.file) { FileShareSheet(url: $0.url).ignoresSafeArea().presentationDetents([.medium, .large]) }
        .sheet(item: $backup) {
            FileShareSheet(url: $0.url).ignoresSafeArea().presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $restoring) {
            FilePicker(types: [.data], many: false) { urls in
                restoring = false
                if let file = urls.first { Task { await library.restoreBackup(file) } }
            }
            .ignoresSafeArea()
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
        [("3.5", [L("A back button that stays while you read", "زر رجوع يبقى ظاهر وأنت تقرأ"),
                  L("A clear button for adding a book", "زر واضح لإضافة كتاب"),
                  L("A single word can be selected on the page", "تقدر تحدد كلمة وحدة على الصفحة"),
                  L("Coming back from Claude or another app no longer blocks the page", "الرجوع من كلود أو تطبيق ثاني ما عاد يوقف الصفحة")]),
         ("3.4", [L("Pages turn like the pages of a book", "الصفحات تنقلب مثل ورق الكتاب")]),
         ("3.3", [L("Going back shows exactly the page you left", "الرجوع يوديك لنفس الصفحة بالضبط"),
                  L("The first line no longer hides behind the title bar", "أول سطر ما عاد يختفي ورا الشريط")]),
         ("2.9", [L("Update downloads the newest version straight away, with no key", "زر التحديث يحمل آخر نسخة على طول بدون مفتاح")]),
         ("2.8", [L("Contents list for PDFs that have one", "فهرس لكتب الـPDF اللي فيها فهرس"),
                  L("Trim margins, for bigger words on the page", "قص الهوامش عشان يكبر الكلام"),
                  L("Back to my place remembers where you were reading", "«ارجع مكاني» يتذكر وين كنت تقرأ")]),
         ("2.7", [L("Turn pages sideways, or scroll: your choice", "قلب الصفحات يمين ويسار، أو نزول، على راحتك"),
                  L("Backup and restore", "نسخة احتياطية وإرجاعها"),
                  L("Tap a highlight to write a note on it", "المس التظليل واكتب عليه ملاحظة")]),
         ("2.6", [L("Fixed pages jumping back while scrolling", "تصليح رجوع الصفحة لما تنزل")]),
         ("2.5", [L("Select and highlight on the PDF page itself", "تحديد وتظليل على صفحة الـPDF نفسها"),
                  L("One tap to highlight", "التظليل بضغطة وحدة")]),
         ("2.4", [L("Screens keep the right direction after changing the language", "اتجاه الشاشات مضبوط بعد تغيير اللغة")]),
         ("2.3", [L("Update button that downloads the new version by itself", "زر تحديث يحمل النسخة الجديدة بروحه")]),
         ("2.2", [L("Your own categories, and one tap to add books", "تصنيفات من عندك، وإضافة الكتب بضغطة وحدة")]),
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
