import UIKit

/// A page turning like a sheet of paper, hinged at the spine: on the right in an Arabic book, on the left in an English one.
/// Make one before the page changes, and call `finish` after.
@MainActor
final class PageTurn {
    private static weak var running: PageTurn?
    private static let length = 0.45
    #if DEBUG
    /// Stops the sheet part of the way, for a picture.
    static var freeze: Double?
    #endif

    private let page: UIView
    private let cover = UIView()
    private let old: UIView
    private let forward: Bool
    private let arabic: Bool

    init?(_ page: UIView, forward: Bool, arabic: Bool) {
        Self.running?.clean()
        guard let host = page.superview, let old = page.snapshotView(afterScreenUpdates: false) else { return nil }
        self.page = page
        self.old = old
        self.forward = forward
        self.arabic = arabic
        cover.frame = page.frame
        cover.isUserInteractionEnabled = false
        old.frame = cover.bounds
        cover.addSubview(old)
        // Going on, the old page lifts off the new one. Going back, the page before comes down over the old one.
        if forward { host.insertSubview(cover, aboveSubview: page) } else { host.insertSubview(cover, belowSubview: page) }
        Self.running = self
    }

    func finish() {
        CATransaction.begin()
        CATransaction.setCompletionBlock { [self] in clean() }
        if UIAccessibility.isReduceMotionEnabled {
            fade(forward ? old.layer : page.layer, forward ? 1 : 0, forward ? 0 : 1)
            if forward { old.layer.opacity = 0 }
        } else {
            let shade = UIView(frame: cover.bounds)
            shade.backgroundColor = .black
            shade.layer.opacity = 0
            if forward {
                cover.insertSubview(shade, belowSubview: old)
                turn(old.layer)
                old.layer.transform = sheet(1)
                fade(shade.layer, 0.3, 0)
            } else {
                cover.addSubview(shade)
                turn(page.layer)
                fade(shade.layer, 0, 0.3)
            }
        }
        CATransaction.commit()
    }

    private var done = false
    /// Once only: a late second call would stop the turn that came after this one.
    private func clean() {
        guard !done else { return }
        done = true
        cover.removeFromSuperview()
        page.layer.removeAnimation(forKey: "turn")
        if Self.running === self { Self.running = nil }
    }

    /// The sheet when it is lying flat (0) up to standing on its edge (1).
    private func sheet(_ part: Double) -> CATransform3D {
        let w = page.bounds.width, spine = arabic ? w / 2 : -w / 2
        var depth = CATransform3DIdentity
        depth.m34 = -1 / (w * 4)
        let angle = (arabic ? 1 : -1) * CGFloat(part) * .pi / 2
        let up = CATransform3DConcat(CATransform3DMakeRotation(angle, 0, 1, 0), depth)
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-spine, 0, 0), up), CATransform3DMakeTranslation(spine, 0, 0))
    }

    /// The layer itself stays flat: only the animation moves, so laying out the screen meanwhile is safe.
    private func turn(_ layer: CALayer) {
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = (0...24).map { step -> NSValue in
            let t = Double(step) / 24, eased = t * t * (3 - 2 * t)
            return NSValue(caTransform3D: sheet(forward ? eased : 1 - eased))
        }
        run(a, layer)
    }

    private func fade(_ layer: CALayer, _ from: Float, _ to: Float) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        run(a, layer)
    }

    private func run(_ a: CAAnimation, _ layer: CALayer) {
        a.duration = Self.length
        #if DEBUG
        if let freeze = Self.freeze { a.speed = 0; a.timeOffset = Self.length * freeze }
        #endif
        layer.add(a, forKey: "turn")
    }
}
