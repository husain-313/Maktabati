import SwiftUI

/// Finds and downloads new versions from the app's public releases.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, downloading(String), failed(String)
    }
    @Published var state = State.idle
    @Published var file: SharedFile?
    /// A newer version, for the badge on the Settings tab.
    @Published var newer: String?
    /// The version just downloaded.
    @Published var saved: String?

    struct SharedFile: Identifiable { let url: URL; var id: URL { url } }
    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let url: URL }
        let tag_name: String
        let assets: [Asset]
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    }
    private enum Problem: Error { case other }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private static let latest = URL(string: "https://api.github.com/repos/husain-313/Maktabati/releases/latest")!

    /// One tap always downloads the newest version, even when it is the one installed, keeps it in the app's
    /// folder in Files, and offers it to the signing app.
    func update() async {
        guard state != .checking else { return }
        if case .downloading = state { return }
        state = .checking
        do {
            let release = try await find()
            newer = Self.isNewer(release.version, than: Self.version) ? release.version : nil
            guard let asset = release.assets.first(where: { $0.name.hasSuffix(".ipa") }) else { throw Problem.other }
            state = .downloading(release.version)
            let temp = try await get(asset.url, accept: "application/octet-stream")
            // An app file is a zip. Anything else is an error page.
            guard temp.starts(with: [0x50, 0x4B]) else { throw Problem.other }
            let folder = URL.documentsDirectory
            let target = folder.appending(path: "Maktabati-\(release.version).ipa")
            try temp.write(to: target, options: .atomic)
            // Only the newest is worth keeping.
            for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where old.lastPathComponent.hasPrefix("Maktabati-") && old.pathExtension == "ipa" && old.lastPathComponent != target.lastPathComponent {
                try? FileManager.default.removeItem(at: old)
            }
            saved = release.version
            state = .idle
            file = SharedFile(url: target)
        } catch {
            state = .failed(L("Couldn't download. Check your internet and try again.", "ما قدرت أحمل. شوف النت وجرب مرة ثانية."))
        }
    }

    /// Quietly, at most twice a day.
    func peek() async {
        guard Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "peeked") > 43_200,
              let release = try? await find() else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "peeked")
        newer = Self.isNewer(release.version, than: Self.version) ? release.version : nil
    }

    private func find() async throws -> Release {
        try JSONDecoder().decode(Release.self, from: await get(Self.latest, accept: "application/vnd.github+json"))
    }

    private func get(_ url: URL, accept: String) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.other }
        return data
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
}

struct FileShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}
