//
//  ShapeRecognizer.swift
//  BadNotes
//
//  도형 자동 보정: 손으로 그린 획이 어떤 도형인지 알아보고 반듯한 모양의 점들을 돌려줌.
//  곧은 선(0·45·90° 근처면 맞춤), 원·타원, 삼각형, 네모(직각으로), 다각형, 꺾은선.
//

import CoreGraphics

nonisolated enum ShapeRecognizer {
    enum Shape: Equatable {
        case line(CGPoint, CGPoint)
        case ellipse(center: CGPoint, rx: CGFloat, ry: CGFloat)
        case polygon([CGPoint])
        case polyline([CGPoint])

        var name: String {
            switch self {
            case .line: "선"
            case .ellipse(_, let rx, let ry): abs(rx - ry) < 0.5 ? "원" : "타원"
            case .polygon(let p): p.count == 3 ? "삼각형" : (p.count == 4 ? "네모" : "다각형")
            case .polyline: "꺾은선"
            }
        }

        /// 2pt 간격으로 늘어놓은 점 (닫힌 도형은 처음 점으로 돌아옴)
        func points(spacing: CGFloat = 2) -> [CGPoint] {
            switch self {
            case .line(let a, let b): return resample([a, b], spacing: spacing)
            case .polyline(let p): return resample(p, spacing: spacing)
            case .polygon(let p): return resample(p + [p[0]], spacing: spacing)
            case .ellipse(let c, let rx, let ry):
                let steps = max(24, Int(2 * .pi * max(rx, ry) / spacing))
                // 위에서 시작해 한 바퀴 + 살짝 겹쳐서 이음매가 안 보이게
                return (0...steps + 2).map { i in
                    let t = -CGFloat.pi / 2 + 2 * .pi * CGFloat(i) / CGFloat(steps)
                    return CGPoint(x: c.x + rx * cos(t), y: c.y + ry * sin(t))
                }
            }
        }
    }

    static func recognize(_ input: [CGPoint]) -> Shape? {
        let points = dedupe(input)
        guard points.count >= 4 else { return nil }
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let diagonal = hypot(box.width, box.height)
        guard diagonal >= 24 else { return nil }
        let first = points[0], last = points[points.count - 1]
        let length = pathLength(points)

        // 곧은 선 (손떨림으로 길이가 부풀지 않게 살짝 다듬은 길이로 봄)
        let chord = distance(first, last)
        let smoothLength = pathLength(simplify(points, epsilon: 3))
        if chord >= 24, smoothLength <= chord * 1.1,
           points.map({ distanceToSegment($0, first, last) }).max()! <= max(4, chord * 0.06) {
            return .line(first, snapAngle(from: first, to: last))
        }

        let closed = distance(first, last) <= max(18, diagonal * 0.22) && length > diagonal * 1.6
        if closed {
            // 원·타원: 상자 가운데를 중심으로 반지름이 고른지
            let c = CGPoint(x: box.midX, y: box.midY)
            let rx = box.width / 2, ry = box.height / 2
            guard rx > 4, ry > 4 else { return nil }
            let ellipseError = points.reduce(0) { sum, p in
                let u = (p.x - c.x) / rx, v = (p.y - c.y) / ry
                return sum + abs(sqrt(u * u + v * v) - 1)
            } / CGFloat(points.count)
            var corners = simplify(points + [first], epsilon: diagonal * 0.07)
            if corners.count > 1, distance(corners[0], corners[corners.count - 1]) < diagonal * 0.1 { corners.removeLast() }
            corners = mergeClose(corners, minimum: diagonal * 0.12)
            let polygonError = points.map { distanceToPolygon($0, corners) }.reduce(0, +) / CGFloat(points.count) / diagonal

            if ellipseError < 0.085, corners.count >= 5 || polygonError > 0.03 {
                if abs(rx - ry) / max(rx, ry) < 0.14 {
                    let r = (rx + ry) / 2
                    return .ellipse(center: c, rx: r, ry: r)
                }
                return .ellipse(center: c, rx: rx, ry: ry)
            }
            guard polygonError < 0.04 else { return nil }
            switch corners.count {
            case 3: return .polygon(corners)
            case 4: return .polygon(squared(corners))
            case 5...8: return .polygon(corners)
            default: return nil
            }
        }

        // 꺾은선 (화살표 등): 몇 개의 곧은 토막으로 잘 설명되면
        let turns = simplify(points, epsilon: diagonal * 0.06)
        guard (3...6).contains(turns.count) else { return nil }
        let error = points.map { distanceToPolyline($0, turns) }.reduce(0, +) / CGFloat(points.count) / diagonal
        return error < 0.03 ? .polyline(turns) : nil
    }

    // MARK: 다듬기

    /// 네 꼭짓점 → 직사각형. 첫 변 방향을 축으로, 가로·세로 거의 수평·수직이면 딱 맞춤
    static func squared(_ q: [CGPoint]) -> [CGPoint] {
        let c = CGPoint(x: q.map(\.x).reduce(0, +) / 4, y: q.map(\.y).reduce(0, +) / 4)
        var angle = atan2(q[1].y - q[0].y, q[1].x - q[0].x)
        let quarter = CGFloat.pi / 2
        let snapped = (angle / quarter).rounded() * quarter
        if abs(angle - snapped) < 8 * .pi / 180 { angle = snapped }
        let ux = CGPoint(x: cos(angle), y: sin(angle)), uy = CGPoint(x: -sin(angle), y: cos(angle))
        let us = q.map { ($0.x - c.x) * ux.x + ($0.y - c.y) * ux.y }
        let vs = q.map { ($0.x - c.x) * uy.x + ($0.y - c.y) * uy.y }
        let hw = (us.map(abs).reduce(0, +)) / 4, hh = (vs.map(abs).reduce(0, +)) / 4
        return [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { u, v in
            CGPoint(x: c.x + u * ux.x + v * uy.x, y: c.y + u * ux.y + v * uy.y)
        }
    }

    /// 0·45·90° 근처면 그 각도로
    static func snapAngle(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let angle = atan2(b.y - a.y, b.x - a.x), length = distance(a, b)
        let step = CGFloat.pi / 4
        let snapped = (angle / step).rounded() * step
        guard abs(angle - snapped) < 4 * .pi / 180 else { return b }
        return CGPoint(x: a.x + cos(snapped) * length, y: a.y + sin(snapped) * length)
    }

    // MARK: 기하

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    static func pathLength(_ p: [CGPoint]) -> CGFloat {
        zip(p, p.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return distance(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return distance(p, CGPoint(x: a.x + dx * t, y: a.y + dy * t))
    }

    static func distanceToPolyline(_ p: CGPoint, _ line: [CGPoint]) -> CGFloat {
        zip(line, line.dropFirst()).map { distanceToSegment(p, $0.0, $0.1) }.min() ?? .greatestFiniteMagnitude
    }

    static func distanceToPolygon(_ p: CGPoint, _ polygon: [CGPoint]) -> CGFloat {
        guard polygon.count >= 2 else { return .greatestFiniteMagnitude }
        return distanceToPolyline(p, polygon + [polygon[0]])
    }

    /// 더글러스-포이커 단순화
    static func simplify(_ p: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var index = 0, farthest: CGFloat = 0
        for i in 1..<(p.count - 1) {
            let d = distanceToSegment(p[i], p[0], p[p.count - 1])
            if d > farthest { farthest = d; index = i }
        }
        // 닫힌 획은 처음과 끝이 거의 같아서 가장 먼 점을 기준으로 나눔
        if distance(p[0], p[p.count - 1]) < epsilon {
            var far = 0, best: CGFloat = 0
            for i in p.indices where distance(p[0], p[i]) > best { best = distance(p[0], p[i]); far = i }
            guard far > 0, far < p.count - 1 else { return [p[0], p[p.count - 1]] }
            let a = simplify(Array(p[...far]), epsilon: epsilon), b = simplify(Array(p[far...]), epsilon: epsilon)
            return a.dropLast() + b
        }
        guard farthest > epsilon else { return [p[0], p[p.count - 1]] }
        let a = simplify(Array(p[...index]), epsilon: epsilon), b = simplify(Array(p[index...]), epsilon: epsilon)
        return a.dropLast() + b
    }

    private static func mergeClose(_ p: [CGPoint], minimum: CGFloat) -> [CGPoint] {
        var result: [CGPoint] = []
        for point in p where result.last.map({ distance($0, point) >= minimum }) ?? true { result.append(point) }
        if result.count > 2, distance(result[0], result[result.count - 1]) < minimum { result.removeLast() }
        return result
    }

    private static func dedupe(_ p: [CGPoint]) -> [CGPoint] {
        var result: [CGPoint] = []
        for point in p where result.last.map({ distance($0, point) > 0.5 }) ?? true { result.append(point) }
        return result
    }

    private static func resample(_ p: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard let start = p.first else { return [] }
        var result = [start]
        for (a, b) in zip(p, p.dropFirst()) {
            let n = max(1, Int(distance(a, b) / spacing))
            for i in 1...n {
                let t = CGFloat(i) / CGFloat(n)
                result.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return result
    }
}
