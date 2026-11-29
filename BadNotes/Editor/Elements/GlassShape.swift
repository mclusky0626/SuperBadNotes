import SwiftUI
import UIKit

/// 윤곽은 자체 프레임의 좌표로 보관하고, 프레임 위치로 페이지 위에 배치한다.
struct GlassMark {
    let path: CGPath
    var frame: CGRect
    let tint: Color
    let strength: Double
    var clear = true

    init?(outline: CGPath, tint: UIColor, strength: Double) {
        let box = outline.boundingBoxOfPath
        guard !box.isNull, !box.isEmpty else { return nil }
        frame = box.insetBy(dx: -1, dy: -1).integral
        var local = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
        guard let path = outline.copy(using: &local) else { return nil }
        self.path = path
        self.tint = Color(uiColor: tint)
        self.strength = strength
    }

    init?(stroke s: SampledStroke) {
        guard let strength = s.glassStrength, var outline = s.glassOutline else { return nil }
        if s.maskSpace == .path, let mask = s.mask { outline = outline.intersection(mask) }
        var transform = s.transform
        guard var placed = outline.copy(using: &transform) else { return nil }
        if s.maskSpace == .drawing, let mask = s.mask { placed = placed.intersection(mask) }
        self.init(outline: placed, tint: UIColor(cgColor: s.color), strength: Double(strength))
    }
}

private struct PathShape: Shape {
    let outline: CGPath
    func path(in rect: CGRect) -> Path { Path(outline) }
}

struct LiquidMemoOptics {
    var size: CGSize = .zero
    var bulk: CGPoint = .zero
    var wake: CGPoint = .zero
    var impulse: CGPoint = .zero
    var surfaceToMemo: CGAffineTransform = .identity
}

struct GlassMarks: View {
    let marks: [GlassMark]
    let frame: CGRect

    var placement: GlassPlacement? = nil
    var surface: GlassSurface = .pen
    var previewBackdrop: UIImage? = nil
    var liquid: LiquidMemoOptics? = nil
    @State private var backdrop: UIImage?
    @State private var backdropRect: CGRect?

    private struct Capture: Equatable {
        var rect: CGRect
        var content: Int
        var ink: Int
        var enabled: Bool
    }

    var body: some View {
        let tuning = GlassPreferences.shared[surface]
        let origin = placement?.owner == nil ? CGPoint.zero : placement?.rect.origin ?? .zero
        let margin: CGFloat = liquid == nil ? 32 : 145
        let region = placement.map { $0.owner == nil ? $0.scene.bounds : $0.rect.insetBy(dx: -margin, dy: -margin) } ?? frame
        let pose = placement?.liquidPose ?? CGAffineTransform(translationX: origin.x, y: origin.y)
        // Reuse a stationary page capture during travel within the same area.
        let sampleRegion: CGRect
        if let liquid, placement != nil {
            let center = CGPoint(x: liquid.size.width / 2, y: liquid.size.height / 2).applying(pose)
            let radius = ceil(hypot(liquid.size.width, liquid.size.height) / 128) * 80 + 256
            sampleRegion = CGRect(x: (center.x / 256).rounded() * 256 - radius,
                                  y: (center.y / 256).rounded() * 256 - radius, width: 2 * radius, height: 2 * radius)
        } else { sampleRegion = region }
        let capture = Capture(rect: sampleRegion, content: placement?.scene.contentRevision ?? 0,
                              ink: surface == .pen ? placement?.scene.inkRevision ?? 0 : 0,
                              enabled: tuning.dispersion > 0 || tuning.bend > 0)
        return GlassEffectContainer(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(marks.indices, id: \.self) { index in
                    let mark = marks[index]
                    let shape = PathShape(outline: mark.path)
                    let material = (mark.clear ? Glass.clear : Glass.regular).tint(mark.tint.opacity(mark.strength))
                    ZStack {
                        Color.clear.glassEffect(material, in: shape)
                        if let backdrop = previewBackdrop ?? backdrop, capture.enabled, liquid == nil || backdropRect == sampleRegion {
                            let radius: CGFloat = surface == .panel ? 11 : min(6, max(1.5, mark.frame.height / 8))
                            if let liquid {
                                shape.fill(.white).layerEffect(ShaderLibrary.memoLiquid(
                                    .image(Image(uiImage: backdrop)),
                                    .float4(Float(pose.tx - sampleRegion.minX), Float(pose.ty - sampleRegion.minY),
                                            Float(sampleRegion.width), Float(sampleRegion.height)),
                                    .float4(Float(mark.frame.minX), Float(mark.frame.minY),
                                            Float(liquid.size.width), Float(liquid.size.height)),
                                    .float4(Float(pose.a), Float(pose.b), Float(pose.c), Float(pose.d)),
                                    .float4(Float(liquid.surfaceToMemo.a), Float(liquid.surfaceToMemo.b),
                                            Float(liquid.surfaceToMemo.c), Float(liquid.surfaceToMemo.d)),
                                    .float2(Float(liquid.surfaceToMemo.tx), Float(liquid.surfaceToMemo.ty)),
                                    .float2(Float(liquid.bulk.x), Float(liquid.bulk.y)),
                                    .float4(Float(liquid.wake.x), Float(liquid.wake.y),
                                            Float(liquid.impulse.x), Float(liquid.impulse.y)),
                                    .float(Float(tuning.bend)), .float(Float(tuning.dispersion))
                                ), maxSampleOffset: .zero)
                            } else {
                                shape.fill(.white).layerEffect(ShaderLibrary.glassRim(
                                    .image(Image(uiImage: backdrop)),
                                    .float4(Float(mark.frame.minX + origin.x - region.minX),
                                            Float(mark.frame.minY + origin.y - region.minY),
                                            Float(region.width), Float(region.height)),
                                    .float2(Float(mark.frame.width), Float(mark.frame.height)),
                                    .float(Float(tuning.dispersion)), .float(Float(tuning.bend)), .float(Float(radius))
                                ), maxSampleOffset: CGSize(width: radius, height: radius))
                            }
                        }
                        if surface == .glyph {
                            shape.fill(mark.tint.opacity(0.12 + 0.18 * mark.strength))
                            shape.stroke(mark.tint.opacity(0.42), lineWidth: 0.45)
                        }
                    }
                    .frame(width: mark.frame.width, height: mark.frame.height)
                    .offset(x: mark.frame.minX - frame.minX, y: mark.frame.minY - frame.minY)
                }
            }
        }
        .overlay {
            if liquid == nil {
                GlassTiltReflection(shape: PathShape(outline: highlightOutline), surface: surface)
            }
        }
        .task(id: capture) {
            guard let placement, capture.enabled else { backdrop = nil; return }
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let image = await placement.scene.capture(sampleRegion, owner: placement.owner, glyph: surface == .glyph)
            if !Task.isCancelled { backdropRect = sampleRegion; backdrop = image }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var highlightOutline: CGPath {
        let result = CGMutablePath()
        for mark in marks {
            result.addPath(mark.path, transform: CGAffineTransform(translationX: mark.frame.minX - frame.minX,
                                                                    y: mark.frame.minY - frame.minY))
        }
        return result
    }

}

private struct GlassTiltReflection: View {
    let shape: PathShape
    let surface: GlassSurface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if AppSettings.shared.glassTilt, !reduceMotion {
            let offset = MotionParallax.shared.glassOffset
            let horizontal = min(1, max(-1, offset.width / 24))
            let vertical = min(1, max(-1, offset.height / 24))
            let glare = LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.06), .clear],
                                       startPoint: UnitPoint(x: 0.22 + horizontal * 0.34, y: 0.05 + vertical * 0.34),
                                       endPoint: UnitPoint(x: 0.6 + horizontal * 0.3, y: 0.55 + vertical * 0.3))
            shape.fill(glare).opacity(surface == .panel ? 0.65 : 0.38)
        }
    }
}

final class GlassShapeHost: UIView {
    private let content: UIView & UIContentView

    private let placement: GlassPlacement?
    private let surface: GlassSurface

    init(marks: [GlassMark], placement: GlassPlacement? = nil, surface: GlassSurface = .pen) {
        self.placement = placement
        self.surface = surface
        let frame = marks.reduce(CGRect.null) { $0.union($1.frame) }
        content = Self.configuration(marks, frame: frame, placement: placement, surface: surface).makeContentView()
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        content.backgroundColor = .clear
        content.frame = bounds
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ marks: [GlassMark]) {
        frame = marks.reduce(CGRect.null) { $0.union($1.frame) }
        content.configuration = Self.configuration(marks, frame: frame, placement: placement, surface: surface)
    }

    private static func configuration(_ marks: [GlassMark], frame: CGRect, placement: GlassPlacement?, surface: GlassSurface) -> some UIContentConfiguration {
        UIHostingConfiguration { GlassMarks(marks: marks, frame: frame, placement: placement, surface: surface) }
            .margins(.all, 0)
    }
}
