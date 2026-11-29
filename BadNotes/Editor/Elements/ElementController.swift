//
//  ElementController.swift
//  BadNotes
//
//  페이지 요소 다루기: 고르기, 끌어서 옮기기·크기 바꾸기, 글자 고치기, 메뉴, 실행 취소.
//  편집기(직접 필기 / Apple 도구)는 터치를 받아서 여기로 넘겨 주기만 함.
//

import UIKit
import PencilKit

@MainActor
protocol ElementHost: AnyObject {
    var elementDocument: NoteDocument { get }
    var elementUndo: UndoManager { get }
    var elementWebInsets: UIEdgeInsets { get }
    /// 페이지 pt → 화면 pt 배율
    func elementZoom(on page: Int) -> CGFloat
    func elementPageView(_ index: Int) -> PageView?
    func elementUndoChanged()
    func elementShowMenu(_ rect: CGRect, in pageView: PageView)
    func elementHideMenu()
    /// 키보드에 가리지 않게 그 영역이 보이도록 스크롤
    func elementReveal(_ rect: CGRect, in pageView: PageView)
    /// 한 페이지 좌표의 점이 어느 페이지 위에 있는지 (그 페이지 좌표로). 페이지 밖이면 nil
    func elementTransfer(_ point: CGPoint, from page: Int) -> (page: Int, point: CGPoint)?
}

final class ElementController: NSObject, UITextViewDelegate {
    struct Selected: Equatable {
        var page: Int
        var id: UUID
    }

    private struct Drag {
        var page: Int
        var id: UUID
        var resize: Bool
        var start: CGPoint
        var startFrame: CGRect
        var before: [PageElement]
        var frame: CGRect
    }

    private struct Editing {
        var page: Int
        var id: UUID
        var before: [PageElement]
        var name: String
    }

    weak var host: ElementHost? {
        didSet { watchGelMerges() }
    }
    private var mergeTimer: Timer?
    var tools: InkToolState?
    var editingChanged: ((Bool) -> Void)?
    var openAnchor: ((NoteAnchor) -> Void)?
    var editWidget: ((Int, UUID, NoteWidget) -> Void)?
    var editWeb: ((Int, UUID, NoteAnchor) -> Void)?
    private var webCards: [Int: [UUID]] = [:]
    private var browsers: [UUID: InlineWebCard] = [:]
    var hidesWebDuringPageTurn = false {
        didSet { webViewport?.isHidden = hidesWebDuringPageTurn }
    }
    private var webViewport: WebCardViewport?
    private(set) var selected: Selected?
    private var stirring: Selected?
    private var drag: Drag?
    private var editing: Editing?

    var isEditing: Bool { editing != nil }
    var isDragging: Bool { drag != nil || stirring != nil }
    var dragPage: Int? { stirring?.page ?? drag?.page }

    // MARK: 찾기

    func elements(_ page: Int) -> [PageElement] {
        host?.elementDocument.elements(for: page) ?? []
    }

    func element(_ id: UUID, page: Int) -> PageElement? {
        elements(page).first { $0.id == id }
    }

    var selectedElement: PageElement? {
        selected.flatMap { element($0.id, page: $0.page) }
    }

    private func editingFrame(_ element: PageElement, page: Int) -> CGRect {
        guard element.isGelMemo, let view = host?.elementPageView(page)?.elementView(element.id) else { return element.frame }
        return view.frame
    }

    func hit(_ point: CGPoint, page: Int) -> PageElement? {
        let slop = 6 / max(host?.elementZoom(on: page) ?? 1, 0.01)
        return elements(page).last {
            if $0.isGelMemo, let view = host?.elementPageView(page)?.elementView($0.id) { return view.containsGel(point) }
            return $0.frame.insetBy(dx: -slop, dy: -slop).contains(point)
        }
    }

    func memo(at point: CGPoint, page: Int) -> PageElement? {
        let top = elements(page).last {
            if $0.isGelMemo, let view = host?.elementPageView(page)?.elementView($0.id) { return view.containsGel(point) }
            return $0.frame.contains(point)
        }
        guard let top, top.kind == .sticky, top.isGelMemo ||
                UIBezierPath(roundedRect: top.frame, cornerRadius: top.cornerRadius).contains(point) else { return nil }
        return top
    }

    func pencilTapTarget(at point: CGPoint, page: Int) -> Bool {
        if isInsideEditing(point, page: page) { return false }
        return isResizeHandle(at: point, page: page) || hit(point, page: page)?.acceptsPencilTap == true
    }

    private func liquidToStir(at point: CGPoint, page: Int) -> PageElement? {
        guard !isEditing, !(tools?.placementArmed == true && tools?.tool.places == true),
              let memo = memo(at: point, page: page), memo.isGelMemo else { return nil }
        if selected == Selected(page: page, id: memo.id) {
            let border = min(18 / max(0.01, host?.elementZoom(on: page) ?? 1),
                             min(memo.width, memo.height) / 4)
            if !editingFrame(memo, page: page).insetBy(dx: border, dy: border).contains(point) { return nil }
        }
        return memo
    }

    func canDrag(at point: CGPoint, page: Int, withPencil: Bool, allowTextBody: Bool) -> Bool {
        if isResizeHandle(at: point, page: page) { return true }
        if !withPencil, liquidToStir(at: point, page: page) != nil { return true }
        return (!withPencil || allowTextBody || selectedElement?.acceptsPencilTap == true) && grabs(point, page: page)
    }

    func isResizeHandle(at point: CGPoint, page: Int) -> Bool {
        guard !isEditing, selected?.page == page, let view = host?.elementPageView(page) else { return false }
        return onHandle(point, pageView: view)
    }

    /// 고른 요소를 잡을 수 있는 자리인지 (몸통 또는 크기 손잡이)
    func grabs(_ point: CGPoint, page: Int) -> Bool {
        guard !isEditing, let selected, selected.page == page, let element = selectedElement,
              let pageView = host?.elementPageView(page) else { return false }
        if onHandle(point, pageView: pageView) { return true }
        let slop = 8 / max(host?.elementZoom(on: page) ?? 1, 0.01)
        return editingFrame(element, page: page).insetBy(dx: -slop, dy: -slop).contains(point)
    }

    func isInsideEditing(_ point: CGPoint, page: Int) -> Bool {
        guard let editing, editing.page == page, let element = element(editing.id, page: page) else { return false }
        return editingFrame(element, page: page).insetBy(dx: -10, dy: -10).contains(point)
    }

    private func onHandle(_ point: CGPoint, pageView: PageView) -> Bool {
        let frame = pageView.selectionFrame
        guard !frame.isHidden, frame.showsHandle else { return false }
        let c = frame.handleCenter
        return hypot(point.x - c.x, point.y - c.y) <= frame.handleRadius * 1.7
    }

    // MARK: 화면

    func refresh(_ pageView: PageView, animated: Bool = false) {
        guard let document = host?.elementDocument else { return }
        pageView.setElements(document.elements(for: pageView.index), image: { document.image(for: $0) },
                             darkPaper: document.paperSpec?.tone == .dark && !(document.hasCover && pageView.index == 0),
                             animated: animated)
        let ids = document.elements(for: pageView.index).filter { $0.anchor?.kind == .web }.map(\.id)
        webCards[pageView.index] = ids.isEmpty ? nil : ids
        layoutWebCard()
    }

    func updateSelectionFrame() {
        guard let host else { return }
        if let selected, let element = selectedElement, let pageView = host.elementPageView(selected.page) {
            let frame = drag?.frame ?? editingFrame(element, page: selected.page)
            pageView.selectionFrame.showsHandle = !isEditing
            pageView.selectionFrame.show(frame, zoom: host.elementZoom(on: selected.page))
        }
    }

    /// 확대를 끝냈을 때: 고치는 글자를 그 배율로 다시 그림
    func zoomEnded() {
        guard let editing, let view = host?.elementPageView(editing.page)?.elementView(editing.id) else { return }
        view.setRenderScale(renderScale)
    }

    private var renderScale: CGFloat {
        let screen = host?.elementPageView(selected?.page ?? 0)?.traitCollection.displayScale ?? 2
        return min(max(1, (host?.elementZoom(on: selected?.page ?? 0) ?? 1) * max(screen, 1)), 12)
    }

    // MARK: 고르기

    func select(_ id: UUID, page: Int, showMenu: Bool = true) {
        if let old = selected, old != Selected(page: page, id: id) {
            host?.elementPageView(old.page)?.elementView(old.id)?.setGelSelected(false)
        }
        if let old = selected, old.page != page {
            host?.elementPageView(old.page)?.selectionFrame.show(nil, zoom: 1)
        }
        selected = Selected(page: page, id: id)
        layoutWebCard()
        host?.elementPageView(page)?.elementView(id)?.setGelSelected(true)
        updateSelectionFrame()
        if showMenu { presentMenu() }
    }

    func clearSelection() {
        endEditing()
        if let selected, let view = host?.elementPageView(selected.page) {
            view.elementView(selected.id)?.setGelSelected(false)
            view.selectionFrame.show(nil, zoom: 1)
        }
        selected = nil
        layoutWebCard()
        host?.elementHideMenu()
    }

    func presentMenu() {
        guard !isEditing, let selected, let element = selectedElement,
              let pageView = host?.elementPageView(selected.page) else { return }
        host?.elementShowMenu(editingFrame(element, page: selected.page), in: pageView)
    }

    // MARK: 만들기

    /// 텍스트 상자: 누른 자리(왼쪽 위)에 만들고 바로 글자 입력
    /// 텍스트 상자: 누른 자리(왼쪽 가운데)에 만들고 바로 글자 입력. 모양은 텍스트 도구 막대 설정
    func insertText(at point: CGPoint, page: Int, pageSize: CGSize, fill: PageElement.Fill) {
        var element = PageElement(kind: .text, x: 0, y: 0, width: min(340, pageSize.width * 0.6), height: 40)
        element.fill = fill
        if let tools {
            element.fontSize = tools.textSize
            element.font = tools.textFont
            element.textColor = tools.textColor
            element.bold = tools.textBold
            element.alignment = tools.textAlignment
            element.glassClear = tools.textGlassClear
            element.glassText = tools.textGlass
            element.glassTextStrength = tools.textGlassStrength
        }
        if fill == .color {
            element.fillColor = PageElement.fillColors[0].1
            if element.textColor.isLight { element.textColor = RGBAColor(hex: 0x1C1C1E) }
        }
        element.height = ElementRenderer.fittedHeight(element)
        element.x = min(max(4, point.x - 6), max(4, pageSize.width - element.width - 4))
        element.y = min(max(4, point.y - element.height / 2), max(4, pageSize.height - element.height - 4))
        place(element, page: page, edit: true, name: "텍스트 상자")
    }

    /// 메모지: 누른 자리(가운데)에 놓고 바로 글자 입력. 색·유리 여부는 메모지 도구 막대 설정
    func insertSticky(center: CGPoint, page: Int, pageSize: CGSize) {
        let side = min(240, pageSize.width * 0.42)
        var element = PageElement(kind: .sticky, x: 0, y: 0, width: side, height: side)
        element.fontSize = 22
        if let tools {
            element.font = tools.textFont
            element.fillColor = tools.stickyColor
            element.fill = tools.stickyGlass ? .glass : .color
            element.glassClear = tools.stickyGlassClear
            element.glassTint = tools.stickyGlass ? (tools.stickyColor.a < 0.01 ? 0 : 0.5) : 0
        }
        element.height = ElementRenderer.fittedHeight(element)
        element.x = min(max(4, center.x - side / 2), max(4, pageSize.width - side - 4))
        element.y = min(max(4, center.y - element.height / 2), max(4, pageSize.height - element.height - 4))
        place(element, page: page, edit: true, name: "메모지")
    }

    func insertImage(id: String, size: CGSize, center: CGPoint, page: Int, pageSize: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        // 페이지 폭의 60%, 높이의 50%, 그리고 화이트보드처럼 큰 판에서도 너무 크지 않게 긴 변 520pt까지
        let scale = min(pageSize.width * 0.6 / size.width, pageSize.height * 0.5 / size.height, 520 / max(size.width, size.height), 1)
        let w = max(40, size.width * scale), h = max(40, size.height * scale)
        var element = PageElement(kind: .image, x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        element.imageID = id
        element.x = min(max(4, element.x), max(4, pageSize.width - w - 4))
        element.y = min(max(4, element.y), max(4, pageSize.height - h - 4))
        place(element, page: page, edit: false, name: "사진")
    }

    func insertCard(_ card: PageElement, center: CGPoint, page: Int, pageSize: CGSize) {
        var card = card
        card.width = min(card.width, max(1, pageSize.width - 8))
        card.height = min(card.height, max(1, pageSize.height - 8))
        card.x = min(max(4, center.x - card.width / 2), max(4, pageSize.width - card.width - 4))
        card.y = min(max(4, center.y - card.height / 2), max(4, pageSize.height - card.height - 4))
        place(card, page: page, edit: false, name: card.kind == .anchor ? "앵커" : "미니앱")
    }

    func updateWidget(_ widget: NoteWidget, id: UUID, page: Int) {
        let before = elements(page)
        guard let index = before.firstIndex(where: { $0.id == id && $0.kind == .widget }) else { return }
        var after = before
        after[index].widget = widget
        if widget.kind == .checklist {
            after[index].height = NoteCardView.header + NoteCardView.row * CGFloat(max(1, widget.entries.count)) + 8
        }
        guard after != before else { return }
        commit(after, previous: before, page: page, name: "미니앱")
        updateSelectionFrame()
    }

    /// Returns false for the card's menu handle so the editor can select and move it.
    func activateCard(_ element: PageElement, point: CGPoint, page: Int) -> Bool {
        guard element.isCard, element.frame.contains(point) else { return false }
        let x = point.x - element.x, y = point.y - element.y
        if element.contentOnly {
            if element.anchor?.kind == .preview {
                let margin = min(44, element.width / 4)
                if x < margin || x > element.width - margin {
                    host?.elementPageView(page)?.elementView(element.id)?.turnPreview(by: x < margin ? -1 : 1)
                    return true
                }
            }
            return false
        }
        if y < NoteCardView.header, x > element.width - 42 { return false }
        if let anchor = element.anchor {
            if anchor.kind == .web {
                guard y >= NoteCardView.header else { return false }
                layoutWebCard()
            } else if anchor.kind == .preview, y >= element.height - NoteCardView.footer {
                let view = host?.elementPageView(page)?.elementView(element.id)
                if x < 55 { view?.turnPreview(by: -1) }
                if x > element.width - 55 { view?.turnPreview(by: 1) }
            } else if anchor.kind != .preview || y >= NoteCardView.header {
                openAnchor?(anchor)
            } else {
                return false
            }
            return true
        }
        guard y >= NoteCardView.header, var widget = element.widget else { return false }
        switch widget.kind {
        case .checklist:
            let row = Int((y - NoteCardView.header) / NoteCardView.row)
            guard widget.entries.indices.contains(row) else { return false }
            widget.entries[row].checked.toggle()
        case .counter:
            if x < 55, widget.count > -999999 { widget.count -= 1 }
            else if x > element.width - 55, widget.count < 999999 { widget.count += 1 }
            else { return false }
        case .timer:
            let now = Date()
            if x < 55 {
                widget.deadline = nil
                widget.remaining = widget.duration
            } else if x > element.width - 55 {
                let remaining = widget.seconds(at: now)
                if widget.deadline != nil, remaining > 0 {
                    widget.remaining = remaining
                    widget.deadline = nil
                } else {
                    widget.deadline = now.addingTimeInterval(Double(remaining > 0 ? remaining : widget.duration))
                }
            } else { return false }
        }
        updateWidget(widget, id: element.id, page: page)
        return true
    }

    func updateWeb(_ anchor: NoteAnchor, id: UUID, page: Int) {
        let before = elements(page)
        guard let index = before.firstIndex(where: { $0.id == id && $0.anchor?.kind == .web }),
              before[index].anchor != anchor else { return }
        var after = before
        after[index].anchor = anchor
        commit(after, previous: before, page: page, name: "웹 카드 편집")
    }

    func layoutWebCard() {
        guard let host, let root = host as? UIView else { return }
        let registered = Set(webCards.values.joined())
        for id in browsers.keys where !registered.contains(id) { removeBrowser(id) }
        guard !registered.isEmpty else {
            webViewport?.removeFromSuperview()
            webViewport = nil
            return
        }
        let visible = root.bounds.inset(by: host.elementWebInsets)
        webViewport?.frame = visible
        for pageIndex in webCards.keys.sorted() {
            guard let page = host.elementPageView(pageIndex), let ids = webCards[pageIndex] else { continue }
            for id in ids {
                guard let view = page.elementView(id), let anchor = view.element.anchor else {
                    removeBrowser(id)
                    continue
                }
                if let browser = browsers[id], browser.anchor != anchor { removeBrowser(id) }
                let plain = view.element.contentOnly
                let inset = InlineWebCard.inset
                let body = plain ? view.bounds : view.bounds.inset(by: UIEdgeInsets(top: NoteCardView.header, left: inset, bottom: inset, right: inset))
                let rect = view.convert(body, to: root)
                guard !page.isHidden, !visible.isEmpty, !body.isEmpty, rect.intersects(visible) else {
                    browsers[id]?.isHidden = true
                    continue
                }
                let viewport: WebCardViewport
                if let existing = webViewport { viewport = existing }
                else {
                    viewport = WebCardViewport(frame: visible)
                    viewport.clipsToBounds = true
                    viewport.isHidden = hidesWebDuringPageTurn
                    root.addSubview(viewport)
                    webViewport = viewport
                }
                let browser: InlineWebCard
                if let existing = browsers[id] { browser = existing }
                else {
                    browser = InlineWebCard(anchor: anchor) { [weak self] in
                        self?.select(id, page: pageIndex)
                    }
                    browsers[id] = browser
                    viewport.addSubview(browser)
                }
                viewport.bringSubviewToFront(browser)
                browser.isHidden = false
                if browser.contentOnly != plain { browser.contentOnly = plain }
                browser.editingEdges = selected?.id == id
                let local = rect.offsetBy(dx: -visible.minX, dy: -visible.minY)
                if browser.frame != local { browser.frame = local }
            }
        }
    }

    private func removeBrowser(_ id: UUID) {
        guard let browser = browsers.removeValue(forKey: id) else { return }
        browser.stop()
        browser.removeFromSuperview()
    }

    func closeWeb() {
        webCards.removeAll()
        for id in browsers.keys { removeBrowser(id) }
        webViewport?.removeFromSuperview()
        webViewport = nil
    }

    func appendMemoStroke(_ stroke: PKStroke, id: UUID, page: Int) {
        let before = elements(page)
        guard let index = before.firstIndex(where: { $0.id == id && $0.kind == .sticky }) else { return }
        var after = before
        var drawing = after[index].memoDrawing ?? PKDrawing()
        var local = stroke
        let frame = after[index].frame
        let inverse = host?.elementPageView(page)?.elementView(id)?.pageToLocal
            ?? CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
        local.transform = stroke.transform.concatenating(inverse)
        drawing.strokes.append(local)
        after[index].memoDrawing = drawing
        commit(after, previous: before, page: page, name: "메모지 필기")
    }

    func commitMemoErasure(_ drawings: [UUID: PageInk], page: Int) {
        let before = elements(page)
        var after = before
        for index in after.indices {
            if let ink = drawings[after[index].id] { after[index].memoDrawing = ink.currentDrawing() }
        }
        if before != after { commit(after, previous: before, page: page, name: "지우기") }
    }

    /// 도구 막대에서 글자·메모지 모양을 바꾸면 지금 고른(고치는) 상자에도 바로 적용
    func restyleFromTools() {
        guard let tools, let selected, let element = selectedElement else { return }
        var updated = element
        if element.isGelMemo { updated.frame = editingFrame(element, page: selected.page) }
        switch element.kind {
        case .text:
            updated.font = tools.textFont
            updated.fontSize = tools.textSize
            updated.textColor = tools.textColor
            updated.bold = tools.textBold
            updated.alignment = tools.textAlignment
            updated.glassText = tools.textGlass
            if tools.textGlass { updated.glassTextStrength = tools.textGlassStrength }
            updated.fill = tools.textFill
            if tools.textFill == .glass { updated.glassClear = tools.textGlassClear }
            if tools.textFill == .color && updated.fillColor.a < 0.01 { updated.fillColor = PageElement.fillColors[0].1 }
        case .sticky:
            updated.fillColor = tools.stickyColor
            updated.fill = tools.stickyGlass ? .glass : .color
            updated.glassClear = tools.stickyGlassClear
            if tools.stickyGlass && updated.glassTint < 0.01 && tools.stickyColor.a > 0.01 { updated.glassTint = 0.5 }
        case .image, .anchor, .widget:
            return
        }
        guard updated != element else { return }
        if updated.hasText {
            let fitted = ElementRenderer.fittedHeight(updated)
            updated.height = updated.kind == .sticky ? max(fitted, updated.height) : fitted
        }
        var list = elements(selected.page)
        guard let index = list.firstIndex(where: { $0.id == selected.id }) else { return }
        list[index] = updated
        if let editing, editing.id == selected.id, let view = host?.elementPageView(selected.page)?.elementView(selected.id) {
            // 고치는 중: 실행 취소는 입력을 끝낼 때 한 번에. 화면만 바로 바꿈
            host?.elementDocument.updateElements(list, page: selected.page)
            view.restyleEditing(updated, image: nil)
            updateSelectionFrame()
        } else {
            commit(list, previous: elements(selected.page), page: selected.page, name: "모양")
            updateSelectionFrame()
        }
    }

    /// 손글씨를 바꾼 텍스트 상자 등: 바로 넣고 고름 (실행 취소 기록 남김)
    func placeFinished(_ element: PageElement, page: Int, name: String) {
        place(element, page: page, edit: false, name: name)
    }

    private func place(_ element: PageElement, page: Int, edit: Bool, name: String) {
        endEditing()
        let before = elements(page)
        let after = before + [element]
        if edit {
            // 글자를 넣기 전까지는 실행 취소 기록 없이 둠 (빈 상자로 끝나면 흔적 없이 사라지게)
            apply(after, page: page)
            select(element.id, page: page, showMenu: false)
            beginEditing(before: before, name: name)
        } else {
            commit(after, previous: before, page: page, name: name)
            select(element.id, page: page)
        }
    }

    // MARK: 끌기 (옮기기 / 크기)

    func beginDrag(at point: CGPoint, page: Int, withPencil: Bool = false) -> Bool {
        if !withPencil, !isResizeHandle(at: point, page: page), let memo = liquidToStir(at: point, page: page),
           let view = host?.elementPageView(page)?.elementView(memo.id) {
            if selected != nil { clearSelection() }
            stirring = Selected(page: page, id: memo.id)
            view.stirLiquid(at: point)
            return true
        }
        guard !isEditing, let selected, selected.page == page, let element = selectedElement,
              let pageView = host?.elementPageView(page) else { return false }
        let resize = onHandle(point, pageView: pageView)
        guard resize || grabs(point, page: page) else { return false }
        let frame = editingFrame(element, page: page)
        drag = Drag(page: page, id: element.id, resize: resize, start: point, startFrame: frame,
                    before: elements(page), frame: frame)
        // 옆 페이지로 넘어가도 가려지지 않게 이 페이지를 맨 앞으로
        if let pageView = host?.elementPageView(page) { pageView.superview?.bringSubviewToFront(pageView) }
        host?.elementHideMenu()
        return true
    }

    func moveDrag(to point: CGPoint) {
        if let stirring {
            if let view = host?.elementPageView(stirring.page)?.elementView(stirring.id) {
                view.stirLiquid(at: point)
            }
            return
        }
        guard var drag, let pageView = host?.elementPageView(drag.page),
              let element = drag.before.first(where: { $0.id == drag.id }) else { return }
        let dx = point.x - drag.start.x, dy = point.y - drag.start.y
        var frame = drag.startFrame
        if drag.resize {
            switch element.kind {
            case .image:
                let width = drag.startFrame.width, height = drag.startFrame.height
                let lengthSquared = max(1, width * width + height * height)
                let scale = max(30 / max(1, width), 1 + (dx * width + dy * height) / lengthSquared)
                frame.size = CGSize(width: width * scale, height: height * scale)
            case .anchor, .widget:
                frame.size.width = max(160, drag.startFrame.width + dx)
                if element.anchor?.kind == .preview || element.anchor?.kind == .web {
                    frame.size.height = max(150, drag.startFrame.height + dy)
                }
            case .text:
                var probe = element
                probe.width = max(60, drag.startFrame.width + dx)
                frame.size = CGSize(width: probe.width, height: ElementRenderer.fittedHeight(probe))
            case .sticky:
                var probe = element
                probe.width = max(90, drag.startFrame.width + dx)
                frame.size = CGSize(width: probe.width,
                                    height: max(ElementRenderer.fittedHeight(probe), drag.startFrame.height + dy, 60))
            }
        } else {
            // 페이지 경계에 안 막힘 (두 쪽 펼침에서 옆 페이지로 옮길 수 있게). 놓을 때 어느 페이지인지 정함
            frame.origin.x += dx
            frame.origin.y += dy
        }
        drag.frame = frame
        self.drag = drag
        pageView.elementView(drag.id)?.preview(frame: frame)
        if browsers[drag.id] != nil { layoutWebCard() }
        pageView.selectionFrame.show(frame, zoom: host?.elementZoom(on: drag.page) ?? 1)
    }

    func endDrag(cancelled: Bool) {
        if let stirring {
            host?.elementPageView(stirring.page)?.elementView(stirring.id)?.endStirring(cancelled: cancelled)
            self.stirring = nil
            return
        }
        guard let drag else { return }
        self.drag = nil
        var after = drag.before
        if !cancelled, !drag.resize, let index = after.firstIndex(where: { $0.id == drag.id }), drag.frame != drag.startFrame,
           let landing = host?.elementTransfer(CGPoint(x: drag.frame.midX, y: drag.frame.midY), from: drag.page),
           landing.page != drag.page {
            // 다른 페이지 위에 놓음 → 그 페이지로 옮김
            var moved = after.remove(at: index)
            moved.frame.origin = CGPoint(x: landing.point.x - moved.frame.width / 2, y: landing.point.y - moved.frame.height / 2)
            let targetBefore = elements(landing.page)
            commitPair(source: (drag.page, after, drag.before), target: (landing.page, targetBefore + [moved], targetBefore),
                       name: "다른 쪽으로 옮기기")
            select(moved.id, page: landing.page, showMenu: false)
        } else if !cancelled, let index = after.firstIndex(where: { $0.id == drag.id }), drag.frame != drag.startFrame {
            var frame = drag.frame
            if !drag.resize, let pageView = host?.elementPageView(drag.page) {
                // 페이지 밖에 놓으면 조금은 보이게 당겨 둠
                let bounds = pageView.bounds
                frame.origin.x = min(max(frame.minX, bounds.minX - frame.width * 0.7), bounds.maxX - frame.width * 0.3)
                frame.origin.y = min(max(frame.minY, bounds.minY - frame.height * 0.7), bounds.maxY - frame.height * 0.3)
            }
            after[index].frame = frame
            commit(after, previous: drag.before, page: drag.page, name: drag.resize ? "크기 바꾸기" : "옮기기")
        } else if let pageView = host?.elementPageView(drag.page) {
            // 제자리: 미리 보기로 바꾼 모양을 되돌림
            if element(drag.id, page: drag.page)?.isGelMemo == true {
                pageView.elementView(drag.id)?.preview(frame: drag.startFrame)
            }
            refresh(pageView)
        }
        updateSelectionFrame()
        presentMenu()
    }

    // MARK: 글자 고치기

    func beginEditing(before: [PageElement]? = nil, name: String = "글자") {
        guard let host, let selected, let element = selectedElement, element.hasText,
              let pageView = host.elementPageView(selected.page), let view = pageView.elementView(selected.id) else { return }
        if isEditing { return }
        editing = Editing(page: selected.page, id: selected.id, before: before ?? elements(selected.page), name: name)
        editingChanged?(true)
        host.elementHideMenu()
        // 도구 막대가 이 상자의 글꼴·색·유리 설정을 보여 줌
        tools?.adopt(element)
        tools?.finishPlacement()
        let textView = view.beginEditing(delegate: self, renderScale: renderScale)
        updateSelectionFrame()
        textView.becomeFirstResponder()
        host.elementReveal(editingFrame(element, page: selected.page), in: pageView)
    }

    func endEditing() {
        guard let editing else { return }
        self.editing = nil
        editingChanged?(false)
        let pageView = host?.elementPageView(editing.page)
        let view = pageView?.elementView(editing.id)
        if let textView = view?.textView {
            textView.delegate = nil
            if textView.isFirstResponder { textView.resignFirstResponder() }
        }
        view?.endEditing()
        var after = elements(editing.page)
        if let index = after.firstIndex(where: { $0.id == editing.id }), after[index].kind == .text,
           after[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 빈 텍스트 상자는 지움
            after.remove(at: index)
            if selected?.id == editing.id {
                pageView?.selectionFrame.show(nil, zoom: 1)
                selected = nil
            }
        }
        if after != editing.before {
            commit(after, previous: editing.before, page: editing.page, name: editing.name)
        } else {
            apply(after, page: editing.page)
        }
        updateSelectionFrame()
    }

    func textViewDidChange(_ textView: UITextView) {
        guard let editing, var element = element(editing.id, page: editing.page),
              let pageView = host?.elementPageView(editing.page) else { return }
        if element.isGelMemo { element.frame = editingFrame(element, page: editing.page) }
        element.text = textView.text
        let height = ElementRenderer.fittedHeight(element)
        element.height = element.kind == .sticky ? max(height, element.height) : height
        var list = elements(editing.page)
        guard let index = list.firstIndex(where: { $0.id == editing.id }) else { return }
        list[index] = element
        // 실행 취소 기록은 끝날 때 한 번. 문서(복구 기록)에는 바로 넣어서 앱이 죽어도 안 잃음
        host?.elementDocument.updateElements(list, page: editing.page)
        pageView.elementView(editing.id)?.resizeForEditing(element)
        updateSelectionFrame()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        endEditing()
    }

    // MARK: 고치기

    func toggleGelPin() {
        guard let selected, let element = selectedElement, element.isGelMemo else { return }
        let frame = editingFrame(element, page: selected.page)
        change("메모지 고정") { memo in
            memo.frame = frame
            memo.gelPinned.toggle()
        }
        clearSelection()
    }

    private func change(_ name: String, _ edit: (inout PageElement) -> Void) {
        guard let selected, let element = selectedElement else { return }
        endEditing()
        var updated = element
        edit(&updated)
        if updated.hasText { updated.height = updated.kind == .sticky
            ? max(ElementRenderer.fittedHeight(updated), updated.height) : ElementRenderer.fittedHeight(updated) }
        var list = elements(selected.page)
        guard let index = list.firstIndex(where: { $0.id == selected.id }) else { return }
        let before = list
        list[index] = updated
        commit(list, previous: before, page: selected.page, name: name)
        updateSelectionFrame()
        presentMenu()
    }

    func deleteSelected() {
        guard let selected else { return }
        endEditing()
        let before = elements(selected.page)
        let after = before.filter { $0.id != selected.id }
        clearSelection()
        commit(after, previous: before, page: selected.page, name: "삭제")
    }

    func duplicateSelected() {
        guard let selected, var copy = selectedElement else { return }
        endEditing()
        let before = elements(selected.page)
        copy.id = UUID()
        copy.x += 24
        copy.y += 24
        commit(before + [copy], previous: before, page: selected.page, name: "복제")
        select(copy.id, page: selected.page)
    }

    func bringSelectedToFront() {
        guard let selected, let element = selectedElement else { return }
        let before = elements(selected.page)
        let after = before.filter { $0.id != selected.id } + [element]
        guard after != before else { return }
        commit(after, previous: before, page: selected.page, name: "맨 앞으로")
        presentMenu()
    }

    /// 다른 상자·메모지·사진 뒤로 (필기와 종이 사이에서 가장 아래)
    func sendSelectedToBack() {
        guard let selected, let element = selectedElement else { return }
        let before = elements(selected.page)
        let after = [element] + before.filter { $0.id != selected.id }
        guard after != before else { return }
        commit(after, previous: before, page: selected.page, name: "맨 뒤로")
        presentMenu()
    }

    // MARK: 메뉴

    func menu() -> UIMenu? {
        guard let element = selectedElement, !isEditing else { return nil }
        var items: [UIMenuElement] = []
        if let anchor = element.anchor {
            if anchor.kind == .web, let selected {
                items.append(UIAction(title: "웹페이지 새로고침", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                    self?.browsers[selected.id]?.reload()
                })
                items.append(UIAction(title: "웹 카드 편집", image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { [weak self] _ in
                    self?.editWeb?(selected.page, selected.id, anchor)
                })
            } else {
                items.append(UIAction(title: "열기", image: UIImage(systemName: "arrow.up.right")) { [weak self] _ in
                    self?.openAnchor?(anchor)
                })
            }
            if anchor.kind == .preview || anchor.kind == .web {
                items.append(UIAction(title: "내용만 보기", image: UIImage(systemName: "rectangle.dashed"),
                                      state: element.contentOnly ? .on : .off) { [weak self] _ in
                    self?.change("내용만 보기") { $0.hidesPreviewFrame.toggle() }
                    self?.clearSelection()
                })
            }
            if anchor.kind == .preview, let selected {
                items.append(UIAction(title: "미리보기 새로 고침", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                    self?.host?.elementPageView(selected.page)?.elementView(element.id)?.refreshPreview()
                })
            }
        }
        if let widget = element.widget, let selected {
            items.append(UIAction(title: "미니앱 수정", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                self?.editWidget?(selected.page, element.id, widget)
            })
        }
        if element.hasText {
            items.append(UIAction(title: "글자 고치기", image: UIImage(systemName: "character.cursor.ibeam")) { [weak self] _ in
                self?.beginEditing()
            })
        }
        if element.kind == .text {
            items.append(UIMenu(title: "바탕", image: UIImage(systemName: "square.on.square"), children:
                PageElement.Fill.allCases.map { fill in
                    UIAction(title: fill.title, image: UIImage(systemName: fill.icon), state: element.fill == fill ? .on : .off) { [weak self] _ in
                        self?.change("바탕") { e in
                            e.fill = fill
                            if fill == .color && e.fillColor.a < 0.01 { e.fillColor = PageElement.fillColors[0].1 }
                        }
                    }
                }))
            if element.fill == .color {
                items.append(colorMenu(title: "바탕 색", colors: PageElement.fillColors, current: element.fillColor) { e, color in
                    e.fillColor = color
                    e.textColor = color.isLight ? RGBAColor(hex: 0x1C1C1E) : RGBAColor(hex: 0xFFFFFF)
                })
            }
        }
        if element.kind == .sticky {
            items.append(UIAction(title: "흐르는 Liquid Glass", image: UIImage(systemName: "drop.fill"),
                                  state: element.isGelMemo ? .on : .off) { [weak self] _ in
                self?.change("흐르는 Liquid Glass") { memo in
                    memo.gelMemo = !memo.isGelMemo
                    if memo.gelMemo {
                        if !memo.usesGlass { memo.glassClear = true }
                        memo.fill = .glass
                    }
                }
                if !element.isGelMemo { self?.clearSelection() }
            })
            if element.isGelMemo, let selected {
                items.append(UIMenu(title: "점성도", image: UIImage(systemName: "drop"), children:
                    [("매우 묽게", 0.0), ("묽게", 0.25), ("보통", 0.5), ("끈끈하게", 0.75), ("매우 끈끈하게", 1.0)].map { title, value in
                        UIAction(title: title, state: element.gelViscosity == value ? .on : .off) { [weak self] _ in
                            self?.change("점성도") { $0.gelViscosity = value }
                            self?.clearSelection()
                        }
                    }))
                items.append(UIAction(title: "닿으면 합치기", image: UIImage(systemName: "drop.circle"),
                                      state: element.gelMerge ? .on : .off) { [weak self] _ in
                    self?.change("젤 합치기 설정") { memo in
                        memo.gelMerge.toggle()
                        if memo.gelMerge { memo.gelCollide = false }
                    }
                    self?.clearSelection()
                })
                items.append(UIAction(title: "다른 메모지와 부딪히기", image: UIImage(systemName: "circle.circle"),
                                      state: element.gelCollide ? .on : .off) { [weak self] _ in
                    self?.change("젤 부딪히기 설정") { memo in
                        memo.gelCollide.toggle()
                        if memo.gelCollide { memo.gelMerge = false }
                    }
                    self?.clearSelection()
                })
                items.append(UIAction(title: "윗부분 고정", image: UIImage(systemName: "pin"),
                                      state: element.gelPinned ? .on : .off) { [weak self] _ in
                    self?.toggleGelPin()
                })
                items.append(UIAction(title: "유리 표면 되돌리기", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
                    self?.host?.elementPageView(selected.page)?.elementView(selected.id)?.resetGelShape()
                })
            }
            items.append(colorMenu(title: "메모지 색", colors: PageElement.stickyColors, current: element.fillColor) { e, color in
                e.fillColor = color
                if e.glassTint < 0.01 { e.glassTint = 0.3 }
            })
        }
        if element.isCard {
            items.append(UIMenu(title: "바탕 재질", image: UIImage(systemName: "square.on.square"), children: [
                UIAction(title: "Liquid Glass", image: UIImage(systemName: "drop.halffull"),
                         state: element.usesGlass ? .on : .off) { [weak self] _ in
                    self?.change("바탕 재질") { $0.fill = .glass }
                },
                UIAction(title: "종이", image: UIImage(systemName: "doc"),
                         state: element.usesGlass ? .off : .on) { [weak self] _ in
                    self?.change("바탕 재질") { $0.fill = .color }
                }
            ]))
        }
        if element.usesGlass {
            var glass: [UIMenuElement] = [
                UIMenu(options: .displayInline, children: [
                    UIAction(title: "뿌옇게", image: UIImage(systemName: "cloud.fog"), state: element.glassClear ? .off : .on) { [weak self] _ in
                        self?.change("유리") { $0.glassClear = false }
                    },
                    UIAction(title: "맑게 (뒤가 비침)", image: UIImage(systemName: "drop"), state: element.glassClear ? .on : .off) { [weak self] _ in
                        self?.change("유리") { $0.glassClear = true }
                    },
                ]),
                UIMenu(title: "색 진하기", image: UIImage(systemName: "circle.lefthalf.filled"), children:
                    [("없음", 0.0), ("약하게", 0.15), ("보통", 0.3), ("진하게", 0.5), ("아주 진하게", 0.75)].map { name, value in
                        UIAction(title: name, state: abs(element.glassTint - value) < 0.01 ? .on : .off) { [weak self] _ in
                            self?.change("유리 색 진하기") { $0.glassTint = value }
                        }
                    }),
            ]
            if element.kind == .text || element.isCard {
                glass.append(colorMenu(title: "유리 색", colors: PageElement.stickyColors, current: element.fillColor) { e, color in
                    e.fillColor = color
                    if e.glassTint < 0.01 { e.glassTint = 0.3 }
                })
            }
            items.append(UIMenu(title: "유리", image: UIImage(systemName: "drop.halffull"), children: glass))
        }
        if element.hasText {
            let sizes: [CGFloat] = [14, 18, 22, 28, 36, 48]
            items.append(UIMenu(title: "글자", image: UIImage(systemName: "textformat.size"), children: [
                UIMenu(title: "글꼴", image: UIImage(systemName: "textformat"), children: TextFonts.available.map { option in
                    UIAction(title: option.title, image: Self.fontPreview(option.id),
                             state: element.font == option.id ? .on : .off) { [weak self] _ in
                        self?.change("글꼴") { $0.font = option.id }
                    }
                }),
                UIMenu(title: "크기", children: sizes.map { size in
                    UIAction(title: "\(Int(size))pt", state: abs(element.fontSize - size) < 0.5 ? .on : .off) { [weak self] _ in
                        self?.change("글자 크기") { $0.fontSize = size }
                    }
                }),
                UIAction(title: "굵게", image: UIImage(systemName: "bold"), state: element.bold ? .on : .off) { [weak self] _ in
                    self?.change("굵게") { $0.bold.toggle() }
                },
                UIAction(title: "유리 글자 (Liquid Glass)", image: UIImage(systemName: "drop.halffull"),
                         state: element.glassText ? .on : .off) { [weak self] _ in
                    self?.change("유리 글자") { $0.glassText.toggle() }
                },
                UIMenu(title: "유리 글자 진하기", image: UIImage(systemName: "circle.lefthalf.filled"), children:
                    [("투명하게", 0.1), ("맑게", 0.25), ("보통", 0.4), ("진하게", 0.65), ("아주 진하게", 0.9)].map { name, value in
                        UIAction(title: name, state: element.glassText && abs(element.glassTextStrength - value) < 0.01 ? .on : .off) { [weak self] _ in
                            self?.change("유리 글자 진하기") {
                                $0.glassText = true
                                $0.glassTextStrength = value
                            }
                        }
                    }),
                UIMenu(title: "정렬", children: [("왼쪽", "text.alignleft"), ("가운데", "text.aligncenter"), ("오른쪽", "text.alignright")]
                    .enumerated().map { index, item in
                        UIAction(title: item.0, image: UIImage(systemName: item.1), state: element.alignment == index ? .on : .off) { [weak self] _ in
                            self?.change("정렬") { $0.alignment = index }
                        }
                    }),
                UIAction(title: "지금 펜 색으로", image: UIImage(systemName: "paintpalette")) { [weak self] _ in
                    guard let tools = self?.tools else { return }
                    let color = tools.penColors[min(tools.penColorIndex, tools.penColors.count - 1)]
                    self?.change("글자 색") { $0.textColor = color }
                },
            ]))
        }
        items.append(UIAction(title: "복제", image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in
            self?.duplicateSelected()
        })
        items.append(UIAction(title: "맨 앞으로", image: UIImage(systemName: "square.3.layers.3d.top.filled")) { [weak self] _ in
            self?.bringSelectedToFront()
        })
        items.append(UIAction(title: "맨 뒤로", image: UIImage(systemName: "square.3.layers.3d.bottom.filled")) { [weak self] _ in
            self?.sendSelectedToBack()
        })
        items.append(UIAction(title: "삭제", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.deleteSelected()
        })
        return UIMenu(children: items)
    }

    /// 메뉴에 보여 줄 글꼴 견본 "가A"
    private static func fontPreview(_ id: String) -> UIImage {
        let font = TextFonts.font(id, size: 15, bold: false)
        let text = NSAttributedString(string: "가A", attributes: [.font: font, .foregroundColor: UIColor.label])
        let size = text.size()
        return UIGraphicsImageRenderer(size: CGSize(width: max(28, ceil(size.width)), height: 20)).image { _ in
            text.draw(at: CGPoint(x: 0, y: (20 - size.height) / 2))
        }
    }

    private func colorMenu(title: String, colors: [(String, RGBAColor)], current: RGBAColor,
                           apply: @escaping (inout PageElement, RGBAColor) -> Void) -> UIMenu {
        UIMenu(title: title, image: UIImage(systemName: "paintpalette"), children: colors.map { name, color in
            let swatch = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { _ in
                let rect = CGRect(x: 1, y: 1, width: 16, height: 16)
                (color.a < 0.01 ? UIColor.systemGray5 : color.uiColor).setFill()
                UIBezierPath(ovalIn: rect).fill()
                UIColor.black.withAlphaComponent(0.2).setStroke()
                UIBezierPath(ovalIn: rect).stroke()
            }.withRenderingMode(.alwaysOriginal)
            return UIAction(title: name, image: swatch, state: current == color ? .on : .off) { [weak self] _ in
                self?.change(title) { apply(&$0, color) }
            }
        })
    }

    // MARK: 반영 + 실행 취소

    private func apply(_ list: [PageElement], page: Int) {
        guard let host else { return }
        host.elementDocument.updateElements(list, page: page)
        if let pageView = host.elementPageView(page) { refresh(pageView, animated: true) }
        if let selected, selected.page == page, !list.contains(where: { $0.id == selected.id }) {
            host.elementPageView(page)?.selectionFrame.show(nil, zoom: 1)
            self.selected = nil
            host.elementHideMenu()
        }
    }

    // MARK: 젤 메모지 합치기

    /// 합치기를 켠 젤 메모지끼리 닿았는지 자주 살펴봄 (움직이는 동안 합쳐지게)
    private func watchGelMerges() {
        mergeTimer?.invalidate()
        guard host != nil else { return }
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.host != nil else { self.mergeTimer?.invalidate(); return }
                self.mergeTouchingGels()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        mergeTimer = timer
    }

    /// 합치기를 켠 젤 메모지 둘이 보이는 자리에서 겹치면 하나로 합침. 합친 것이 있으면 true
    @discardableResult
    func mergeTouchingGels() -> Bool {
        guard let host, editing == nil, drag == nil, stirring == nil else { return false }
        var merged = false
        for page in host.elementDocument.pagesWithElements {
            guard host.elementPageView(page) != nil else { continue }
            let list = elements(page)
            let gels = list.filter { $0.isGelMemo && $0.gelMerge && selected?.id != $0.id }
            guard gels.count >= 2 else { continue }
            let shown = gels.map { (element: $0, rect: editingFrame($0, page: page)) }
            pairs: for i in shown.indices {
                for j in shown.indices where j > i {
                    let overlap = shown[i].rect.intersection(shown[j].rect)
                    guard !overlap.isNull, overlap.width > 10, overlap.height > 10 else { continue }
                    merge(shown[i], shown[j], page: page, list: list)
                    merged = true
                    break pairs
                }
            }
        }
        return merged
    }

    static func mergedGel(_ a: (element: PageElement, rect: CGRect),
                          _ b: (element: PageElement, rect: CGRect)) -> PageElement {
        // 큰 쪽이 바탕(색·재질·이름표)이 되고 작은 쪽을 흡수
        let areaA = a.rect.width * a.rect.height, areaB = b.rect.width * b.rect.height
        let (big, small) = areaA >= areaB ? (a, b) : (b, a)
        let union = big.rect.union(small.rect)
        var result = big.element
        result.frame = union
        let texts = [big.element.text, small.element.text].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        result.text = texts.joined(separator: "\n")
        var strokes: [PKStroke] = []
        for part in [big, small] {
            guard let drawing = part.element.memoDrawing else { continue }
            let shift = CGAffineTransform(translationX: part.rect.minX - union.minX, y: part.rect.minY - union.minY)
            strokes += drawing.transformed(using: shift).strokes
        }
        result.memoDrawing = strokes.isEmpty ? nil : PKDrawing(strokes: strokes)
        // 점성도는 넓이만큼 섞임
        let bigArea = big.rect.width * big.rect.height, smallArea = small.rect.width * small.rect.height
        result.gelViscosity = Double((CGFloat(big.element.gelViscosity) * bigArea + CGFloat(small.element.gelViscosity) * smallArea)
            / max(1, bigArea + smallArea))
        result.gelPinned = big.element.gelPinned && small.element.gelPinned
        result.gelMerge = true
        if result.hasText { result.height = max(result.height, ElementRenderer.fittedHeight(result)) }
        return result
    }

    private func merge(_ a: (element: PageElement, rect: CGRect), _ b: (element: PageElement, rect: CGRect),
                       page: Int, list: [PageElement]) {
        let result = Self.mergedGel(a, b)
        let absorbed = result.id == a.element.id ? b.element.id : a.element.id
        var updated = list.filter { $0.id != absorbed }
        guard let index = updated.firstIndex(where: { $0.id == result.id }) else { return }
        updated[index] = result
        commit(updated, previous: list, page: page, name: "젤 메모지 합치기")
        if let view = host?.elementPageView(page)?.elementView(result.id) {
            view.splashGel()
            PencilFeedback.merge(in: view, at: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
        }
    }

    /// 두 페이지를 한 번에 바꾸고 실행 취소도 한 번에 (페이지 사이로 옮기기)
    private func commitPair(source: (page: Int, list: [PageElement], previous: [PageElement]),
                            target: (page: Int, list: [PageElement], previous: [PageElement]), name: String) {
        guard let host else { return }
        apply(source.list, page: source.page)
        apply(target.list, page: target.page)
        host.elementUndo.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                controller.endEditing()
                controller.commitPair(source: (source.page, source.previous, source.list),
                                      target: (target.page, target.previous, target.list), name: name)
                controller.updateSelectionFrame()
            }
        }
        host.elementUndo.setActionName(name)
        host.elementUndoChanged()
    }

    private func commit(_ list: [PageElement], previous: [PageElement], page: Int, name: String) {
        guard let host else { return }
        apply(list, page: page)
        host.elementUndo.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.endEditing()
                target.commit(previous, previous: list, page: page, name: name)
                target.updateSelectionFrame()
            }
        }
        host.elementUndo.setActionName(name)
        host.elementUndoChanged()
    }
}
