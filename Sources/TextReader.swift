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
        t.contentInset = UIEdgeInsets(top: 58, left: 0, bottom: 130, right: 0)
        t.register(BlockCell.self, forCellReuseIdentifier: "b")
        t.dataSource = c
        t.delegate = c
        t.resized = { [weak c] in c?.restore() }
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = c
        t.addGestureRecognizer(tap)
        c.apply(self, first: true)
        return t
    }

    func updateUIView(_ t: ReaderTable, context: Context) { context.coordinator.apply(self, first: false) }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
        var parent: TextReader
        weak var table: ReaderTable?
        private var place = Place()
        private var jumpID: UUID?
        private var marks: [Int: [Highlight]] = [:]
        private var flash = -1

        init(_ p: TextReader) { parent = p }

        func apply(_ new: TextReader, first: Bool) {
            guard let table else { return }
            let old = parent
            parent = new
            let restyled = first || old.style != new.style || old.blocks.count != new.blocks.count
            let remarked = first || old.highlights.map(\.id) != new.highlights.map(\.id)
            if remarked { marks = Dictionary(grouping: new.highlights, by: \.block) }
            if restyled {
                table.backgroundColor = new.style.backColor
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
            guard let t = table, t.bounds.width > 0, t.bounds.height > 0, !parent.blocks.isEmpty else { return }
            let path = IndexPath(row: min(max(place.block, 0), parent.blocks.count - 1), section: 0)
            for _ in 0..<3 {
                t.scrollToRow(at: path, at: .top, animated: false)
                t.layoutIfNeeded()
            }
            let r = t.rectForRow(at: path)
            let lowest = max(-t.contentInset.top, t.contentSize.height + t.contentInset.bottom - t.bounds.height)
            let y = r.minY + r.height * place.frac - t.contentInset.top
            t.setContentOffset(CGPoint(x: 0, y: min(max(y, -t.contentInset.top), lowest)), animated: false)
        }

        private func remember() {
            guard let t = table else { return }
            // The reading line sits just under the top bar, the same spot restore() uses.
            let y = max(t.contentOffset.y + t.contentInset.top, 1)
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
            let x = g.location(in: t).x / max(t.bounds.width, 1)
            guard parent.style.turns, x < 0.27 || x > 0.73 else { return parent.onTap() }
            // An Arabic book moves on from the left side, an English one from the right.
            let arabic = parent.blocks[min(max(place.block, 0), parent.blocks.count - 1)].t.isArabic
            turn(forward: (x < 0.5) == arabic)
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
            func highlight(_ n: Int) {
                HighlightColor.last = n
                parent.onHighlight(Highlight(block: i, start: range.location, length: range.length, text: ns.substring(with: range), color: n, page: block.p))
                table?.visibleCells.forEach { _ = ($0 as? BlockCell)?.deselect() }
            }
            let colors = HighlightColor.names.enumerated().map { n, name in UIAction(title: name) { _ in highlight(n) } }
            var out: [UIMenuElement] = [UIAction(title: L("Highlight", "تظليل")) { _ in highlight(HighlightColor.last) }]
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
        }
        text.attributedText = s
        contentView.backgroundColor = flash ? UIColor.systemOrange.withAlphaComponent(0.22) : .clear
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
