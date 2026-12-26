import SwiftUI

@main
struct MaktabatiApp: App {
    @StateObject private var library = Library()
    @StateObject private var styles = StyleStore()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(styles)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar"))
                .tint(Color(red: 0.72, green: 0.42, blue: 0.16))
        }
    }
}
