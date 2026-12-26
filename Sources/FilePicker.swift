import SwiftUI
import UniformTypeIdentifiers

/// The Files picker, asking for copies. SwiftUI's fileImporter opens files in place, which needs an
/// access grant that an app signed outside the App Store may not get: its Open button then does nothing.
struct FilePicker: UIViewControllerRepresentable {
    let types: [UTType]
    let many: Bool
    /// Called once, with nothing when the reader cancelled.
    let done: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let v = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        v.allowsMultipleSelection = many
        v.shouldShowFileExtensions = true
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: ([URL]) -> Void
        init(_ done: @escaping ([URL]) -> Void) { self.done = done }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls) }
        func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { done([]) }
    }
}
