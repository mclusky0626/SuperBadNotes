import SwiftUI
import UIKit

/// A damped bulk wave and a local crest/trough left by the finger. Points for
/// the wake are memo-local; bulk displacement is expressed in fractions of gravity.
nonisolated struct MemoLiquidFlow {
    private(set) var bulk: CGPoint = .zero
    private var speed: CGPoint = .zero
    private(set) var wake: CGPoint = .zero
    private(set) var impulse: CGPoint = .zero

    mutating func push(at point: CGPoint, by delta: CGPoint) {
        wake = point
        let length = hypot(delta.x, delta.y)
        guard length > 0 else { return }
        let gain = min(1, 18 / length)
        impulse.x = max(-1, min(1, impulse.x + delta.x * gain / 24))
        impulse.y = max(-1, min(1, impulse.y + delta.y * gain / 24))
        speed.x += delta.x * gain * 0.075
        speed.y += delta.y * gain * 0.075
    }

    @discardableResult mutating func advance(toward gravity: CGPoint, dt: CGFloat) -> Bool {
        let dx = gravity.x - bulk.x, dy = gravity.y - bulk.y
        let energy = hypot(speed.x, speed.y) + hypot(dx, dy) + hypot(impulse.x, impulse.y)
        guard energy > 0.006 else {
            let changed = bulk != gravity || impulse != .zero
            bulk = gravity
            speed = .zero
            impulse = .zero
            return changed
        }
        speed.x += (44 * dx - 5.8 * speed.x) * dt
        speed.y += (44 * dy - 5.8 * speed.y) * dt
        bulk.x += speed.x * dt
        bulk.y += speed.y * dt
        wake.x += impulse.x * 48 * dt
        wake.y += impulse.y * 48 * dt
        let decay = exp(-3.6 * dt)
        impulse.x *= decay
        impulse.y *= decay
        return true
    }
}

nonisolated enum GelMemoGeometry {
    static func outline(_ rect: CGRect, pull: CGPoint, bulk: CGPoint = .zero) -> CGPath {
        let r = min(22, rect.width * 0.22, rect.height * 0.22)
        let w = rect.width, h = rect.height
        let centers = [CGPoint(x: w-r, y: r), CGPoint(x: w-r, y: h-r),
                       CGPoint(x: r, y: h-r), CGPoint(x: r, y: r)]
        var points: [CGPoint] = []
        let depth = min(w, h, 185) * 0.16
        func displaced(_ p: CGPoint) -> CGPoint {
            let x = 2 * p.x / max(w, 1) - 1, y = 2 * p.y / max(h, 1) - 1
            let corner = min(1, p.x / max(w-r, 1)) * min(1, p.y / max(h-r, 1))
            let stretch = pow(corner, 7)
            return CGPoint(x: rect.minX + p.x + depth * bulk.x * (1 - 0.82*y*y) * abs(x) + stretch*pull.x,
                           y: rect.minY + p.y + depth * bulk.y * (1 - 0.82*x*x) * abs(y) + stretch*pull.y)
        }
        for (i, center) in centers.enumerated() {
            let start = CGFloat(i-1) * .pi/2
            for j in 0...4 {
                let a = start + CGFloat(j) * .pi/8
                points.append(displaced(CGPoint(x: center.x + r*cos(a), y: center.y + r*sin(a))))
            }
            let midpoints = [CGPoint(x: w, y: h/2), CGPoint(x: w/2, y: h),
                             CGPoint(x: 0, y: h/2), CGPoint(x: w/2, y: 0)]
            points.append(displaced(midpoints[i]))
        }
        // Quadratic joins avoid overshoot where short corner arcs meet long edges.
        func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2)
        }
        let path = CGMutablePath()
        path.move(to: midpoint(points[points.count-1], points[0]))
        for i in points.indices {
            path.addQuadCurve(to: midpoint(points[i], points[(i+1) % points.count]), control: points[i])
        }
        path.closeSubpath()
        return path
    }

    static func tip(_ rect: CGRect, pull: CGPoint) -> CGPoint {
        let r = min(22, rect.width * 0.22, rect.height * 0.22)
        return CGPoint(x: rect.maxX - r * 0.29 + pull.x, y: rect.maxY - r * 0.29 + pull.y)
    }

    static func limited(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(105, max(-min(45, size.width * 0.25), point.x)),
                y: min(125, max(-min(34, size.height * 0.25), point.y)))
    }
}

/// Keep the native glass view and the captured page alive as the outline changes.
@Observable private final class LiquidMemoAppearance {
    var outline: CGPath = CGMutablePath()
    var optics = LiquidMemoOptics()
    var tint: UIColor
    var strength: Double
    var clear: Bool

    init(tint: UIColor, strength: Double, clear: Bool) {
        self.tint = tint
        self.strength = strength
        self.clear = clear
    }
}

private struct LiquidMemoGlass: View {
    let appearance: LiquidMemoAppearance
    let placement: GlassPlacement?

    let padding: CGFloat

    private var mark: GlassMark? {
        var mark = GlassMark(outline: appearance.outline, tint: appearance.tint, strength: appearance.strength)
        mark?.clear = appearance.clear
        return mark
    }

    var body: some View {
        if let mark {
            let frame = mark.frame
            GlassMarks(marks: [mark], frame: frame, placement: placement, surface: .panel, liquid: appearance.optics)
                .position(x: padding + frame.midX, y: padding + frame.midY)
        }
    }
}

final class GelMemoSurface: UIView {
    private static let padding: CGFloat = 145
    private let appearance: LiquidMemoAppearance
    private var paper: CGRect = .zero
    private var target: CGPoint?
    private var pull: CGPoint = .zero
    private var velocity: CGPoint = .zero
    private var last: CFTimeInterval?
    private var flow = MemoLiquidFlow()
    private var finger: CGPoint?
    private var link: CADisplayLink?
    private var drops: [UIView] = []
    var distortInk: ((CGAffineTransform) -> Void)?

    init(tint: UIColor, strength: Double, clear: Bool, placement: GlassPlacement?) {
        appearance = LiquidMemoAppearance(tint: tint, strength: strength, clear: clear)
        let content = UIHostingConfiguration { [appearance] in
            LiquidMemoGlass(appearance: appearance, placement: placement, padding: GelMemoSurface.padding)
        }.margins(.all, 0).makeContentView()
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        content.backgroundColor = .clear
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.frame = bounds
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setMaterial(tint: UIColor, strength: Double, clear: Bool) {
        appearance.tint = tint
        appearance.strength = strength
        appearance.clear = clear
    }

    func stir(at point: CGPoint) {
        if let finger {
            flow.push(at: point, by: CGPoint(x: point.x-finger.x, y: point.y-finger.y))
            render()
        }
        finger = point
    }

    func endStir() { finger = nil }

    func fit(_ rect: CGRect) {
        let padding = Self.padding
        let next = rect.insetBy(dx: -padding, dy: -padding)
        guard frame != next || paper.isEmpty else { return }
        frame = next
        paper = CGRect(x: padding, y: padding, width: rect.width, height: rect.height)
        render()
    }

    func stretch(_ point: CGPoint) {
        target = GelMemoGeometry.limited(point, in: paper.size)
        if link == nil, let target {
            pull = target
            render()
        }
    }

    func release(cancelled: Bool) {
        if !cancelled, let target, hypot(target.x, target.y) > 30 {
            drop(at: GelMemoGeometry.tip(paper, pull: pull), sideways: target.x * 0.28)
        }
        target = nil
        if link == nil { pull = .zero; render() }
    }

    func resetShape() {
        target = nil
        velocity = .zero
        finger = nil
        flow = MemoLiquidFlow()
        pull = .zero
        for drop in drops { drop.removeFromSuperview() }
        drops.removeAll()
        render()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        last = nil
        if window != nil {
            let link = CADisplayLink(target: TickTarget(self), selector: #selector(TickTarget.update(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    private final class TickTarget: NSObject {
        weak var surface: GelMemoSurface?
        init(_ surface: GelMemoSurface) { self.surface = surface }
        @objc func update(_ link: CADisplayLink) {
            if let surface { surface.tick(link.timestamp) } else { link.invalidate() }
        }
    }

    private func tick(_ timestamp: CFTimeInterval) {
        let dt = min(0.038, timestamp - (last ?? timestamp - 1 / 30))
        last = timestamp
        guard !paper.isEmpty, let window, window.bounds.intersects(convert(paper, to: window)) else { return }
        var parent = superview
        while let view = parent {
            if view.isHidden { return }
            parent = view.superview
        }
        let reduced = UIAccessibility.isReduceMotionEnabled
        let gravity = AppSettings.shared.glassTilt && !reduced ? MotionParallax.shared.glassGravity : .zero
        let flowing = flow.advance(toward: gravity, dt: dt)
        let request = target ?? .zero
        let dx = request.x - pull.x, dy = request.y - pull.y
        if reduced {
            let changed = pull != request
            pull = request
            velocity = .zero
            if changed || flowing { render() }
        } else if hypot(dx, dy) > 0.12 || hypot(velocity.x, velocity.y) > 0.4 {
            let spring: CGFloat = target == nil ? 98 : 220
            let damping: CGFloat = target == nil ? 12 : 25
            velocity.x += (spring * dx - damping * velocity.x) * dt
            velocity.y += (spring * dy - damping * velocity.y) * dt
            pull.x += velocity.x * dt
            pull.y += velocity.y * dt
            render()
        } else if flowing || velocity != .zero || pull != request {
            pull = request
            velocity = .zero
            render()
        }
    }

    private func render() {
        let bulk = UIAccessibility.isReduceMotionEnabled ? CGPoint.zero : flow.bulk
        // Geometry and shader coordinates are memo-local, including any area
        // that flows past the original frame. Only the host has overflow padding.
        let rect = CGRect(origin: .zero, size: paper.size)
        let local = GelMemoGeometry.outline(rect, pull: pull, bulk: bulk)
        appearance.optics = LiquidMemoOptics(size: rect.size, bulk: bulk, wake: flow.wake, impulse: flow.impulse)
        appearance.outline = local
        syncInk()
    }

    func syncInk() {
        let bulk = appearance.optics.bulk
        distortInk?(CGAffineTransform(a: 1, b: pull.y / max(180, paper.width * 4) + bulk.y * 0.018,
                                      c: pull.x / max(180, paper.height * 4) + bulk.x * 0.018,
                                      d: 1 + pull.y / max(420, paper.height * 5),
                                      tx: bulk.x * 3, ty: bulk.y * 3))
    }

    private func drop(at origin: CGPoint, sideways: CGFloat) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let material = UIGlassEffect(style: .clear)
        material.tintColor = appearance.tint.withAlphaComponent(appearance.strength)
        let drop = UIVisualEffectView(effect: material)
        drop.bounds = CGRect(x: 0, y: 0, width: 13, height: 19)
        drop.cornerConfiguration = .capsule()
        drop.center = origin
        addSubview(drop)
        drops.append(drop)
        let fall = CAKeyframeAnimation(keyPath: "position")
        let path = CGMutablePath()
        path.move(to: origin)
        path.addQuadCurve(to: CGPoint(x: origin.x + sideways, y: origin.y + 112),
                          control: CGPoint(x: origin.x + sideways * 0.5, y: origin.y + 11))
        fall.path = path
        fall.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let vanish = CAKeyframeAnimation(keyPath: "opacity")
        vanish.values = [1, 0.93, 0]
        vanish.keyTimes = [0, 0.72, 1]
        let animation = CAAnimationGroup()
        animation.duration = 0.75
        for child in [fall, vanish] { child.duration = animation.duration }
        animation.animations = [fall, vanish]
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak drop] in
            guard let drop else { return }
            drop.removeFromSuperview()
            self?.drops.removeAll { $0 === drop }
        }
        drop.layer.opacity = 0
        drop.layer.add(animation, forKey: "fall")
        CATransaction.commit()
    }
}
