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
    /// 마지막 advance 동안 벽에 부딪힌 가장 센 속도 (pt/s)와 그 자리. 펜슬 진동에 씀
    private(set) var impact: (speed: Double, at: Vector) = (0, .zero)

    init(frame: CGRect) {
        rest = frame
        let corners = [Vector(frame.minX, frame.minY), Vector(frame.maxX, frame.minY),
                       Vector(frame.maxX, frame.maxY), Vector(frame.minX, frame.maxY)]
        points = corners
        lengths = Self.pairs.map { simd_distance(corners[$0.0], corners[$0.1]) }
    }

    var center: Vector { points.reduce(.zero, +) / 4 }
    /// 메모지 전체가 움직이는 속도 (pt/s)
    var centerVelocity: Vector { velocities.reduce(.zero, +) / 4 }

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

    /// 지금 차지한 영역 (페이지 좌표)
    var bounds: CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// 다른 젤 메모지와 겹친 만큼(최소 이동 벡터) 밀려남. 상대도 같은 일을 하니 각자 절반씩.
    /// 그쪽으로 가던 속도는 튕겨 나오고, 부딪힌 속도는 impact에 기록
    mutating func push(by shift: Vector) {
        let length = simd_length(shift)
        guard length > 0.01 else { return }
        let normal = shift / length
        for i in points.indices {
            points[i] += shift
            let into = simd_dot(velocities[i], normal)
            if into < 0 {
                if -into > impact.speed { impact = (-into, points[i]) }
                velocities[i] -= normal * into * 1.25
            }
        }
    }

    /// 합쳐질 때 등: 모든 점을 바깥으로 살짝 튕겨 출렁이게
    mutating func wobble(_ strength: Double) {
        let middle = center
        for i in points.indices {
            let out = points[i] - middle
            let length = max(1, simd_length(out))
            velocities[i] += out / length * strength
        }
    }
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
        impact = (0, .zero)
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
                        if abs(velocities[i][axis]) > impact.speed { impact = (abs(velocities[i][axis]), points[i]) }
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

/// 볼록 다각형끼리 부딪히기 (분리축 정리)
nonisolated enum ConvexHull {
    typealias Vector = SIMD2<Double>

    /// 점들의 볼록 껍질 (반시계, 모노톤 체인)
    static func hull(_ input: [CGPoint]) -> [Vector] {
        let raw: [Vector] = input.map { Vector(Double($0.x), Double($0.y)) }
        let points = raw.sorted { (a: Vector, b: Vector) -> Bool in
            if a.x == b.x { return a.y < b.y }
            return a.x < b.x
        }
        guard points.count > 2 else { return points }
        func cross(_ o: Vector, _ a: Vector, _ b: Vector) -> Double {
            let u: Vector = a - o, v: Vector = b - o
            return u.x * v.y - u.y * v.x
        }
        var lower: [Vector] = [], upper: [Vector] = []
        for p in points {
            while lower.count >= 2, cross(lower[lower.count-2], lower[lower.count-1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        for p in points.reversed() {
            while upper.count >= 2, cross(upper[upper.count-2], upper[upper.count-1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }

    /// a를 b 밖으로 빼내는 가장 짧은 이동. 안 겹치면 nil
    static func separation(_ a: [Vector], from b: [Vector]) -> Vector? {
        guard a.count >= 3, b.count >= 3 else { return nil }
        var best = Double.greatestFiniteMagnitude
        var axis = Vector.zero
        for polygon in [a, b] {
            for i in polygon.indices {
                let edge = polygon[(i + 1) % polygon.count] - polygon[i]
                guard simd_length(edge) > 1e-6 else { continue }
                let n = simd_normalize(Vector(-edge.y, edge.x))
                let pa: [Double] = a.map { simd_dot($0, n) }
                let pb: [Double] = b.map { simd_dot($0, n) }
                let overlap: Double = min(pa.max()!, pb.max()!) - max(pa.min()!, pb.min()!)
                if overlap <= 0 { return nil }
                if overlap < best { best = overlap; axis = n }
            }
        }
        let ca: Vector = a.reduce(Vector.zero, +) / Double(a.count)
        let cb: Vector = b.reduce(Vector.zero, +) / Double(b.count)
        if simd_dot(ca - cb, axis) < 0 { axis = -axis }
        return axis * best
    }
}
