import SwiftUI
import PDFKit

/// The book's own pages, tinted to the chosen background.
struct PageReader: UIViewRepresentable {
    let url: URL
    let style: ReaderStyle
    let jump: Jump
    var onPage: (Int) -> Void
    var onTap: () -> Void
    /// Pressing and holding: the reader wants to select words, which a picture of a page has none of.
    var onHold: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PageHolder {
        let v = PageHolder()
        let c = context.coordinator
        c.holder = v
        v.pdf.document = PDFDocument(url: url)
        v.ready = { [weak c] in c?.go() }
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = c
        v.pdf.addGestureRecognizer(tap)
        if onHold != nil {
            let hold = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.held(_:)))
            hold.minimumPressDuration = 0.4
            hold.delegate = c
            v.pdf.addGestureRecognizer(hold)
        }
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.changed), name: .PDFViewPageChanged, object: v.pdf)
        return v
    }

    func updateUIView(_ v: PageHolder, context: Context) {
        let c = context.coordinator
        c.parent = self
        v.tint(style)
        if c.jumpID != jump.id { c.go() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PageReader
        weak var holder: PageHolder?
        var jumpID: UUID?
        private var settled = false
        private var current = 0
        init(_ p: PageReader) { parent = p }
        deinit { NotificationCenter.default.removeObserver(self) }

        func go() {
            guard let v = holder, v.bounds.width > 0, let doc = v.pdf.document else { return }
            let fresh = jumpID != parent.jump.id
            jumpID = parent.jump.id
            let n = fresh || current == 0 ? parent.jump.place.page : current
            settled = false
            // PDFView only moves reliably once it has laid itself out.
            DispatchQueue.main.async { [weak self] in
                if let page = doc.page(at: min(max(n - 1, 0), doc.pageCount - 1)) { v.pdf.go(to: page) }
                self?.current = n
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.settled = true }
            }
        }

        @objc func changed() {
            guard settled, let pdf = holder?.pdf, let page = pdf.currentPage, let doc = pdf.document else { return }
            current = doc.index(for: page) + 1
            parent.onPage(current)
        }
        @objc func tapped() { parent.onTap() }
        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let pdf = holder?.pdf else { return }
            // Puts the system's magnifier away.
            pdf.isUserInteractionEnabled = false
            DispatchQueue.main.async { pdf.isUserInteractionEnabled = true }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            parent.onHold?()
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
}

final class PageHolder: UIView {
    let pdf = PDFView()
    private let filter = UIView()
    private var last = CGSize.zero
    var ready: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        pdf.autoScales = true
        pdf.pageShadowsEnabled = false
        pdf.pageBreakMargins = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        filter.isUserInteractionEnabled = false
        addSubview(pdf)
        addSubview(filter)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Light backgrounds multiply over the page; dark ones invert it.
    func tint(_ style: ReaderStyle) {
        if style.isDark {
            pdf.backgroundColor = .white
            filter.backgroundColor = UIColor(white: 0.9, alpha: 1)
            filter.layer.compositingFilter = "differenceBlendMode"
        } else {
            pdf.backgroundColor = .white
            filter.backgroundColor = style.backColor
            filter.layer.compositingFilter = "multiplyBlendMode"
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pdf.frame = bounds
        filter.frame = bounds
        guard bounds.size != last, bounds.width > 0 else { return }
        last = bounds.size
        pdf.autoScales = true
        pdf.minScaleFactor = pdf.scaleFactorForSizeToFit
        pdf.maxScaleFactor = max(pdf.scaleFactorForSizeToFit * 5, 1)
        ready?()
    }
}
