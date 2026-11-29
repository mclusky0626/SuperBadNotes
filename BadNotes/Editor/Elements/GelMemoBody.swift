import CoreGraphics
import simd

/// Four masses joined along the sides and diagonals. Area pressure makes the
/// body spread sideways when the leading edge stops and the trailing edge lands.
nonisolated struct GelMemoBody {
    typealias Vector = SIMD2<Double>
    let rest: CGRect
    private(set) var points: [Vector]
    private var velocities = Array(repeating: Vector.zero, count: 4)
    private let lengths: [Double]
    private static let pairs = [(0, 1), (1, 2), (2, 3), (3, 0), (0, 2), (1, 3)]
    private var held: (weights: [Double], target: Vector)?

    init(frame: CGRect) {
        rest = frame
        let corners = [Vector(frame.minX, frame.minY), Vector(frame.maxX, frame.minY),
                       Vector(frame.maxX, frame.maxY), Vector(frame.minX, frame.maxY)]
        points = corners
        lengths = Self.pairs.map { simd_distance(corners[$0.0], corners[$0.1]) }
    }

    var center: Vector { points.reduce(.zero, +) / 4 }

    /// Maps memo-local coordinates to page coordinates, including the common
    /// stretch, shear and rotation of all four masses. Ink uses the same map.
    var pose: CGAffineTransform {
        let x = ((points[1] - points[0]) + (points[2] - points[3])) / (2 * rest.width)
        let y = ((points[3] - points[0]) + (points[2] - points[1])) / (2 * rest.height)
        let origin = center - x * rest.width / 2 - y * rest.height / 2
        return CGAffineTransform(a: x.x, b: x.y, c: y.x, d: y.y, tx: origin.x, ty: origin.y)
    }

    /// Preserve local corner compression beyond the overall affine pose.
    func surfacePoint(_ point: CGPoint, in walls: CGRect) -> CGPoint {
        let x = point.x / rest.width, y = point.y / rest.height
        let upper = points[0] + x * (points[1] - points[0])
        let lower = points[3] + x * (points[2] - points[3])
        let position = upper + y * (lower - upper)
        let clipped = CGPoint(x: min(walls.maxX, max(walls.minX, position.x)),
                              y: min(walls.maxY, max(walls.minY, position.y)))
        return clipped.applying(pose.inverted())
    }

    mutating func grab(local: CGPoint, target: CGPoint) {
        let x = min(1, max(0, local.x / rest.width))
        let y = min(1, max(0, local.y / rest.height))
        held = ([(1-x)*(1-y), x*(1-y), x*y, (1-x)*y], Vector(target.x, target.y))
    }

    mutating func moveGrab(to point: CGPoint) { held?.target = Vector(point.x, point.y) }
    mutating func release() { held = nil }

    mutating func advance(gravity: CGPoint, pinned: Bool, bounds: CGRect, dt: Double, viscosity: Double = 0.5) {
        guard dt > 0, !bounds.isEmpty else { return }
        let duration = min(dt, 1.0 / 20)
        let steps = Int(ceil(duration * 180))
        let h = duration / Double(steps)
        let internalDrag = 2 + 24 * viscosity * viscosity
        let resistance = 0.3 + 4 * viscosity * viscosity
        for _ in 0..<steps {
            var forces = Array(repeating: Vector(gravity.x, gravity.y) * 980, count: 4)
            for (index, pair) in Self.pairs.enumerated() {
                let (a, b) = pair
                let delta = points[b] - points[a]
                let length = max(0.001, simd_length(delta))
                let normal = delta / length
                let speed = simd_dot(velocities[b] - velocities[a], normal)
                let force = normal * (330 * (length - lengths[index]) + internalDrag * speed)
                forces[a] += force
                forces[b] -= force
            }
            let diagonal = points[2] - points[0], cross = points[3] - points[1]
            let area = (diagonal.x * cross.y - diagonal.y * cross.x) / 2
            let aspect = max(rest.width, rest.height) / min(rest.width, rest.height)
            let pressure = (280 / max(1, aspect / 3)) * (1 - area / (rest.width * rest.height))
            for i in points.indices {
                let tangent = points[(i + 1) % 4] - points[(i + 3) % 4]
                forces[i] += Vector(tangent.y, -tangent.x) * pressure / 2
            }
            if let held {
                var position = Vector.zero, speed = Vector.zero
                for i in points.indices {
                    position += points[i] * held.weights[i]
                    speed += velocities[i] * held.weights[i]
                }
                let error = held.target - position
                let force = error * min(1, 100 / max(1, simd_length(error))) * 570 - speed * 20
                for i in points.indices { forces[i] += force * held.weights[i] }
            }
            for i in points.indices {
                velocities[i] += (forces[i] - resistance * velocities[i]) * h
                points[i] += velocities[i] * h
                for axis in 0..<2 {
                    let low = axis == 0 ? bounds.minX : bounds.minY
                    let high = axis == 0 ? bounds.maxX : bounds.maxY
                    let clamped = min(high, max(low, points[i][axis]))
                    if clamped != points[i][axis] {
                        points[i][axis] = clamped
                        velocities[i][axis] *= -0.16
                        velocities[i][1-axis] *= 0.98
                    }
                }
            }
            if pinned {
                // A single hinge at the middle of the top edge permits rotation.
                let anchor = Vector(rest.midX, rest.minY)
                let offset = anchor - (points[0] + points[1]) / 2
                let speed = (velocities[0] + velocities[1]) / 2
                for i in 0...1 {
                    points[i] += offset
                    velocities[i] -= speed
                }
            }
        }
    }
}
