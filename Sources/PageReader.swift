import SwiftUI
import PDFKit

/// What the reader can do with words picked on a page.
struct PageActions {
    var highlight: (Highlight) -> Void
    var unhighlight: ([UUID]) -> Void
    var meaning: (Picked) -> Void
    var translate: (Picked) -> Void
    var ask: (Picked) -> Void
    var mark: (Place) -> Void
    var say: (String) -> Void
    var note: (Highlight) -> Void
    var turned: () -> Void
}

/// The book's own pages, tinted to the chosen background. Words are picked and highlighted on the page itself:
/// their places are read off the picture, so it works on scans and on ordinary PDFs alike.
struct PageReader: UIViewRepresentable {
    let id: UUID
    let url: URL
    let style: ReaderStyle
    let highlights: [Highlight]
    let jump: Jump
    /// Which way the book runs, as far as its title and text tell.
    let arabic: Bool
    var onPage: (Int) -> Void
    var onTap: () -> Void
    var actions: PageActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PageHolder {
        let v = PageHolder()
        let c = context.coordinator
        c.holder = v
        c.words = PageWords(id: id, url: url)
        v.pdf.document = PDFDocument(url: url)
        v.flips = style.flips
        v.ready = { [weak c] in c?.go() }
        c.attach()
        c.trim()
        return v
    }

    func updateUIView(_ v: PageHolder, context: Context) {
        let c = context.coordinator
        let old = c.parent
        c.parent = self
        // Touching PDFView's settings makes it lay itself out again and lose its place, so only when they change.
        if old.style != style || !c.drawn { v.tint(style) }
        if old.highlights != highlights || old.style.isDark != style.isDark || !c.drawn { c.drawHighlights() }
        if v.flips != style.flips || old.style.trims != style.trims { v.flips = style.flips; v.fit(); c.go(); c.trim() } else if c.jumpID != jump.id { c.go() }
    }

    static func dismantleUIView(_ v: PageHolder, coordinator: Coordinator) { coordinator.clear() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
        var parent: PageReader
        weak var holder: PageHolder?
        var words: PageWords?
        var jumpID: UUID?
        var drawn = false
        private var settled = false
        private var current = 0
        private var annotations: [(PDFPage, PDFAnnotation)] = []

        /// Words `a` to `b` of a page, in reading order.
        private struct Selection { var page: Int; var words: [PageWord]; var a: Int; var b: Int }
        private var selection: Selection?
        private var touched: Highlight?
        private var movingEnd: Bool?
        private var clock: CADisplayLink?
        private lazy var menu = UIEditMenuInteraction(delegate: self)
        private let hold = UILongPressGestureRecognizer()
        private let drag = UIPanGestureRecognizer()

        init(_ p: PageReader) { parent = p }
        deinit { NotificationCenter.default.removeObserver(self) }

        func attach() {
            guard let v = holder else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            hold.addTarget(self, action: #selector(held(_:)))
            hold.minimumPressDuration = 0.3
            hold.delegate = self
            // Lifting the finger after a press is not a tap, which would drop the word just picked.
            tap.require(toFail: hold)
            drag.addTarget(self, action: #selector(dragged(_:)))
            drag.maximumNumberOfTouches = 1
            drag.delegate = self
            [tap, hold, drag].forEach(v.addGestureRecognizer)
            for way in [UISwipeGestureRecognizer.Direction.left, .right] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
                swipe.direction = way
                swipe.delegate = self
                v.addGestureRecognizer(swipe)
            }
            v.scroll?.panGestureRecognizer.require(toFail: drag)
            v.addInteraction(menu)
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .PDFViewPageChanged, object: v.pdf)
            NotificationCenter.default.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
        }

        /// A selection whose menu is gone would keep the pages from turning when the reader comes back.
        @objc private func left() { holder?.scroll?.isScrollEnabled = true; clear() }

        // MARK: Pages

        func go() {
            guard let v = holder, v.bounds.width > 0, let doc = v.pdf.document else { return }
            let fresh = jumpID != parent.jump.id
            jumpID = parent.jump.id
            let n = fresh || current == 0 ? parent.jump.place.page : current
            settled = false
            clear()
            // PDFView only moves reliably once it has laid itself out.
            DispatchQueue.main.async { [weak self] in
                if let page = doc.page(at: min(max(n - 1, 0), doc.pageCount - 1)) { v.pdf.go(to: page) }
                if v.flips { v.fit() }
                v.clearBar()
                self?.current = n
                self?.prepare(n)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.settled = true }
            }
        }

        @objc func changed() {
            guard settled, let pdf = holder?.pdf, let page = pdf.currentPage, let doc = pdf.document else { return }
            current = doc.index(for: page) + 1
            parent.onPage(current)
            prepare(current)
        }

        /// Reads the page being looked at ahead of time, so a press on it answers at once.
        private func prepare(_ page: Int) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.current == page else { return }
                _ = await self.words?.page(page)
            }
        }

        /// Shows only the printed part of each page. The page's own measures stay as they were, so words and highlights keep their places.
        func trim() {
            guard parent.style.trims else {
                if let v = holder, v.pdf.displayBox != .cropBox { v.pdf.displayBox = .cropBox; v.fit(); go() }
                return
            }
            let id = parent.id, url = parent.url
            Task { @MainActor [weak self] in
                let ink = await PageMargins.load(id, url)
                guard let self, let v = self.holder, let doc = v.pdf.document, self.parent.style.trims, ink.count == doc.pageCount else { return }
                self.settled = false
                self.clear()
                for (n, r) in PageMargins.frames(ink, flips: v.flips).enumerated() {
                    if let page = doc.page(at: n) { page.setBounds(page.area(of: r), for: .artBox) }
                }
                v.pdf.displayBox = .artBox
                v.fit()
                self.go()
            }
        }

        // MARK: Turning pages

        private var arabic: Bool { parent.arabic || (words?.ready(current) ?? []).prefix(12).contains { $0.t.isArabic } }

        @objc func swiped(_ g: UISwipeGestureRecognizer) {
            // A page that is zoomed in moves under the finger instead.
            guard let v = holder, v.flips, selection == nil, v.pdf.scaleFactor < v.pdf.minScaleFactor * 1.05 else { return }
            turn(forward: (g.direction == .right) == arabic)
        }

        private func turn(forward: Bool) {
            guard let v = holder, let pdf = holder?.pdf, forward ? pdf.canGoToNextPage : pdf.canGoToPreviousPage else { return }
            clear()
            let leaf = PageTurn(v, forward: forward, arabic: arabic)
            if forward { pdf.goToNextPage(nil) } else { pdf.goToPreviousPage(nil) }
            // Pages of one book are not always the same size.
            v.fit()
            leaf?.finish()
            parent.actions.turned()
        }

        // MARK: Picking words

        private func hit(_ point: CGPoint) -> (number: Int, page: PDFPage, at: CGPoint)? {
            guard let v = holder, let doc = v.pdf.document, let page = v.pdf.page(for: v.convert(point, to: v.pdf), nearest: true) else { return nil }
            let p = v.pdf.convert(v.convert(point, to: v.pdf), to: page)
            return (doc.index(for: page) + 1, page, page.fraction(of: p))
        }

        /// The word under a point, or the closest one. Lines count for more than places along a line.
        private func nearest(_ words: [PageWord], _ p: CGPoint, shape: CGSize) -> (Int, CGFloat)? {
            var best: (Int, CGFloat)?
            for (i, w) in words.enumerated() {
                let r = w.box
                let dx = max(r.minX - p.x, p.x - r.maxX, 0) * shape.width
                let dy = max(r.minY - p.y, p.y - r.maxY, 0) * shape.height
                let d = dx + dy * 3
                if best == nil || d < best!.1 { best = (i, d) }
            }
            return best
        }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard let v = holder else { return }
            switch g.state {
            case .began:
                // A finger that is already scrolling isn't picking a word.
                if let s = v.scroll, s.isDragging || s.isDecelerating { return }
                v.quiet(except: [hold, drag])
                v.scroll?.isScrollEnabled = false
                clear()
                let point = g.location(in: v)
                guard let h = hit(point) else { return }
                if let ready = words?.ready(h.number) {
                    pick(ready, h)
                } else {
                    parent.actions.say(L("Reading this page…", "أقرأ هالصفحة…"))
                    Task { @MainActor [weak self] in
                        guard let self, let found = await self.words?.page(h.number) else { return }
                        self.pick(found, h)
                        if g.state != .began && g.state != .changed { self.showMenu() }
                    }
                }
            case .changed:
                guard var s = selection, let h = hit(g.location(in: v)), h.number == s.page,
                      let (i, _) = nearest(s.words, h.at, shape: h.page.bounds(for: .cropBox).size) else { return }
                s.b = i
                selection = s
            case .ended, .cancelled, .failed:
                v.scroll?.isScrollEnabled = true
                if selection != nil { showMenu() }
            default: break
            }
        }

        private func pick(_ found: [PageWord], _ h: (number: Int, page: PDFPage, at: CGPoint)) {
            let size = h.page.bounds(for: .cropBox).size
            guard let (i, far) = nearest(found, h.at, shape: size), far < size.width * 0.12 else {
                parent.actions.say(found.isEmpty ? L("No words found on this page", "ما لقيت كلام في هالصفحة") : L("Press on a word", "اضغط على كلمة"))
                return
            }
            UISelectionFeedbackGenerator().selectionChanged()
            selection = Selection(page: h.number, words: found, a: i, b: i)
            clock?.invalidate()
            clock = CADisplayLink(target: self, selector: #selector(draw))
            clock?.add(to: .main, forMode: .common)
        }

        func clear() {
            selection = nil
            touched = nil
            clock?.invalidate()
            clock = nil
            holder?.marker.show([], ends: nil)
            menu.dismissMenu()
        }

        /// One box for each line of the selection.
        private func boxes(_ s: Selection) -> [CGRect] {
            var out: [CGRect] = []
            var line = -1
            for w in s.words[min(s.a, s.b)...max(s.a, s.b)] {
                if w.line == line { out[out.count - 1] = out[out.count - 1].union(w.box) } else { out.append(w.box); line = w.line }
            }
            // Lines printed close together share the space between them, so colours don't pile up.
            for i in out.indices.dropFirst() where out[i].maxY > out[i - 1].minY && out[i].midY < out[i - 1].midY {
                let middle = (out[i].maxY + out[i - 1].minY) / 2
                out[i].size.height = middle - out[i].minY
                out[i - 1] = CGRect(x: out[i - 1].minX, y: middle, width: out[i - 1].width, height: out[i - 1].maxY - middle)
            }
            return out
        }

        private func onScreen(_ r: CGRect, _ page: PDFPage) -> CGRect {
            guard let v = holder else { return .zero }
            return v.convert(v.pdf.convert(page.area(of: r), from: page), from: v.pdf)
        }

        /// The two ends, where the handles go: Arabic starts on the right.
        private func ends(_ s: Selection, _ page: PDFPage) -> (CGPoint, CGPoint) {
            let first = s.words[min(s.a, s.b)], last = s.words[max(s.a, s.b)]
            let f = onScreen(first.box, page), l = onScreen(last.box, page)
            return (CGPoint(x: first.t.isArabic ? f.maxX : f.minX, y: f.minY), CGPoint(x: last.t.isArabic ? l.minX : l.maxX, y: l.maxY))
        }

        /// Follows the page while it scrolls and zooms.
        @objc private func draw() {
            guard let s = selection, let page = holder?.pdf.document?.page(at: s.page - 1) else { return }
            holder?.marker.show(boxes(s).map { onScreen($0, page) }, ends: ends(s, page))
        }

        // MARK: Moving the ends

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === drag else { return true }
            guard let v = holder, let s = selection, let page = v.pdf.document?.page(at: s.page - 1) else { return false }
            let move = drag.translation(in: v), now = drag.location(in: v)
            let start = CGPoint(x: now.x - move.x, y: now.y - move.y)
            let (a, b) = ends(s, page)
            let da = hypot(start.x - a.x, start.y - a.y), db = hypot(start.x - b.x, start.y - b.y)
            guard min(da, db) < 36 else { return false }
            movingEnd = db <= da
            return true
        }

        @objc func dragged(_ g: UIPanGestureRecognizer) {
            guard let v = holder, var s = selection, let end = movingEnd else { return }
            if g.state == .began {
                menu.dismissMenu()
                (s.a, s.b) = (min(s.a, s.b), max(s.a, s.b))
                selection = s
            }
            if g.state == .changed, let h = hit(g.location(in: v)), h.number == s.page,
               let (i, _) = nearest(s.words, h.at, shape: h.page.bounds(for: .cropBox).size) {
                if end { s.b = max(i, s.a) } else { s.a = min(i, s.b) }
                selection = s
            }
            if g.state == .ended || g.state == .cancelled { movingEnd = nil; showMenu() }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { g !== drag && g !== hold }

        // MARK: Tapping

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = holder else { return }
            if selection != nil { return clear() }
            if let h = hit(g.location(in: v)),
               let found = parent.highlights.last(where: { $0.page == h.number && ($0.rects ?? []).contains { $0.insetBy(dx: -0.01, dy: -0.004).contains(h.at) } }) {
                touched = found
                menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: g.location(in: v)))
                return
            }
            let x = g.location(in: v).x / max(v.bounds.width, 1)
            if v.flips, parent.style.turns, x < 0.2 || x > 0.8 { return turn(forward: (x < 0.5) == arabic) }
            parent.onTap()
        }

        // MARK: The menu

        private func showMenu() {
            guard let s = selection, let page = holder?.pdf.document?.page(at: s.page - 1), let first = boxes(s).first else { return }
            let r = onScreen(first, page)
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: r.midX, y: r.minY)))
        }

        func editMenuInteraction(_ i: UIEditMenuInteraction, targetRectFor c: UIEditMenuConfiguration) -> CGRect {
            guard let s = selection, let page = holder?.pdf.document?.page(at: s.page - 1) else { return CGRect(origin: c.sourcePoint, size: .zero) }
            return boxes(s).map { onScreen($0, page) }.reduce(CGRect.null) { $0.union($1) }
        }

        func editMenuInteraction(_ i: UIEditMenuInteraction, menuFor c: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let act = parent.actions
            if let h = touched {
                return HighlightMenu.make(h, note: { [weak self] in self?.touched = nil; act.note(h) },
                                          remove: { [weak self] in self?.touched = nil; act.unhighlight([h.id]) },
                                          recolor: { [weak self] new in self?.touched = nil; act.unhighlight([h.id]); act.highlight(new) })
            }
            guard let s = selection else { return nil }
            let low = min(s.a, s.b), high = max(s.a, s.b)
            let text = s.words[low...high].map(\.t).joined(separator: " ")
            let near = s.words.filter { $0.line >= s.words[low].line - 1 && $0.line <= s.words[high].line + 1 }.map(\.t).joined(separator: " ")
            let rects = boxes(s)
            func highlight(_ n: Int, note: Bool = false) {
                HighlightColor.last = n
                let new = Highlight(block: -1, start: low, length: high - low + 1, text: text, color: n, page: s.page, rects: rects)
                act.highlight(new)
                clear()
                if note { act.note(new) }
            }
            let colors = HighlightColor.names.enumerated().map { n, name in UIAction(title: name) { _ in highlight(n) } }
            var out: [UIMenuElement] = [UIAction(title: L("Highlight", "تظليل")) { _ in highlight(HighlightColor.last) },
                                        UIAction(title: L("Note", "ملاحظة")) { _ in highlight(HighlightColor.last, note: true) }]
            if let picked = Picked(text: text, sentence: near) {
                if picked.isWord { out.append(UIAction(title: L("Meaning", "المعنى")) { [weak self] _ in self?.clear(); act.meaning(picked) }) }
                out.append(UIAction(title: L("Translate", "ترجمة")) { [weak self] _ in self?.clear(); act.translate(picked) })
                out.append(UIAction(title: L("Ask Claude", "اسأل كلود")) { [weak self] _ in self?.clear(); act.ask(picked) })
            }
            out.append(UIAction(title: L("Copy", "نسخ")) { [weak self] _ in UIPasteboard.general.string = text; self?.clear() })
            out.append(UIMenu(title: L("Colour", "اللون"), children: colors))
            out.append(UIAction(title: L("Bookmark", "وقفت هنا")) { [weak self] _ in self?.clear(); act.mark(Place(block: -1, frac: 0, page: s.page)) })
            return UIMenu(children: out)
        }

        // MARK: Saved highlights

        func drawHighlights() {
            guard let doc = holder?.pdf.document else { return }
            drawn = true
            for (page, a) in annotations { page.removeAnnotation(a) }
            annotations = []
            for h in parent.highlights {
                guard let rects = h.rects, let page = doc.page(at: h.page - 1) else { continue }
                for r in rects {
                    let a = PDFAnnotation(bounds: page.area(of: r).insetBy(dx: -1.5, dy: 0), forType: .highlight, withProperties: nil)
                    a.color = HighlightColor.onPage(h.color, dark: parent.style.isDark)
                    page.addAnnotation(a)
                    annotations.append((page, a))
                    if !(h.note ?? "").isEmpty {
                        let line = PDFAnnotation(bounds: a.bounds, forType: .underline, withProperties: nil)
                        line.color = parent.style.isDark ? .white : UIColor(red: 0.75, green: 0.35, blue: 0.1, alpha: 1)
                        page.addAnnotation(line)
                        annotations.append((page, line))
                    }
                }
            }
        }
    }
}

enum HighlightColor {
    static var names: [String] { [L("Yellow", "أصفر"), L("Green", "أخضر"), L("Pink", "وردي")] }
    /// The one used last is the one a single tap gives.
    static var last: Int {
        get { min(max(UserDefaults.standard.integer(forKey: "highlightColor"), 0), 2) }
        set { UserDefaults.standard.set(newValue, forKey: "highlightColor") }
    }
    /// Dark pages are shown inverted, so their colours are turned around beforehand.
    static func onPage(_ n: Int, dark: Bool) -> UIColor {
        let c: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.88, 0.35), (0.62, 0.90, 0.60), (1, 0.70, 0.80)]
        let (r, g, b) = c[min(max(n, 0), 2)]
        return dark ? UIColor(red: 0.9 - r * 0.42, green: 0.9 - g * 0.42, blue: 0.9 - b * 0.42, alpha: 1) : UIColor(red: r, green: g, blue: b, alpha: 1)
    }
}

extension PDFPage {
    /// From a place on the page as shown (0 to 1, from the bottom left) to the page's own space, which a rotated page turns.
    func area(of r: CGRect) -> CGRect {
        let b = bounds(for: .cropBox)
        let u: CGRect
        switch ((rotation % 360) + 360) % 360 {
        case 90: u = CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
        case 180: u = CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
        case 270: u = CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
        default: u = r
        }
        return CGRect(x: b.minX + u.minX * b.width, y: b.minY + u.minY * b.height, width: u.width * b.width, height: u.height * b.height)
    }
    func fraction(of p: CGPoint) -> CGPoint {
        let b = bounds(for: .cropBox)
        let x = (p.x - b.minX) / max(b.width, 1), y = (p.y - b.minY) / max(b.height, 1)
        switch ((rotation % 360) + 360) % 360 {
        case 90: return CGPoint(x: y, y: 1 - x)
        case 180: return CGPoint(x: 1 - x, y: 1 - y)
        case 270: return CGPoint(x: 1 - y, y: x)
        default: return CGPoint(x: x, y: y)
        }
    }
}

/// The selection being made, drawn over the page.
final class MarkerView: UIView {
    private let fill = CAShapeLayer()
    private let knobs = CAShapeLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(fill)
        layer.addSublayer(knobs)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ rects: [CGRect], ends: (CGPoint, CGPoint)?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        rects.forEach { path.addRoundedRect(in: $0.insetBy(dx: -1, dy: -1), cornerWidth: 2, cornerHeight: 2) }
        fill.path = path
        fill.fillColor = UIColor.systemBlue.withAlphaComponent(0.28).cgColor
        let dots = CGMutablePath()
        if let (a, b) = ends {
            dots.addEllipse(in: CGRect(x: a.x - 6, y: a.y - 11, width: 12, height: 12))
            dots.addEllipse(in: CGRect(x: b.x - 6, y: b.y - 1, width: 12, height: 12))
        }
        knobs.path = dots
        knobs.fillColor = UIColor.systemBlue.cgColor
        CATransaction.commit()
    }
}

final class PageHolder: UIView {
    let pdf = PDFView()
    let marker = MarkerView()
    private let filter = UIView()
    private var last = CGSize.zero
    var ready: (() -> Void)?
    var flips = false {
        didSet { if flips != oldValue || pdf.displayMode == .twoUp { pdf.displayMode = flips ? .singlePage : .singlePageContinuous } }
    }
    var scroll: UIScrollView? { pdf.subviews.compactMap { $0 as? UIScrollView }.first }

    override init(frame: CGRect) {
        super.init(frame: frame)
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        // Fitting is done once per width, below. Left to PDFView it happens again on every page, and pulls the page back.
        pdf.autoScales = false
        pdf.pageShadowsEnabled = false
        pdf.pageBreakMargins = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        filter.isUserInteractionEnabled = false
        addSubview(pdf)
        addSubview(filter)
        addSubview(marker)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Stops PDFView's own magnifier and selection, which know nothing of the words in a picture.
    func quiet(except mine: [UIGestureRecognizer]) {
        func walk(_ v: UIView) {
            for g in v.gestureRecognizers ?? [] where g.isEnabled && !mine.contains(g) && !(g is UIPanGestureRecognizer) && !(g is UIPinchGestureRecognizer) {
                g.isEnabled = false
                g.isEnabled = true
            }
            v.subviews.forEach(walk)
        }
        walk(pdf)
    }

    /// Light backgrounds multiply over the page; dark ones invert it.
    func tint(_ style: ReaderStyle) {
        pdf.backgroundColor = .white
        if style.isDark {
            filter.backgroundColor = UIColor(white: 0.9, alpha: 1)
            filter.layer.compositingFilter = "differenceBlendMode"
        } else {
            filter.backgroundColor = style.backColor
            filter.layer.compositingFilter = "multiplyBlendMode"
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pdf.frame = bounds
        filter.frame = bounds
        marker.frame = bounds
        guard bounds.width != last.width, bounds.width > 0 else { return }
        last = bounds.size
        fit()
        guard pdf.scaleFactorForSizeToFit > 0 else { last = .zero; return }
        ready?()
    }

    /// A scrolled page starts under the title bar; leave it room, or its first line is hidden.
    func clearBar() {
        guard let scroll else { return }
        let bar: CGFloat = flips ? 0 : 52
        if scroll.contentInset.top != bar { scroll.contentInset.top = bar }
        guard bar > 0 else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: max(scroll.contentOffset.y - bar, -bar)), animated: false)
    }

    func fit() {
        pdf.layoutDocumentView()
        let fit = pdf.scaleFactorForSizeToFit
        guard fit > 0 else { return }
        pdf.minScaleFactor = fit
        pdf.maxScaleFactor = max(fit * 5, 1)
        pdf.scaleFactor = fit
    }
}
