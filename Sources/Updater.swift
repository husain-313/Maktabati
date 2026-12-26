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
    private enum Problem: Error { case other }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private static let latest = URL(string: "https://github.com/husain-313/Maktabati/releases/latest")!

    /// One tap always downloads the newest version, even when it is the one installed, keeps it in the app's
    /// folder in Files, and offers it to the signing app.
    func update() async {
        guard state != .checking else { return }
        if case .downloading = state { return }
        state = .checking
        do {
            let version = try await find()
            newer = Self.isNewer(version, than: Self.version) ? version : nil
            state = .downloading(version)
            let temp = try await get(URL(string: "https://github.com/husain-313/Maktabati/releases/download/v\(version)/Maktabati.ipa")!).0
            // An app file is a zip. Anything else is an error page.
            guard temp.starts(with: [0x50, 0x4B]) else { throw Problem.other }
            let folder = URL.documentsDirectory
            let target = folder.appending(path: "Maktabati-\(version).ipa")
            try temp.write(to: target, options: .atomic)
            // Only the newest is worth keeping.
            for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where old.lastPathComponent.hasPrefix("Maktabati-") && old.pathExtension == "ipa" && old.lastPathComponent != target.lastPathComponent {
                try? FileManager.default.removeItem(at: old)
            }
            saved = version
            state = .idle
            file = SharedFile(url: target)
        } catch {
            state = .failed(L("Couldn't download. Check your internet and try again.", "ما قدرت أحمل. شوف النت وجرب مرة ثانية."))
        }
    }

    /// Quietly, at most twice a day.
    func peek() async {
        guard Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "peeked") > 43_200,
              let version = try? await find() else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "peeked")
        newer = Self.isNewer(version, than: Self.version) ? version : nil
    }

    /// The newest version's number. GitHub's plain "latest" address leads to it, without the hourly limit its API has.
    private func find() async throws -> String {
        let (_, response) = try await get(Self.latest)
        guard let tag = response.url?.lastPathComponent, tag.hasPrefix("v"), tag.dropFirst().first?.isNumber == true else { throw Problem.other }
        return String(tag.dropFirst())
    }

    private func get(_ url: URL) async throws -> (Data, URLResponse) {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        var tries = 0
        while true {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.other }
                return (data, response)
            } catch {
                // A weak connection often works the second time.
                tries += 1
                if tries == 3 { throw error }
                try await Task.sleep(for: .seconds(1.5))
            }
        }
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
