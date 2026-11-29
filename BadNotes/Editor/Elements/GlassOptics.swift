import SwiftUI

enum GlassSurface: String, CaseIterable, Identifiable {
    case pen, panel, glyph
    var id: Self { self }
    var title: String {
        switch self { case .pen: "유리펜"; case .panel: "메모지·상자"; case .glyph: "글자" }
    }
}

struct GlassTuning: Codable, Equatable {
    var dispersion = 0.25
    var bend = 0.45
}

@Observable final class GlassPreferences {
    static let shared = GlassPreferences()
    private let key = "glassSurfaceOptics"
    private var profiles: [String: GlassTuning]
    init() {
        profiles = UserDefaults.standard.data(forKey: key).flatMap {
            try? JSONDecoder().decode([String: GlassTuning].self, from: $0)
        } ?? [:]
    }
    subscript(_ surface: GlassSurface) -> GlassTuning {
        get { profiles[surface.rawValue] ?? GlassTuning() }
        set {
            profiles[surface.rawValue] = newValue
            UserDefaults.standard.set(try? JSONEncoder().encode(profiles), forKey: key)
        }
    }
}

struct GlassOpticsSettings: View {
    @State private var surface = GlassSurface.pen
    let preferences = GlassPreferences.shared

    var body: some View {
        Form {
            Picker("적용 대상", selection: $surface) {
                ForEach(GlassSurface.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            Section {
                OpticalPreview(surface: surface)
                control("색수차", \.dispersion)
                control("가장자리 굴절", \.bend)
                Button("기본값 복원") { preferences[surface] = GlassTuning() }
            } footer: {
                Text("색수차를 높이면 경계에서 배경의 빨강과 파랑이 갈라져요. 굴절을 높이면 가장자리 너머의 배경이 더 많이 휘어 보여요.")
            }
        }.navigationTitle("Liquid Glass")
    }

    private func control(_ title: String, _ key: WritableKeyPath<GlassTuning, Double>) -> some View {
        let binding = Binding(get: { preferences[surface][keyPath: key] },
                              set: { preferences[surface][keyPath: key] = $0 })
        return VStack {
            LabeledContent(title, value: binding.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: binding, in: 0...1, step: 0.01).accessibilityLabel(title)
        }
    }
}

private struct OpticalPreview: View {
    let surface: GlassSurface
    static let frame = CGRect(x: 0, y: 0, width: 240, height: 90)
    static let paper = UIGraphicsImageRenderer(size: frame.size).image { renderer in
        for (i, color) in [UIColor.systemTeal, .systemYellow, .systemPink].enumerated() {
            color.setFill()
            renderer.fill(CGRect(x: i * 80, y: 0, width: 80, height: 90))
        }
        UIColor.black.withAlphaComponent(0.55).setFill()
        for x in stride(from: 0, to: 240, by: 10) { renderer.fill(CGRect(x: x, y: 0, width: 1, height: 90)) }
        for y in stride(from: 0, to: 90, by: 10) { renderer.fill(CGRect(x: 0, y: y, width: 240, height: 1)) }
    }

    private var path: CGPath {
        switch surface {
        case .panel:
            return UIBezierPath(roundedRect: Self.frame.insetBy(dx: 30, dy: 12), cornerRadius: 15).cgPath
        case .glyph:
            return GlyphOutline.path(text: "유리 Aa", attributes: [.font: UIFont.boldSystemFont(ofSize: 49)],
                                     in: Self.frame.insetBy(dx: 40, dy: 13))
        case .pen:
            let line = UIBezierPath()
            line.move(to: CGPoint(x: 22, y: 55))
            line.addCurve(to: CGPoint(x: 218, y: 35), controlPoint1: CGPoint(x: 110, y: -25),
                          controlPoint2: CGPoint(x: 130, y: 112))
            return GlassInk.outline(centerline: line.cgPath, width: 18)
        }
    }

    var body: some View {
        ZStack {
            Image(uiImage: Self.paper)
            if let mark = GlassMark(outline: path, tint: .systemBlue, strength: 0.28) {
                GlassMarks(marks: [mark], frame: Self.frame, surface: surface, previewBackdrop: Self.paper)
            }
        }.frame(maxWidth: .infinity).accessibilityHidden(true)
    }
}

/// Immutable inputs captured before rendering off the main thread.
nonisolated struct GlassSceneItem: @unchecked Sendable {
    let element: PageElement
    let picture: CGImage?
}

@Observable final class GlassScene {
    let bounds: CGRect
    let paper: any TileRenderer
    let ink: InkTileRenderer
    var items: [GlassSceneItem] = []
    var contentRevision = 0
    var inkRevision = 0

    init(bounds: CGRect, paper: any TileRenderer, ink: InkTileRenderer) {
        self.bounds = bounds
        self.paper = paper
        self.ink = ink
    }

    func capture(_ rect: CGRect, owner: UUID?, glyph: Bool) async -> UIImage? {
        let items = items, paper = paper, ink = ink
        guard rect.width > 0, rect.height > 0 else { return nil }
        return await withTaskGroup(of: UIImage?.self) { group in
            group.addTask(priority: .utility) {
                guard !Task.isCancelled else { return nil }
                let format = UIGraphicsImageRendererFormat()
                format.scale = min(2, 1440 / max(rect.width, rect.height))
                format.opaque = true
                format.preferredRange = .standard
                return UIGraphicsImageRenderer(size: rect.size, format: format).image { renderer in
                    let cg = renderer.cgContext
                    cg.translateBy(x: -rect.minX, y: -rect.minY)
                    paper.drawTile(in: cg)
                    for item in items {
                        guard !Task.isCancelled else { return }
                        let e = item.element
                        if e.id == owner {
                            if glyph { ElementRenderer.drawBackground(e, in: cg, rect: e.frame, live: false) }
                            break
                        }
                        guard e.frame.intersects(rect) else { continue }
                        ElementRenderer.drawBackground(e, in: cg, rect: e.frame, live: false)
                        ElementRenderer.drawContent(e, image: item.picture, in: cg, rect: e.frame, forPDF: true)
                    }
                    if owner == nil, !Task.isCancelled { ink.draw(in: cg, record: false) }
                }
            }
            return await group.next() ?? nil
        }
    }
}

@Observable final class GlassPlacement {
    let scene: GlassScene
    var liquidPose: CGAffineTransform?
    let owner: UUID?
    var rect: CGRect
    init(_ scene: GlassScene, owner: UUID? = nil, rect: CGRect) {
        self.scene = scene
        self.owner = owner
        self.rect = rect
    }
}
