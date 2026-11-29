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

    @discardableResult mutating func advance(toward gravity: CGPoint, dt: CGFloat, viscosity: Double = 0.5) -> Bool {
        let dx = gravity.x - bulk.x, dy = gravity.y - bulk.y
        let energy = hypot(speed.x, speed.y) + hypot(dx, dy) + hypot(impulse.x, impulse.y)
        guard energy > 0.006 else {
            let changed = bulk != gravity || impulse != .zero
            bulk = gravity
            speed = .zero
            impulse = .zero
            return changed
        }
        let damping = 2.4 + 13.6 * viscosity * viscosity
        speed.x += (44 * dx - damping * speed.x) * dt
        speed.y += (44 * dy - damping * speed.y) * dt
        bulk.x += speed.x * dt
        bulk.y += speed.y * dt
        wake.x += impulse.x * 48 * dt
        wake.y += impulse.y * 48 * dt
        let decay = exp(-(1.6 + 4 * viscosity) * dt)
        impulse.x *= decay
        impulse.y *= decay
        return true
    }
}

nonisolated enum GelMemoGeometry {
    static func outline(_ rect: CGRect, bulk: CGPoint = .zero, map: (CGPoint) -> CGPoint = { $0 }) -> CGPath {
        let r = min(22, rect.width * 0.22, rect.height * 0.22)
        let w = rect.width, h = rect.height
        let centers = [CGPoint(x: w-r, y: r), CGPoint(x: w-r, y: h-r),
                       CGPoint(x: r, y: h-r), CGPoint(x: r, y: r)]
        var points: [CGPoint] = []
        let depth = min(w, h, 185) * 0.16
        func displaced(_ p: CGPoint) -> CGPoint {
            let x = 2 * p.x / max(w, 1) - 1, y = 2 * p.y / max(h, 1) - 1
            return map(CGPoint(x: rect.minX + p.x + depth * bulk.x * (1 - 0.82*y*y) * abs(x),
                               y: rect.minY + p.y + depth * bulk.y * (1 - 0.82*x*x) * abs(y)))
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

    private var mark: GlassMark? {
        var mark = GlassMark(outline: appearance.outline, tint: appearance.tint, strength: appearance.strength)
        mark?.clear = appearance.clear
        return mark
    }

    var body: some View {
        if let mark {
            let frame = mark.frame
            GlassMarks(marks: [mark], frame: frame, placement: placement, surface: .panel, liquid: appearance.optics)
        }
    }
}

final class GelMemoSurface: UIView {
    #if targetEnvironment(simulator) && DEBUG
    private static let simulateTilt = ProcessInfo.processInfo.arguments.contains("-BNGelTiltDemo")
    #endif
    // Keep the native glass host axis-aligned. Apply the body's pose to its
    // contour, while the content layer applies that same pose to text and ink.
    var surfacePose: CGAffineTransform = .identity {
        didSet { if paused && surfacePose != oldValue { render() } }
    }
    private let materialView: UIView
    private var viscosity = 0.5
    private let appearance: LiquidMemoAppearance
    private var paper: CGRect = .zero
    private var pinned = true
    var paused = false { didSet { if oldValue != paused { render() } } }
    private var body: GelMemoBody?
    private var walls: CGRect = .zero
    private var grabStart: CGPoint?
    private var lastGrab: CGPoint?
    var displayPose: ((CGAffineTransform) -> Void)?
    private var last: CFTimeInterval?
    private var flow = MemoLiquidFlow()
    private var finger: CGPoint?
    private var link: CADisplayLink?
    private var drops: [UIView] = []

    init(tint: UIColor, strength: Double, clear: Bool, placement: GlassPlacement?) {
        appearance = LiquidMemoAppearance(tint: tint, strength: strength, clear: clear)
        let content = UIHostingConfiguration { [appearance] in
            LiquidMemoGlass(appearance: appearance, placement: placement)
        }.margins(.all, 0).makeContentView()
        materialView = content
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        content.backgroundColor = .clear
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setMaterial(tint: UIColor, strength: Double, clear: Bool) {
        appearance.tint = tint
        appearance.strength = strength
        appearance.clear = clear
    }

    func stir(at point: CGPoint, pagePoint: CGPoint) {
        if grabStart == nil {
            grabStart = pagePoint
            body?.grab(local: point, target: pagePoint)
        } else {
            body?.moveGrab(to: pagePoint)
        }
        lastGrab = pagePoint
        if let finger {
            flow.push(at: point, by: CGPoint(x: point.x-finger.x, y: point.y-finger.y))
            render()
        }
        finger = point
    }

    func endStir(cancelled: Bool) {
        if !cancelled, let start = grabStart, let end = lastGrab, let finger,
           hypot(end.x - start.x, end.y - start.y) > 38 {
            drop(at: finger.applying(surfacePose), drag: CGPoint(x: end.x-start.x, y: end.y-start.y))
        }
        finger = nil
        grabStart = nil
        lastGrab = nil
        body?.release()
    }

    func containsSurface(_ local: CGPoint) -> Bool { appearance.outline.contains(local) }

    func fit(_ rect: CGRect) {
        guard frame != rect || paper.isEmpty else { return }
        frame = rect
        paper = bounds
        render()
    }

    func configure(frame: CGRect, page: CGRect, pinned: Bool, viscosity: Double) {
        self.viscosity = viscosity
        walls = page
        if !frame.isEmpty, body?.rest != frame || self.pinned != pinned {
            body = GelMemoBody(frame: frame)
        }
        self.pinned = pinned
    }

    func resetShape() {
        if let frame = body?.rest {
            let reset = GelMemoBody(frame: frame)
            body = reset
            displayPose?(reset.pose)
        }
        endStir(cancelled: true)
        flow = MemoLiquidFlow()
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
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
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
        let dt = min(0.05, timestamp - (last ?? timestamp - 1 / 60))
        last = timestamp
        guard !paper.isEmpty, let window, let page = superview?.superview,
              window.bounds.intersects(page.convert(page.bounds, to: window)) else { return }
        var parent = superview
        while let view = parent {
            if view.isHidden { return }
            parent = view.superview
        }
        let reduced = UIAccessibility.isReduceMotionEnabled
        let gravity = AppSettings.shared.glassTilt && !reduced ? MotionParallax.shared.glassGravity : .zero
        #if targetEnvironment(simulator) && DEBUG
        if Self.simulateTilt {
            advance(gravity: CGPoint(x: 0.86, y: 0.52), dt: dt)
            return
        }
        #endif
        advance(gravity: gravity, dt: dt)
    }

    func advance(gravity: CGPoint, dt: CGFloat) {
        var changed = flow.advance(toward: gravity, dt: dt, viscosity: viscosity)
        if !UIAccessibility.isReduceMotionEnabled, !paused, let old = body?.points {
            body?.advance(gravity: gravity, pinned: pinned, bounds: walls, dt: dt, viscosity: viscosity)
            if let body, body.points != old {
                displayPose?(body.pose)
                changed = true
            }
        }
        if changed { render() }
    }

    private func render() {
        let bulk = UIAccessibility.isReduceMotionEnabled ? CGPoint.zero : flow.bulk
        let rect = CGRect(origin: .zero, size: paper.size)
        let moving = !paused && !UIAccessibility.isReduceMotionEnabled
        let local = GelMemoGeometry.outline(rect, bulk: bulk) { [body, walls] point in
            let deformed = moving && !walls.isEmpty ? body?.surfacePoint(point, in: walls) ?? point : point
            return deformed.applying(surfacePose)
        }
        appearance.optics = LiquidMemoOptics(size: rect.size, bulk: bulk, wake: flow.wake, impulse: flow.impulse, surfaceToMemo: surfacePose.inverted())
        // The glass host occupies the actual contour in the same local coordinates
        // as text and Pencil ink. UIKit moves their common parent exactly once.
        materialView.frame = local.boundingBoxOfPath.insetBy(dx: -1, dy: -1).integral
        appearance.outline = local
    }

    private func drop(at origin: CGPoint, drag: CGPoint) {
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
        let gravity = AppSettings.shared.glassTilt ? MotionParallax.shared.glassGravity : .zero
        let drift = CGPoint(x: drag.x * 0.22, y: drag.y * 0.22)
        let fallOffset = CGPoint(x: gravity.x * 140, y: gravity.y * 140)
        path.addQuadCurve(to: CGPoint(x: origin.x + drift.x + fallOffset.x, y: origin.y + drift.y + fallOffset.y),
                          control: CGPoint(x: origin.x + drift.x, y: origin.y + drift.y))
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
