import SwiftUI

/// Moves a reader to a place. A new id means a new jump.
struct Jump: Equatable {
    var id = UUID()
    var place: Place
    var flash = false
}

/// The text of a book: one table row per paragraph, so a book of any length opens fast.
struct TextReader: UIViewRepresentable {
    let blocks: [Block]
    let style: ReaderStyle
    let highlights: [Highlight]
    let jump: Jump
    var onPlace: (Place) -> Void
    var onTap: () -> Void
    var onHighlight: (Highlight) -> Void
    var onUnhighlight: ([UUID]) -> Void
    var onMark: (Place) -> Void
    var onMeaning: (Picked) -> Void
    var onTranslate: (Picked) -> Void
    var onAsk: (Picked) -> Void
    var onNote: (Highlight) -> Void
    var onTurn: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ReaderTable {
        let t = ReaderTable(frame: .zero, style: .plain)
        let c = context.coordinator
        c.table = t
        t.separatorStyle = .none
        t.allowsSelection = false
        t.showsVerticalScrollIndicator = false
        // The insets keep the first and last lines clear of the bars.
        // A tap on the status bar must not lose the reader's place.
        t.scrollsToTop = false
        t.estimatedRowHeight = 180
        t.register(BlockCell.self, forCellReuseIdentifier: "b")
        t.dataSource = c
        t.delegate = c
        t.resized = { [weak c] in c?.restore() }
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = c
        t.addGestureRecognizer(tap)
        for way in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: c, action: #selector(Coordinator.swiped(_:)))
            swipe.direction = way
            swipe.delegate = c
            t.addGestureRecognizer(swipe)
        }
        t.addInteraction(c.noteMenu)
        c.apply(self, first: true)
        return t
    }

    func updateUIView(_ t: ReaderTable, context: Context) { context.coordinator.apply(self, first: false) }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
        var parent: TextReader
        weak var table: ReaderTable?
        private var place = Place()
        private var jumpID: UUID?
        private var marks: [Int: [Highlight]] = [:]
        private var flash = -1
        private var touched: Highlight?
        lazy var noteMenu = UIEditMenuInteraction(delegate: self)
        private var flips: Bool { parent.style.flips }

        init(_ p: TextReader) { parent = p }

        func apply(_ new: TextReader, first: Bool) {
            guard let table else { return }
            let old = parent
            parent = new
            let restyled = first || old.style != new.style || old.blocks.count != new.blocks.count
            let remarked = first || old.highlights != new.highlights
            if remarked { marks = Dictionary(grouping: new.highlights, by: \.block) }
            if restyled {
                table.backgroundColor = new.style.backColor
                table.covers(new.style.backColor)
                table.reloadData()
            } else if remarked {
                table.reconfigureRows(at: table.indexPathsForVisibleRows ?? [])
            }
            if jumpID != new.jump.id {
                jumpID = new.jump.id
                place = new.jump.place
                if new.jump.flash { light(place.block) }
                restore()
            } else if restyled {
                restore()
            }
        }

        private func light(_ row: Int) {
            flash = row
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.flash == row, let t = self.table else { return }
                self.flash = -1
                t.reconfigureRows(at: t.indexPathsForVisibleRows ?? [])
            }
        }

        /// Puts `place` at the top of the screen. Row heights are guesses until shown, so it settles in a few passes.
        func restore() {
            trail = []
            guard let t = table, t.bounds.width > 0, t.bounds.height > 0, !parent.blocks.isEmpty else { return }
            t.isScrollEnabled = !flips
            // Room for the bars while scrolling. A turned page fills the screen, and any line may start one.
            t.contentInset = flips ? UIEdgeInsets(top: 18, left: 0, bottom: t.bounds.height, right: 0) : UIEdgeInsets(top: 58, left: 0, bottom: 130, right: 0)
            let path = IndexPath(row: min(max(place.block, 0), parent.blocks.count - 1), section: 0)
            for _ in 0..<2 {
                t.scrollToRow(at: path, at: .top, animated: false)
                t.layoutIfNeeded()
            }
            let frac = place.frac
            pin(path.row) { $0 * frac }
            if flips { settle() } else { t.uncover() }
        }

        /// Puts a spot of a row at the reading line and makes sure it stays there. Rows above it get their real heights
        /// only once shown, which moves everything below them, so this looks again until nothing moves.
        private func pin(_ row: Int, _ into: (CGFloat) -> CGFloat) {
            guard let t = table, row < t.numberOfRows(inSection: 0) else { return }
            let path = IndexPath(row: row, section: 0)
            for _ in 0..<12 {
                let r = t.rectForRow(at: path)
                let lowest = max(-t.contentInset.top, t.contentSize.height + t.contentInset.bottom - t.bounds.height)
                let y = min(max(r.minY + into(r.height) - t.contentInset.top, -t.contentInset.top), lowest)
                let there = abs(t.contentOffset.y - y) < 0.5
                if !there { t.contentOffset.y = y }
                t.layoutIfNeeded()
                if there, abs(t.rectForRow(at: path).minY - r.minY) < 0.5, abs(t.contentOffset.y - y) < 0.5 { return }
            }
        }
        /// The row at a height, and how far into it that is.
        private func spot(_ y: CGFloat) -> (row: Int, into: CGFloat)? {
            guard let t = table, let path = t.indexPathForRow(at: CGPoint(x: t.bounds.midX, y: max(y + 1, 1))) else { return nil }
            return (path.row, max(y - t.rectForRow(at: path).minY, 0))
        }

        // MARK: Pages

        /// Where the pages turned so far began, so that going back shows the very same ones.
        private var trail: [(row: Int, into: CGFloat)] = []

        private var pageHeight: CGFloat {
            guard let t = table else { return 0 }
            return t.bounds.height - t.contentInset.top - max(t.window?.safeAreaInsets.bottom ?? 0, 16) - 6
        }

        /// Starts the page at the top of a line and covers the line that doesn't fit at the bottom.
        private func settle() {
            guard let t = table else { return }
            t.layoutIfNeeded()
            var top = t.contentOffset.y + t.contentInset.top
            if let line = t.lines().last(where: { $0.minY <= top + 3 }), line.maxY > top + 3 { top = line.minY }
            guard let start = spot(top) else { return }
            hold(start)
            // Once more after UIKit has finished its own pass, in case a row changed its height in it.
            settling += 1
            let mine = settling
            DispatchQueue.main.async { [weak self] in
                guard let self, self.settling == mine, self.flips else { return }
                self.hold(start)
            }
        }
        private var settling = 0

        private func hold(_ start: (row: Int, into: CGFloat)) {
            guard let t = table else { return }
            pin(start.row) { _ in start.into }
            let top = t.contentOffset.y + t.contentInset.top
            let end = t.lines().first { $0.minY >= top - 1 && $0.maxY > top + pageHeight }?.minY ?? top + pageHeight
            t.cover(top: top, bottom: max(end, top + 40))
            remember()
        }

        /// Turns one page. Swiping and tapping both end up here.
        private func turnPage(forward: Bool) {
            guard let t = table, !parent.blocks.isEmpty else { return }
            let top = t.contentOffset.y + t.contentInset.top
            if forward {
                guard let next = t.lines().first(where: { $0.minY >= top - 1 && $0.maxY > top + pageHeight }) else { return }
                if let here = spot(top) { trail.append(here) }
                // A line taller than the screen would otherwise start every page.
                guard let start = spot(max(next.minY, top + 40)) else { return }
                slide(forward: true)
                pin(start.row) { _ in start.into }
            } else if let old = trail.popLast() {
                slide(forward: false)
                pin(old.row) { _ in old.into }
            } else {
                guard top > 1, let path = t.indexPathForRow(at: CGPoint(x: t.bounds.midX, y: top + 1)) else { return }
                slide(forward: false)
                let into = top - t.rectForRow(at: path).minY
                // Rows above get their real heights as they appear, which moves this page: look again until it holds still.
                var now = top
                for _ in 0..<4 {
                    t.contentOffset.y = max(now - pageHeight, 0) - t.contentInset.top
                    t.layoutIfNeeded()
                    let new = t.rectForRow(at: path).minY + into
                    if abs(new - now) < 0.5 { break }
                    now = new
                }
                if let first = spot(max(t.lines().first { $0.minY >= now - pageHeight - 0.5 }?.minY ?? 0, 0)) { pin(first.row) { _ in first.into } }
            }
            settle()
            parent.onPlace(place)
            parent.onTurn()
        }

        private func slide(forward: Bool) {
            guard let t = table else { return }
            t.layer.add(PageSlide.make(forward: forward, arabic: arabic), forKey: "page")
        }
        /// An Arabic book moves on from the left side, an English one from the right.
        private var arabic: Bool { parent.blocks[min(max(place.block, 0), parent.blocks.count - 1)].t.isArabic }

        @objc func swiped(_ g: UISwipeGestureRecognizer) {
            guard flips, let t = table, !t.visibleCells.contains(where: { ($0 as? BlockCell)?.selecting ?? false }) else { return }
            turnPage(forward: (g.direction == .right) == arabic)
        }

        private func remember() {
            guard let t = table else { return }
            // The reading line sits just under the top bar, the same spot restore() uses.
            let y = max(t.contentOffset.y + t.contentInset.top + 0.5, 1)
            guard let path = t.indexPathForRow(at: CGPoint(x: t.bounds.midX, y: y)) else { return }
            let r = t.rectForRow(at: path)
            let frac = r.height > 0 ? Double((y - r.minY) / r.height) : 0
            place = Place(block: path.row, frac: min(max(frac, 0), 0.99), page: parent.blocks[path.row].p)
        }

        func scrollViewDidScroll(_ s: UIScrollView) {
            if s.isTracking || s.isDragging || s.isDecelerating { remember() }
        }
        func scrollViewDidEndDragging(_ s: UIScrollView, willDecelerate more: Bool) { if !more { remember(); parent.onPlace(place) } }
        func scrollViewDidEndDecelerating(_ s: UIScrollView) { remember(); parent.onPlace(place) }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let t = table else { return }
            // A tap that only drops a selection does nothing else.
            var selected = false
            for case let cell as BlockCell in t.visibleCells where cell.deselect() { selected = true }
            if selected { return }
            if let h = highlight(at: g.location(in: t)) {
                touched = h
                noteMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: g.location(in: t)))
                return
            }
            let x = g.location(in: t).x / max(t.bounds.width, 1)
            guard parent.style.turns, x < 0.27 || x > 0.73 else { return parent.onTap() }
            let on = (x < 0.5) == arabic
            if flips { turnPage(forward: on) } else { turn(forward: on) }
        }

        private func highlight(at p: CGPoint) -> Highlight? {
            guard let t = table, let path = t.indexPathForRow(at: p), let all = marks[path.row], !all.isEmpty,
                  let letter = (t.cellForRow(at: path) as? BlockCell)?.letter(at: p, in: t) else { return nil }
            return all.last { NSLocationInRange(letter, $0.range) }
        }

        func editMenuInteraction(_ i: UIEditMenuInteraction, menuFor c: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
            touched.map { h in
                HighlightMenu.make(h, note: { [weak self] in self?.parent.onNote(h) }, remove: { [weak self] in self?.parent.onUnhighlight([h.id]) },
                                   recolor: { [weak self] new in self?.parent.onUnhighlight([h.id]); self?.parent.onHighlight(new) })
            }
        }

        private func turn(forward: Bool) {
            guard let t = table else { return }
            let line = parent.style.uiFont().lineHeight + parent.style.size * parent.style.line
            // Keeps the last line or so on screen, so nothing cut at the edge is missed.
            let step = max(t.bounds.height - t.contentInset.top - t.safeAreaInsets.bottom - line * 1.5, line)
            let lowest = max(-t.contentInset.top, t.contentSize.height + t.contentInset.bottom - t.bounds.height)
            let y = min(max(t.contentOffset.y + (forward ? step : -step), -t.contentInset.top), lowest)
            t.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        }
        func scrollViewDidEndScrollingAnimation(_ s: UIScrollView) { remember(); parent.onPlace(place) }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { parent.blocks.count }

        func tableView(_ t: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
            let cell = t.dequeueReusableCell(withIdentifier: "b", for: path) as! BlockCell
            let i = path.row, block = parent.blocks[i]
            let newPage = block.p > 0 && (i == 0 || parent.blocks[i - 1].p != block.p)
            cell.show(block, newPage: newPage, style: parent.style, highlights: marks[i] ?? [], flash: i == flash,
                      width: t.bounds.width)
            cell.menu = { [weak self] range in self?.menu(i, range) ?? [] }
            return cell
        }

        private func menu(_ i: Int, _ range: NSRange) -> [UIMenuElement] {
            guard i < parent.blocks.count, range.length > 0 else { return [] }
            let block = parent.blocks[i]
            let ns = block.t as NSString
            guard NSMaxRange(range) <= ns.length else { return [] }
            func highlight(_ n: Int, note: Bool = false) {
                HighlightColor.last = n
                let new = Highlight(block: i, start: range.location, length: range.length, text: ns.substring(with: range), color: n, page: block.p)
                parent.onHighlight(new)
                if note { parent.onNote(new) }
                table?.visibleCells.forEach { _ = ($0 as? BlockCell)?.deselect() }
            }
            let colors = HighlightColor.names.enumerated().map { n, name in UIAction(title: name) { _ in highlight(n) } }
            var out: [UIMenuElement] = [UIAction(title: L("Highlight", "تظليل")) { _ in highlight(HighlightColor.last) },
                                        UIAction(title: L("Note", "ملاحظة")) { _ in highlight(HighlightColor.last, note: true) }]
            if let picked = Picked(range, in: block.t) {
                if picked.isWord { out.append(UIAction(title: L("Meaning", "المعنى")) { [weak self] _ in self?.parent.onMeaning(picked) }) }
                out.append(UIAction(title: L("Translate", "ترجمة")) { [weak self] _ in self?.parent.onTranslate(picked) })
                out.append(UIAction(title: L("Ask Claude", "اسأل كلود")) { [weak self] _ in self?.parent.onAsk(picked) })
            }
            out.append(UIMenu(title: L("Colour", "اللون"), children: colors))
            let touched = (marks[i] ?? []).filter { NSIntersectionRange($0.range, range).length > 0 }.map(\.id)
            if !touched.isEmpty {
                out.append(UIAction(title: L("Remove highlight", "شيل التظليل")) { [weak self] _ in self?.parent.onUnhighlight(touched) })
            }
            out.append(UIAction(title: L("Bookmark", "وقفت هنا")) { [weak self] _ in
                self?.parent.onMark(Place(block: i, frac: 0, page: block.p))
            })
            return out
        }
    }
}

extension String {
    var isArabic: Bool { unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF } }
}

final class ReaderTable: UITableView {
    var resized: (() -> Void)?
    private var last = CGSize.zero
    private let above = UIView()
    private let below = UIView()

    func covers(_ color: UIColor) { above.backgroundColor = color; below.backgroundColor = color }
    func uncover() { above.removeFromSuperview(); below.removeFromSuperview() }
    /// Hides everything outside one page.
    func cover(top: CGFloat, bottom: CGFloat) {
        for v in [above, below] {
            v.isUserInteractionEnabled = false
            v.layer.zPosition = 10
            if v.superview == nil { addSubview(v) }
        }
        above.frame = CGRect(x: 0, y: top - 400, width: bounds.width, height: 400)
        below.frame = CGRect(x: 0, y: bottom, width: bounds.width, height: bounds.height + 400)
    }
    /// The printed lines on screen, from the top, in the table's own space.
    func lines() -> [CGRect] {
        visibleCells.compactMap { $0 as? BlockCell }.sorted { $0.frame.minY < $1.frame.minY }.flatMap { $0.lines(in: self) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != last, bounds.width > 0 else { return }
        let first = last == .zero, widthChanged = bounds.width != last.width
        last = bounds.size
        // A change of height alone leaves the text where the reader has it.
        guard first || widthChanged else { return }
        reloadData()
        resized?()
    }
}

final class BlockCell: UITableViewCell, UITextViewDelegate {
    private let pageLabel = UILabel()
    private let text = UITextView(usingTextLayoutManager: false)
    private var left: NSLayoutConstraint!
    private var right: NSLayoutConstraint!
    private var bottom: NSLayoutConstraint!
    var menu: ((NSRange) -> [UIMenuElement])?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        text.isEditable = false
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.delegate = self
        pageLabel.textAlignment = .center
        pageLabel.font = .systemFont(ofSize: 13)
        let stack = UIStackView(arrangedSubviews: [pageLabel, text])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        left = stack.leftAnchor.constraint(equalTo: contentView.leftAnchor)
        right = contentView.rightAnchor.constraint(equalTo: stack.rightAnchor)
        bottom = contentView.bottomAnchor.constraint(equalTo: stack.bottomAnchor)
        bottom.priority = .init(999)
        NSLayoutConstraint.activate([left, right, bottom, stack.topAnchor.constraint(equalTo: contentView.topAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ b: Block, newPage: Bool, style: ReaderStyle, highlights: [Highlight], flash: Bool, width: CGFloat) {
        // Lines stay a comfortable length on an iPad.
        let side = max(style.margin, (width - 740) / 2)
        left.constant = side
        right.constant = side
        bottom.constant = style.size * (0.55 + style.line * 0.5)
        pageLabel.isHidden = !newPage
        pageLabel.text = L("Page \(b.p)", "صفحة \(b.p)")
        pageLabel.textColor = style.inkColor.withAlphaComponent(0.55)

        let arabic = b.t.isArabic
        let p = NSMutableParagraphStyle()
        p.baseWritingDirection = arabic ? .rightToLeft : .leftToRight
        p.alignment = b.h ? .center : style.justify ? .justified : arabic ? .right : .left
        p.lineSpacing = style.size * style.line
        let s = NSMutableAttributedString(string: b.t, attributes: [
            .font: style.uiFont(heading: b.h), .foregroundColor: style.inkColor, .paragraphStyle: p])
        for h in highlights where h.start >= 0 && NSMaxRange(h.range) <= s.length {
            let color = UIColor.highlights[min(max(h.color, 0), 2)]
            s.addAttribute(.backgroundColor, value: color.withAlphaComponent(style.isDark ? 0.38 : 0.45), range: h.range)
            if !(h.note ?? "").isEmpty { s.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: color], range: h.range) }
        }
        text.attributedText = s
        contentView.backgroundColor = flash ? UIColor.systemOrange.withAlphaComponent(0.22) : .clear
    }

    var selecting: Bool { text.selectedRange.length > 0 }

    func lines(in table: UITableView) -> [CGRect] {
        layoutIfNeeded()
        var out: [CGRect] = []
        text.layoutManager.ensureLayout(for: text.textContainer)
        text.layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: text.layoutManager.numberOfGlyphs)) { rect, _, _, _, _ in
            out.append(self.text.convert(rect, to: table))
        }
        // The page number belongs with the line under it.
        if !out.isEmpty { out[0] = CGRect(x: out[0].minX, y: frame.minY, width: out[0].width, height: out[0].maxY - frame.minY) }
        return out.isEmpty ? [frame] : out
    }

    func letter(at p: CGPoint, in table: UITableView) -> Int? {
        let q = text.convert(p, from: table)
        guard text.bounds.contains(q), text.textStorage.length > 0 else { return nil }
        return text.layoutManager.characterIndex(for: q, in: text.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
    }

    func deselect() -> Bool {
        guard text.selectedRange.length > 0 else { return false }
        text.selectedRange = NSRange(location: 0, length: 0)
        return true
    }

    func textView(_ t: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        // Our own "المعنى" and "ترجمة" replace the system's pair, so the words get saved.
        UIMenu(children: (menu?(range) ?? []) + suggestedActions.filter { ($0 as? UIMenu)?.identifier != .lookup })
    }
}

/// The sideways move of a turned page.
enum PageSlide {
    static func make(forward: Bool, arabic: Bool) -> CATransition {
        let t = CATransition()
        t.duration = 0.28
        t.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if UIAccessibility.isReduceMotionEnabled { t.type = .fade } else {
            t.type = .push
            t.subtype = forward == arabic ? .fromLeft : .fromRight
        }
        return t
    }
}

/// What tapping a highlight offers, on the text and on the page alike.
enum HighlightMenu {
    static func make(_ h: Highlight, note: @escaping () -> Void, remove: @escaping () -> Void, recolor: @escaping (Highlight) -> Void) -> UIMenu {
        let written = !(h.note ?? "").isEmpty
        let colors = HighlightColor.names.enumerated().map { n, name in
            UIAction(title: name) { _ in
                var new = h
                new.id = UUID()
                new.color = n
                HighlightColor.last = n
                recolor(new)
            }
        }
        return UIMenu(children: [
            UIAction(title: written ? L("Read note", "شوف الملاحظة") : L("Note", "ملاحظة")) { _ in note() },
            UIMenu(title: L("Colour", "اللون"), children: colors),
            UIAction(title: L("Copy", "نسخ")) { _ in UIPasteboard.general.string = h.text },
            UIAction(title: L("Remove highlight", "شيل التظليل"), attributes: .destructive) { _ in remove() }])
    }
}
