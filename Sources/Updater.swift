import SwiftUI
import Security

/// Finds and downloads new versions from the app's private repository, with a read-only key the reader
/// pastes in once. The key lives in the Keychain and is never part of the app or its code.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, downloading(String), latest, failed(String)
    }
    @Published var state = State.idle
    @Published var askKey = false
    @Published var file: SharedFile?
    /// A newer version, for the badge on the Settings tab.
    @Published var newer: String?

    struct SharedFile: Identifiable { let url: URL; var id: URL { url } }
    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let url: URL }
        let tag_name: String
        let assets: [Asset]
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    }
    private enum Problem: Error { case key, other }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private static let latest = URL(string: "https://api.github.com/repos/husain-313/Maktabati/releases/latest")!

    var hasKey: Bool { Key.read() != nil }

    func saveKey(_ raw: String) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Key.write(key)
        askKey = false
        state = .idle
        Task { await update() }
    }
    func forgetKey() { Key.write(nil); newer = nil; state = .idle }

    /// One tap: look, download, and hand the file over to the signing app.
    func update() async {
        guard state != .checking else { return }
        if case .downloading = state { return }
        guard let key = Key.read() else { askKey = true; return }
        state = .checking
        do {
            let release = try await find(key)
            guard Self.isNewer(release.version, than: Self.version) else { newer = nil; state = .latest; return }
            newer = release.version
            guard let asset = release.assets.first(where: { $0.name.hasSuffix(".ipa") }) else { throw Problem.other }
            state = .downloading(release.version)
            let temp = try await get(asset.url, key, accept: "application/octet-stream")
            let target = URL.temporaryDirectory.appending(path: "Maktabati-\(release.version).ipa")
            try? FileManager.default.removeItem(at: target)
            try temp.write(to: target)
            state = .idle
            file = SharedFile(url: target)
        } catch Problem.key {
            state = .failed(L("GitHub didn't accept the key. It may have expired: paste a new one.", "جيت هب ما قبل المفتاح. يمكن انتهى، حط واحد جديد."))
        } catch {
            state = .failed(L("Couldn't download. Check your internet and try again.", "ما قدرت أحمل. شوف النت وجرب مرة ثانية."))
        }
    }

    /// Quietly, at most twice a day.
    func peek() async {
        guard let key = Key.read(), Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "peeked") > 43_200,
              let release = try? await find(key) else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "peeked")
        newer = Self.isNewer(release.version, than: Self.version) ? release.version : nil
    }

    private func find(_ key: String) async throws -> Release {
        try JSONDecoder().decode(Release.self, from: await get(Self.latest, key, accept: "application/vnd.github+json"))
    }

    private func get(_ url: URL, _ key: String, accept: String) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request, delegate: KeepKeyHome())
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401, 403, 404: throw Problem.key
        default: throw Problem.other
        }
    }

    /// GitHub sends downloads on to a file server, which must not be given the key.
    private final class KeepKeyHome: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            var next = request
            if next.url?.host != "api.github.com" { next.setValue(nil, forHTTPHeaderField: "Authorization") }
            return next
        }
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    private enum Key {
        private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                                   kSecAttrService as String: "maktabati.updates", kSecAttrAccount as String: "github"]
        static func read() -> String? {
            var q = query
            q[kSecReturnData as String] = true
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        static func write(_ key: String?) {
            SecItemDelete(query as CFDictionary)
            guard let key else { return }
            var q = query
            q[kSecValueData as String] = Data(key.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}

struct FileShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

struct UpdateKeySheet: View {
    @EnvironmentObject var updater: Updater
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Link(L("Open the key page on GitHub", "افتح صفحة المفتاح في جيت هب"),
                         destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
                    Text(L("1. Token name: Maktabati", "1. في Token name اكتب: Maktabati"))
                    Text(L("2. Expiration: the longest you can pick", "2. في Expiration اختر أطول مدة"))
                    Text(L("3. Repository access: Only select repositories, then Maktabati", "3. في Repository access اختر Only select repositories ثم Maktabati"))
                    Text(L("4. Permissions: add Contents, Read-only", "4. في Permissions ضيف Contents وخلها Read-only"))
                    Text(L("5. Generate token, copy it, and paste it here", "5. اضغط Generate token وانسخه وحطه هني"))
                } header: {
                    Text(L("Once only", "مرة وحدة بس"))
                } footer: {
                    Text(L("The key can only read this one app's files, and stays on this phone.", "المفتاح يقرأ ملفات هالتطبيق بس، ويبقى في جهازك."))
                }
                Section { SecureField(L("Paste the key", "حط المفتاح هني"), text: $key) }
            }
            .navigationTitle(L("Set up updates", "تجهيز التحديثات")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "إلغاء")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save", "حفظ")) { updater.saveKey(key) }.disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
