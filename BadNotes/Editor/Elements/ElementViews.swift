//
//  ElementViews.swift
//  BadNotes
//
//  페이지 위 요소(텍스트 상자·유리 메모지·사진)를 화면에 그리는 뷰.
//  - 유리 바탕: 진짜 Liquid Glass (UIGlassEffect). 종이 줄·PDF 글자가 유리 너머로 굴절돼 보임
//  - 글자·사진·색 바탕: 타일 레이어(CATiledLayer) → 확대해도 PDF처럼 선명
//  - 글자를 고치는 동안만 그 자리에 UITextView를 올림
//  좌표 = 페이지 캔버스 좌표 (PageView 안)
//

import SwiftUI
import UIKit
import PencilKit

/// 요소 하나의 글자·사진을 타일로 그림 (백그라운드 스레드)
nonisolated final class ElementTileRenderer: TileRenderer, @unchecked Sendable {
    private let element: PageElement
    private let image: CGImage?

    init(element: PageElement, image: CGImage?) {
        self.element = element
        self.image = image
    }

    func drawTile(in context: CGContext) {
        let rect = CGRect(origin: .zero, size: element.frame.size)
        ElementRenderer.drawBackground(element, in: context, rect: rect, live: true)
        ElementRenderer.drawContent(element, image: image, in: context, rect: rect)
    }
}

nonisolated private final class MemoInkTiles: TileRenderer, @unchecked Sendable {
    let renderer: InkTileRenderer
    let origin: CGPoint

    init(ink: PageInk, origin: CGPoint) {
        renderer = InkTileRenderer(ink: ink)
        self.origin = origin
    }

    func drawTile(in context: CGContext) {
        context.translateBy(x: -origin.x, y: -origin.y)
        renderer.drawTile(in: context)
    }
}

final class ElementView: UIView {
    private(set) var element: PageElement
    private var image: CGImage?
    /// 사진 요소의 사진 (페이지를 화면 밖에서 그릴 때 씀)
    var picture: CGImage? { image }
    private var glass: GlassShapeHost?
    private var gel: GelMemoSurface?
    private var gelContent: UIView?
    private var contentRoot: UIView { gelContent ?? self }
    private var gelSelected = false
    private var inkHeld = false
    private var gelPose: CGAffineTransform?
    var pageToLocal: CGAffineTransform {
        (gelPose ?? CGAffineTransform(translationX: frame.minX, y: frame.minY)).inverted()
    }

    func setGelSelected(_ selected: Bool) {
        gelSelected = selected
        guard let gel else { return }
        gel.paused = selected || inkHeld
        if selected {
            // Present an upright, stationary editing rectangle at the current location.
            var origin = CGPoint(x: center.x - bounds.midX, y: center.y - bounds.midY)
            if let page = placement?.scene.bounds {
                origin.x = min(max(page.minX, page.maxX - bounds.width), max(page.minX, origin.x))
                origin.y = min(max(page.minY, page.maxY - bounds.height), max(page.minY, origin.y))
            }
            displayGelPose(CGAffineTransform(translationX: origin.x, y: origin.y))
        }
    }

    func holdGelForInk(_ held: Bool) {
        inkHeld = held
        gel?.paused = gelSelected || held
    }

    private func displayGelPose(_ pose: CGAffineTransform) {
        gelPose = pose
        let midpoint = CGPoint(x: bounds.midX, y: bounds.midY)
        center = midpoint.applying(pose)
        let local = pose.concatenating(CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
        gelContent?.center = midpoint.applying(local)
        gelContent?.transform = CGAffineTransform(a: local.a, b: local.b, c: local.c, d: local.d, tx: 0, ty: 0)
        gel?.surfacePose = local
        placement?.liquidPose = pose
    }

    func containsGel(_ point: CGPoint) -> Bool {
        gel?.containsSurface(CGPoint(x: point.x-frame.minX, y: point.y-frame.minY)) ?? false
    }

    private let placement: GlassPlacement?
    private let darkPaper: Bool
    /// 유리 글자: 글자 모양으로 오려 낸 진짜 유리
    private var glyphGlass: GlassShapeHost?
    private var tiles: TiledView?
    private var memoTiles: TiledView?
    private var memoGlass: GlassShapeHost?
    private var card: (UIView & UIContentView)?
    private var previewTask: Task<Void, Never>?
    private var preview: NoteCardPreview?
    private var previewPage = 0
    private(set) var textView: UITextView?

    init(element: PageElement, image: CGImage?, scene: GlassScene? = nil, darkPaper: Bool = false) {
        self.darkPaper = darkPaper
        placement = scene.map { GlassPlacement($0, owner: element.id, rect: element.frame) }
        self.element = element
        self.image = image
        super.init(frame: element.frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        rebuild()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 바뀐 만큼만 다시 그림. 위치만 바뀌면 옮기기만
    func apply(_ new: PageElement, image newImage: CGImage?) {
        let old = element
        let imageChanged = newImage !== image
        element = new
        image = newImage
        if !old.isGelMemo || !new.isGelMemo || old.frame != new.frame {
            if old.isGelMemo {
                transform = .identity
                gelContent?.transform = .identity
                gel?.surfacePose = .identity
                gelPose = nil
                placement?.liquidPose = nil
            }
            frame = new.frame
        }
        placement?.rect = new.frame
        var moved = old
        moved.frame = new.frame
        if moved == new && old.frame.size == new.frame.size && !imageChanged {
            resetPreview()
            return
        }
        if new.isCard, old.isCard, old.anchor == new.anchor {
            let materialChanged = (old.usesGlass, old.glassClear, old.glassTint, old.fillColor)
                != (new.usesGlass, new.glassClear, new.glassTint, new.fillColor)
            updatePanel(force: materialChanged || old.contentOnly != new.contentOnly)
            updateCard()
        } else if old.attachedInk != new.attachedInk, moved.withoutMemoInk == new.withoutMemoInk,
                  old.frame.size == new.frame.size, !imageChanged {
            updateMemoInk(new.memoDrawing)
        } else {
            rebuild()
        }
    }

    private func resetPreview() {
        card?.frame = bounds
        updatePanel()
        if element.isGelMemo { return }
        tiles?.transform = .identity
        tiles?.frame = bounds
    }

    /// 끄는 동안: 크기만 바꿔 보여 줌 (타일은 손 뗄 때 다시 그림)
    func preview(frame newFrame: CGRect) {
        if gel != nil {
            transform = .identity
            gelContent?.transform = .identity
            gel?.surfacePose = .identity
            gelPose = nil
            placement?.liquidPose = nil
        }
        frame = newFrame
        placement?.rect = frame
        updatePanel()
        card?.frame = bounds
        if element.isGelMemo { return }
        if let tiles {
            if element.kind == .image {
                // 사진은 비율 그대로 늘려 보여 줌
                let sx = newFrame.width / max(1, element.width), sy = newFrame.height / max(1, element.height)
                tiles.transform = CGAffineTransform(scaleX: sx, y: sy)
                tiles.center = CGPoint(x: newFrame.width / 2, y: newFrame.height / 2)
            } else {
                // 글자는 손을 떼면 새 폭으로 다시 줄바꿈해서 그림. 그동안은 왼쪽 위에 붙여 둠
                tiles.transform = .identity
                tiles.frame.origin = .zero
            }
        }
    }

    func stirLiquid(at pagePoint: CGPoint) {
        gel?.stir(at: pagePoint.applying(pageToLocal), pagePoint: pagePoint)
    }
    func endStirring(cancelled: Bool) { gel?.endStir(cancelled: cancelled) }
    func resetGelShape() { gel?.resetShape() }
    func splashGel() { gel?.splash() }
    /// 펜슬이 젤 위에 떠 있음 (페이지 좌표)
    func hoverGel(at pagePoint: CGPoint, z: CGFloat) { gel?.hover(at: pagePoint.applying(pageToLocal), z: z) }
    func endGelHover() { gel?.endHover() }

    private func updatePanel(force: Bool = false) {
        if element.contentOnly {
            glass?.removeFromSuperview()
            glass = nil
            return
        }
        if element.isGelMemo {
            glass?.removeFromSuperview()
            glass = nil
            let strength = element.glassTint * element.fillColor.a
            let surface: GelMemoSurface
            if let gel {
                surface = gel
            } else {
                surface = GelMemoSurface(tint: element.fillColor.uiColor, strength: strength, clear: element.glassClear, placement: placement)
                surface.displayPose = { [weak self] pose in self?.displayGelPose(pose) }
                insertSubview(surface, at: 0)
                gel = surface
                let content = UIView(frame: bounds)
                content.isUserInteractionEnabled = false
                addSubview(content)
                gelContent = content
            }
            if let content = gelContent, content.bounds.size != bounds.size {
                content.bounds = bounds
                content.center = CGPoint(x: bounds.midX, y: bounds.midY)
            }
            if force { surface.setMaterial(tint: element.fillColor.uiColor, strength: strength, clear: element.glassClear) }
            surface.paused = gelSelected || inkHeld
            let pageBounds = placement?.scene.bounds ?? superview?.bounds ?? .zero
            surface.configure(frame: element.frame, page: pageBounds, pinned: element.gelPinned, viscosity: element.gelViscosity,
                              collides: element.gelCollide)
            surface.fit(bounds)
            return
        }
        if let gel {
            gel.removeFromSuperview()
            self.gel = nil
            gelContent?.removeFromSuperview()
            gelContent = nil
        }
        if !force, let glass, glass.frame == bounds.insetBy(dx: -1, dy: -1).integral { return }
        guard element.usesGlass, var mark = GlassMark(
            outline: UIBezierPath(roundedRect: bounds, cornerRadius: element.cornerRadius).cgPath,
            tint: element.fillColor.uiColor, strength: element.glassTint * element.fillColor.a)
        else {
            glass?.removeFromSuperview()
            glass = nil
            return
        }
        mark.clear = element.glassClear
        if let glass { glass.update([mark]) }
        else {
            let panel = GlassShapeHost(marks: [mark], placement: placement, surface: .panel)
            if element.isCard { panel.overrideUserInterfaceStyle = darkPaper ? .dark : .light }
            insertSubview(panel, at: 0)
            glass = panel
        }
    }

    func animateGlassTap() {
        guard element.usesGlass || element.glassText, !UIAccessibility.isReduceMotionEnabled else { return }
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1, 0.975, 1.012, 1]
        pulse.keyTimes = [0, 0.22, 0.64, 1]
        pulse.duration = 0.36
        pulse.calculationMode = .cubic
        layer.add(pulse, forKey: "glassTap")
    }

    private func rebuild() {
        if element.isCard {
            updatePanel(force: true)
            updateCard()
            loadPreviewIfVisible()
            return
        }
        tiles?.removeFromSuperview()
        tiles = nil
        let size = element.frame.size

        updatePanel(force: true)

        // 종이 메모지는 종이처럼 살짝 뜬 그림자
        if element.kind == .sticky && !element.usesGlass {
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.18
            layer.shadowRadius = 6
            layer.shadowOffset = CGSize(width: 0, height: 3)
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: element.cornerRadius).cgPath
        } else {
            layer.shadowOpacity = 0
        }

        glyphGlass?.removeFromSuperview()
        glyphGlass = nil

        guard size.width >= 1, size.height >= 1 else { return }
        let view = TiledView(frame: CGRect(origin: .zero, size: size),
                             renderer: ElementTileRenderer(element: element, image: image))
        view.isHidden = textView != nil && !element.glassText
        contentRoot.addSubview(view)
        tiles = view
        updateGlyphs()
        updateMemoInk(element.memoDrawing)
    }

    private func updateCard() {
        let configuration = UIHostingConfiguration {
            NoteCardView(element: element, pageIndex: previewPage, preview: preview, darkPaper: darkPaper)
        }.margins(.all, 0)
        if let card {
            card.configuration = configuration
            card.frame = bounds
        } else {
            let view = configuration.makeContentView()
            view.frame = bounds
            view.backgroundColor = .clear
            addSubview(view)
            card = view
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            previewTask?.cancel()
            previewTask = nil
        } else {
            loadPreviewIfVisible()
        }
    }

    func loadPreviewIfVisible() {
        guard element.anchor?.kind == .preview, previewTask == nil, preview == nil, window != nil else { return }
        var parent = superview
        while let view = parent {
            guard !view.isHidden else { return }
            if let scroll = view as? UIScrollView {
                guard scroll.bounds.intersects(convert(bounds, to: scroll)) else { return }
                loadPreview()
                return
            }
            parent = view.superview
        }
    }

    func turnPreview(by delta: Int) {
        guard let preview, (0..<preview.count).contains(previewPage + delta) else { return }
        previewPage += delta
        loadPreview()
    }

    func refreshPreview() {
        guard element.anchor?.kind == .preview else { return }
        loadPreview()
    }

    private func loadPreview() {
        guard let anchor = element.anchor else { return }
        previewTask?.cancel()
        let page = previewPage
        preview = nil
        updateCard()
        previewTask = Task { [weak self] in
            var picture = await Task.detached(priority: .utility) { NoteCardPreview.load(anchor, index: page) }.value
            guard !Task.isCancelled, let self else { return }
            if page != 0, picture.count == 0 {
                picture = await Task.detached(priority: .utility) { NoteCardPreview.load(anchor, index: 0) }.value
                guard !Task.isCancelled else { return }
                self.previewPage = 0
            }
            self.preview = picture
            self.previewTask = nil
            self.updateCard()
        }
    }

    func updateMemoInk(_ drawing: PKDrawing?) {
        updateMemoInk(drawing.map(PageInk.init(drawing:)))
    }

    func updateMemoInk(_ ink: PageInk?) {
        memoTiles?.removeFromSuperview()
        memoGlass?.removeFromSuperview()
        memoTiles = nil
        memoGlass = nil
        guard let ink else { return }
        let strokes = ink.sampledStrokes()
        guard !strokes.isEmpty else { return }
        let frame = strokes.reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -2, dy: -2).integral
        if !frame.isEmpty, !frame.isNull {
            let view = TiledView(frame: frame, renderer: MemoInkTiles(ink: ink, origin: frame.origin))
            contentRoot.addSubview(view)
            memoTiles = view
        }
        let marks = strokes.compactMap { GlassMark(stroke: $0) }
        if !marks.isEmpty {
            let glass = GlassShapeHost(marks: marks, placement: placement, surface: .pen)
            contentRoot.addSubview(glass)
            memoGlass = glass
        }
    }

    private func updateGlyphs() {
        let inner = bounds.insetBy(dx: element.padding.width, dy: element.padding.height)
        guard element.glassText, element.hasText, !element.text.isEmpty,
              let mark = GlassMark(outline: GlyphOutline.path(text: element.text, attributes: ElementRenderer.attributes(element), in: inner),
                                   tint: element.textColor.uiColor, strength: element.glassTextStrength) else {
            glyphGlass?.removeFromSuperview()
            glyphGlass = nil
            return
        }
        if let glyphGlass { glyphGlass.update([mark]) }
        else {
            let host = GlassShapeHost(marks: [mark], placement: placement, surface: .glyph)
            if let textView, contentRoot === self { insertSubview(host, belowSubview: textView) } else { contentRoot.addSubview(host) }
            glyphGlass = host
        }
    }

    private var editingAttributes: [NSAttributedString.Key: Any] {
        var attributes = ElementRenderer.attributes(element)
        if element.glassText { attributes[.foregroundColor] = UIColor.clear }
        return attributes
    }

    // MARK: 글자 고치기

    func beginEditing(delegate: UITextViewDelegate, renderScale: CGFloat) -> UITextView {
        if let textView { return textView }
        let view = UITextView(frame: bounds)
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = UIEdgeInsets(top: element.padding.height, left: element.padding.width,
                                               bottom: element.padding.height, right: element.padding.width)
        view.font = ElementRenderer.font(element)
        view.textColor = element.textColor.uiColor.withAlphaComponent(1)
        view.textAlignment = [.left, .center, .right][min(max(element.alignment, 0), 2)]
        view.attributedText = NSAttributedString(string: element.text, attributes: editingAttributes)
        view.typingAttributes = editingAttributes
        view.tintColor = .systemBlue
        view.keyboardDismissMode = .none
        view.autocorrectionType = .default
        view.delegate = delegate
        view.overrideUserInterfaceStyle = .light
        addSubview(view)
        textView = view
        tiles?.isHidden = !element.glassText
        isUserInteractionEnabled = true
        setRenderScale(renderScale)
        return view
    }

    func endEditing() {
        textView?.delegate = nil
        textView?.removeFromSuperview()
        textView = nil
        isUserInteractionEnabled = false
        // 고친 글자로 타일을 새로 그림
        rebuild()
    }

    /// 확대해서 고칠 때 글자가 흐리지 않게 (UITextView는 화면 배율로만 그려서 확대하면 뭉개짐)
    func setRenderScale(_ scale: CGFloat) {
        guard let textView else { return }
        func apply(_ view: UIView) {
            view.contentScaleFactor = scale
            view.layer.contentsScale = scale
            view.setNeedsDisplay()
            for sub in view.subviews { apply(sub) }
        }
        apply(textView)
    }

    /// 고치는 중에 도구 막대에서 모양을 바꿈: 바탕(유리)과 글자 모양을 바로 바꿔 보여 줌
    func restyleEditing(_ new: PageElement, image: CGImage?) {
        let typed = textView?.text ?? new.text
        element = new
        element.text = typed
        frame = new.frame
        placement?.rect = frame
        let editingView = textView
        textView = nil
        rebuild()
        textView = editingView
        tiles?.isHidden = !element.glassText
        if let editingView {
            editingView.frame = bounds
            bringSubviewToFront(editingView)
            editingView.textContainerInset = UIEdgeInsets(top: new.padding.height, left: new.padding.width,
                                                          bottom: new.padding.height, right: new.padding.width)
            editingView.font = ElementRenderer.font(new)
            editingView.textColor = new.textColor.uiColor.withAlphaComponent(1)
            editingView.textAlignment = [.left, .center, .right][min(max(new.alignment, 0), 2)]
            editingView.typingAttributes = editingAttributes
            let selection = editingView.selectedRange
            editingView.attributedText = NSAttributedString(string: typed, attributes: editingAttributes)
            editingView.selectedRange = selection
            editingView.typingAttributes = editingAttributes
        }
    }

    /// 고치는 중 글자가 늘면 상자 높이를 맞춤
    func resizeForEditing(_ new: PageElement) {
        element = new
        frame = new.frame
        placement?.rect = frame
        updatePanel()
        textView?.frame = bounds
        updateGlyphs()
    }
}

/// 고른 요소 둘레 점선 + 오른쪽 아래 크기 손잡이. 확대 배율과 상관없이 화면에서 같은 굵기로
final class SelectionFrameView: UIView {
    private let border = CAShapeLayer()
    private let handle = UIView()
    private(set) var target: CGRect = .null
    private var zoom: CGFloat = 1
    var showsHandle = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        border.fillColor = UIColor.clear.cgColor
        border.strokeColor = UIColor.systemBlue.cgColor
        layer.addSublayer(border)
        handle.backgroundColor = .white
        handle.layer.borderColor = UIColor.systemBlue.cgColor
        handle.layer.shadowColor = UIColor.black.cgColor
        handle.layer.shadowOpacity = 0.25
        handle.layer.shadowRadius = 2
        handle.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(handle)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 손잡이 반지름 (페이지 좌표). 터치 판정에도 씀
    var handleRadius: CGFloat { 14 / max(zoom, 0.01) }

    var handleCenter: CGPoint { CGPoint(x: target.maxX, y: target.maxY) }

    func show(_ rect: CGRect?, zoom: CGFloat) {
        guard let rect, !rect.isNull else {
            isHidden = true
            target = .null
            return
        }
        if isHidden {
            // 고를 때 테두리가 부드럽게 나타남
            alpha = 0
            UIView.animate(withDuration: 0.18) { self.alpha = 1 }
        }
        isHidden = false
        target = rect
        self.zoom = max(zoom, 0.01)
        let pad = 4 / self.zoom
        frame = rect.insetBy(dx: -pad - handleRadius, dy: -pad - handleRadius)
        let local = CGRect(x: handleRadius, y: handleRadius, width: rect.width + pad * 2, height: rect.height + pad * 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.frame = bounds
        border.path = UIBezierPath(roundedRect: local, cornerRadius: 6 / self.zoom).cgPath
        border.lineWidth = 1.5 / self.zoom
        border.lineDashPattern = [NSNumber(value: Double(6 / self.zoom)), NSNumber(value: Double(4 / self.zoom))]
        CATransaction.commit()
        let size = 18 / self.zoom
        handle.isHidden = !showsHandle
        handle.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        handle.layer.cornerRadius = size / 2
        handle.layer.borderWidth = 2 / self.zoom
        handle.center = CGPoint(x: local.maxX - pad, y: local.maxY - pad)
    }
}
