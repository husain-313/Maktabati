import Foundation

/// One paragraph of a book. `p` is the page it starts on (1-based, 0 = the book has no pages).
struct Block: Codable, Sendable {
    var t: String
    var p: Int = 0
    var h: Bool = false
}

/// A reading position. `block` is -1 when only the page is known.
struct Place: Codable, Equatable, Sendable {
    var block = -1
    var frac = 0.0
    var page = 0
}

struct Mark: Codable, Identifiable, Sendable {
    var id = UUID()
    var place: Place
    var note = ""
    var snippet = ""
    var date = Date()
}

struct Highlight: Codable, Identifiable, Sendable, Equatable {
    var id = UUID()
    var block: Int
    var start: Int
    var length: Int
    var text: String
    var color: Int
    var page: Int
    var date = Date()
    /// Optional, so books saved by 1.0 and 1.1 still open.
    var note: String?
    /// Where it is on the page itself (0 to 1, from the bottom left). Those made on the text have none.
    var rects: [CGRect]?
    var range: NSRange { NSRange(location: start, length: length) }
}

enum BookKind: String, Codable, Sendable { case pdf, epub, txt }
enum ReadMode: String, Codable, Sendable { case text, page }

struct Book: Codable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var author = ""
    /// The reader's own category, or nil. Up to 2.1 this was "religious" or "novel".
    var shelf: String?
    var source: String
    var kind: BookKind
    var hasText = false
    var pages = 0
    var place = Place()
    var mode: ReadMode = .text
    var progress = 0.0
    var finished = false
    var added = Date()
    var opened: Date?
    var marks: [Mark] = []
    var highlights: [Highlight] = []

    var reading: Bool { opened != nil && !finished }
}
