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
    /// 붙어 있는 변: 0 위, 1 오른쪽, 2 아래, 3 왼쪽. 기울기에 따라 위쪽(중력 반대) 변으로 옮겨 감
    private(set) var hingeEdge = 0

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

    /// 붙어 있는 변의 가운데 (페이지 좌표)
    var hingeAnchor: Vector {
        switch hingeEdge {
        case 1: Vector(rest.maxX, rest.midY)
        case 2: Vector(rest.midX, rest.maxY)
        case 3: Vector(rest.minX, rest.midY)
        default: Vector(rest.midX, rest.minY)
        }
    }

    /// 중력 반대쪽 변을 고름. 대각선 근처에서 왔다 갔다 하지 않게 여유를 둠. 평평하면 그대로
    private mutating func chooseHinge(for gravity: CGPoint) {
        let gx = Double(gravity.x), gy = Double(gravity.y)
        guard hypot(gx, gy) > 0.25 else { return }
        let horizontal = hingeEdge == 1 || hingeEdge == 3
        let sideways = horizontal ? abs(gx) * 1.25 > abs(gy) : abs(gx) > abs(gy) * 1.25
        hingeEdge = sideways ? (gx > 0 ? 3 : 1) : (gy > 0 ? 0 : 2)
    }

    mutating func advance(gravity: CGPoint, pinned: Bool, bounds: CGRect, dt: Double, viscosity: Double = 0.5) {
        guard dt > 0, !bounds.isEmpty else { return }
        if pinned { chooseHinge(for: gravity) }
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
                // 위쪽(중력 반대쪽) 변 가운데 한 점에 매달림. 돌아갈 수는 있음
                let (a, b) = (hingeEdge, (hingeEdge + 1) % 4)
                var offset = hingeAnchor - (points[a] + points[b]) / 2
                let speed = (velocities[a] + velocities[b]) / 2
                // 붙는 변이 바뀌면 순간이동하지 않고 빠르게 끌려가 붙음 (초당 최대 900pt)
                let distance = simd_length(offset), reach = 900 * h
                let grip = distance > reach ? reach / distance : 1
                offset *= grip
                for i in [a, b] {
                    points[i] += offset
                    velocities[i] -= speed * grip
                }
            }
        }
    }
}
