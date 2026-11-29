//
//  EditorScreen.swift
//  BadNotes
//
//  문서 하나를 연 화면. 테마 바탕 위에 편집기가 깔리고, 그 위에 유리 막대들이 떠 있음.
//  편집기는 설정에 따라 BadNotes 필기 도구(기본) 또는 Apple 필기 도구(PencilKit).
//  마지막 페이지까지 내려가면 [페이지 추가] 버튼이 뜸.
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct EditorScreen: View {
    @Environment(ThemeStore.self) private var themes
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let note: NoteDocument
    let onClose: () -> Void
    let onOpenAnchor: (URL) -> Void
    let onTheme: () -> Void
    let onSettings: () -> Void
    let onLog: () -> Void
    var tabs: [URL] = []
    var onSelectTab: (URL) -> Void = { _ in }
    var onCloseTab: (URL) -> Void = { _ in }

    @State private var settings = AppSettings.shared
    @State private var tools = InkToolState.shared
    @State private var bridge = EditorBridge()
    @State private var showJump = false
    @State private var jumpText = ""
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var importKind = ImportKind.image
    @State private var shareItem: FileSharing.Item?
    @State private var showAnalysis = false
    @State private var analysisCache = NoteAnalysisCache()
    @State private var preparingShare = false
    @State private var cardSheet: CardSheet?
    @State private var motionActive = false

    private enum ImportKind {
        case image, anchor

        var types: [UTType] { self == .image ? [.image] : [.item] }
    }

    private enum CardSheet: Identifiable {
        case notes(Bool)
        case newWidget(NoteWidget.Kind)
        case editWidget(EditorBridge.WidgetRequest)
        case file(URL)
        case web(EditorBridge.WebRequest?)

        var id: String {
            switch self {
            case .notes(let embedded): "notes-\(embedded)"
            case .newWidget(let kind): kind.rawValue
            case .editWidget(let request): request.id.uuidString
            case .file(let url): url.absoluteString
            case .web(let request): request?.id.uuidString ?? "new-web-card"
            }
        }
    }

    private var usesTilt: Bool { settings.glassTilt && !reduceMotion && scenePhase == .active }
    var log = AppLog.shared

    /// 처음 보여 줄 페이지: 마지막으로 보던 곳, 처음 여는 노트북이면 표지 다음 장
    private var initialPage: Int {
        if let saved = ReadingPosition.page(for: note.url), saved < note.pageCount { return saved }
        return note.hasCover && note.pageCount > 1 ? 1 : 0
    }

    @State private var topBarHeight: CGFloat = 0
    @State private var bottomBarHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                backdrop
                editor(insets: EdgeInsets(top: geo.safeAreaInsets.top + (bridge.chromeHidden ? 0 : topBarHeight), leading: 0,
                                          bottom: geo.safeAreaInsets.bottom + (bridge.chromeHidden ? 0 : bottomBarHeight), trailing: 0))
                    .id(settings.editMode)
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            if bridge.chromeHidden {
                // 막대가 숨었을 때 위쪽을 탭하면 다시 보임
                Color.clear
                    .frame(width: 110, height: 30)
                    .contentShape(Rectangle())
                    .overlay { Capsule().fill(.secondary.opacity(0.65)).frame(width: 32, height: 4) }
                    .onTapGesture { bridge.chromeHidden = false }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("도구 막대 보기")
            } else {
                VStack(spacing: 4) {
                if tabs.count >= 2 {
                    DocumentTabStrip(tabs: tabs, current: note.url, onSelect: { url in
                        bridge.finishEditing()
                        onSelectTab(url)
                    }, onClose: { url in
                        bridge.finishEditing()
                        onCloseTab(url)
                    })
                }
                EditorChrome(tools: tools, bridge: bridge, mode: settings.editMode, isBoard: note.isBoard, isBadNote: NoteFormat.of(note.url) == .badnote,
                             unreadErrors: log.unreadErrors,
                             onClose: onClose, onAddPage: addPage, onShare: share,
                             onAnalyze: { bridge.finishEditing(); showAnalysis = true },
                             onNoteAnchor: { cardSheet = .notes($0) },
                             onFileAnchor: { presentImporter(.anchor) },
                             onWebCard: { cardSheet = .web(nil) },
                             onWidget: { cardSheet = .newWidget($0) },
                             onPickPhoto: { bridge.cancelImagePlacement(); showPhotos = true },
                             onPickFile: { bridge.cancelImagePlacement(); presentImporter(.image) },
                             onTheme: onTheme, onSettings: onSettings, onLog: onLog)
                }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { topBarHeight = $0 }
                    .transition(.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if note.isBoard {
                BoardMinimap(note: note, map: bridge.boardMap)
                    .padding(.trailing, 8)
                    .padding(.bottom, bridge.chromeHidden ? 8 : bottomBarHeight + 6)
            }
        }
        .overlay(alignment: .bottom) {
            if !bridge.chromeHidden {
                HStack(spacing: 6) {
                    ZoomChip(bridge: bridge, settings: settings)
                    StatusCapsule(title: note.title, page: bridge.page, pageCount: bridge.pageCount,
                                  saveState: note.saveState, isBook: bridge.isBook,
                                  canBack: bridge.canTurnBack, canForward: bridge.canTurnForward,
                                  onTurn: { bridge.turn($0) }) {
                        guard bridge.pageCount > 0 else { return }
                        jumpText = ""
                        showJump = true
                    }
                    if bridge.atLastPage && !note.isBoard {
                        Button(action: addPage) {
                            Image(systemName: "plus").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(themes.glass.interactive(), in: .circle)
                        .accessibilityLabel("페이지 추가")
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { bottomBarHeight = $0 }
                .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
        }
        .overlay {
            if let point = bridge.quickPalette {
                QuickPalette(tools: tools, at: point) { bridge.quickPalette = nil }
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: bridge.quickPalette)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: bridge.chromeHidden)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: bridge.atLastPage)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: bridge.isBook)
        .onChange(of: usesTilt, initial: true) { _, active in
            guard motionActive != active else { return }
            motionActive = active
            if active { MotionParallax.shared.start() } else { MotionParallax.shared.stop() }
        }
        .onDisappear {
            if motionActive { MotionParallax.shared.stop(); motionActive = false }
        }
        .onChange(of: bridge.anchorRequest?.id) { _, _ in
            if let anchor = bridge.anchorRequest?.anchor { open(anchor) }
        }
        .onChange(of: bridge.widgetRequest?.id) { _, _ in
            if let request = bridge.widgetRequest {
                cardSheet = .editWidget(request)
                bridge.widgetRequest = nil
            }
        }
        .onChange(of: bridge.webRequest?.id) { _, _ in
            if let request = bridge.webRequest {
                cardSheet = .web(request)
                bridge.webRequest = nil
            }
        }
        .sheet(item: $cardSheet) { sheet in
            switch sheet {
            case .notes(let embedded):
                ChooseNoteAnchor(source: note.url, embedded: embedded, select: insertAnchor)
            case .newWidget(let kind):
                EditNoteWidget(widget: NoteWidget(kind: kind, title: kind.title), save: insertWidget)
            case .editWidget(let request):
                EditNoteWidget(widget: request.widget) { bridge.updateWidgetAction?(request, $0) }
            case .file(let url):
                OpenAnchorFile(url: url)
            case .web(let request):
                WebCardEditor(anchor: request?.anchor) { anchor in
                    if let request { bridge.updateWebAction?(request, anchor) }
                    else { insertAnchor(anchor) }
                }
            }
        }
        .onChange(of: bridge.page) { _, page in ReadingPosition.set(page, for: note.url) }
        .onChange(of: bridge.imageRequest) { _, _ in showPhotos = true }
        .onChange(of: bridge.jumpRequest) { _, _ in
            guard bridge.pageCount > 0 else { return }
            jumpText = ""
            showJump = true
        }
        .sheet(isPresented: $showAnalysis) {
            NoteAnalysisView(note: note, cache: analysisCache) { page in
                showAnalysis = false
                bridge.jump(to: page)
            }
        }
        .sheet(item: $shareItem) { item in
            FileShareSheet(item: item)
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    bridge.insert(.image(data))
                } else {
                    log.error("사진을 불러오지 못함")
                }
                photoItem = nil
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: importKind.types,
                      allowsMultipleSelection: false, onCompletion: importFile)
        .alert("페이지 이동", isPresented: $showJump) {
            TextField("1 ~ \(bridge.pageCount)", text: $jumpText).keyboardType(.numberPad)
            Button("이동") {
                if let n = Int(jumpText), (1...max(1, bridge.pageCount)).contains(n) {
                    bridge.jump(to: n - 1)
                } else {
                    log.warn("잘못된 페이지 번호: \(jumpText)")
                }
            }
            Button("취소", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        switch themes.theme.editorBackground {
        case .theme: Color.clear
        case .dimmed: Color.black.opacity(0.35)
        case .plain: Color(uiColor: .secondarySystemBackground)
        }
    }

    @ViewBuilder
    private func editor(insets: EdgeInsets) -> some View {
        switch settings.editMode {
        case .direct:
            DirectEditor(document: note, bridge: bridge, initialPage: initialPage, tool: tools.tool,
                         fingerDrawing: settings.fingerDrawing, tapToUndo: settings.tapToUndo,
                         pageTurn: settings.pageTurn, twoUp: settings.twoUpLandscape, zoomLocked: settings.zoomLocked,
                         lens: bridge.lensVisible, insets: insets)
        case .pencilKit:
            PencilKitEditor(document: note, bridge: bridge, initialPage: initialPage,
                            fingerDrawing: settings.fingerDrawing, twoUp: settings.twoUpLandscape,
                            zoomLocked: settings.zoomLocked, insets: insets)
        }
    }

    private func presentImporter(_ kind: ImportKind) {
        importKind = kind
        showFileImporter = true
    }

    private func importFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            log.error("파일을 선택하지 못했어요: \(error.localizedDescription)")
        case .success(let urls):
            guard let url = urls.first else { return }
            switch importKind {
            case .anchor:
                Task {
                    do {
                        let anchor = try await Task.detached(priority: .userInitiated) { try NoteAnchor.copyFile(url) }.value
                        insertAnchor(anchor)
                    } catch { log.error("앵커 파일을 가져오지 못했어요: \(error.localizedDescription)") }
                }
            case .image:
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    bridge.insert(.image(try Data(contentsOf: url)))
                } catch {
                    log.error("이미지 파일을 읽지 못했어요: \(error.localizedDescription)")
                }
            }
        }
    }

    private func insertAnchor(_ anchor: NoteAnchor) {
        let preview = anchor.kind == .preview
        let web = anchor.kind == .web
        var card = PageElement(kind: .anchor, x: 0, y: 0, width: web ? 420 : (preview ? 270 : 230),
                               height: web ? 365 : (preview ? 320 : 83))
        card.anchor = anchor
        bridge.insert(.card(card))
    }

    private func insertWidget(_ widget: NoteWidget) {
        let height = widget.kind == .checklist
            ? NoteCardView.header + NoteCardView.row * CGFloat(max(widget.entries.count, 1)) + 8 : 100
        var card = PageElement(kind: .widget, x: 0, y: 0, width: 235, height: height)
        card.widget = widget
        bridge.insert(.card(card))
    }

    private func open(_ anchor: NoteAnchor) {
        guard let url = anchor.resolve() else {
            log.error("연결된 파일을 찾을 수 없어요: \(anchor.title)")
            return
        }
        if anchor.kind == .file { cardSheet = .file(url) }
        else {
            bridge.finishEditing()
            onOpenAnchor(url)
        }
    }

    private func share(_ format: NoteFormat) {
        guard !preparingShare else { return }
        preparingShare = true
        bridge.finishEditing()
        Task {
            defer { preparingShare = false }
            await note.flush(reason: "공유")
            guard !note.hasUnsavedChanges else {
                Log.error("공유 실패: 변경 사항을 저장하지 못했어요. 다시 시도해 주세요.")
                return
            }
            do {
                let source = note.url
                shareItem = try await Task.detached(priority: .userInitiated) {
                    try FileSharing.prepare(source, asPDF: format == .pdf)
                }.value
            } catch {
                Log.error("공유 파일 준비 실패: \(error.localizedDescription)")
            }
        }
    }

    private func addPage() {
        guard let index = note.appendPage() else { return }
        bridge.pageAdded(index)
    }
}

/// 아래 왼쪽: 지금 배율. 누르면 페이지 맞춤·배율 고르기·확대 고정
struct ZoomChip: View {
    @Environment(ThemeStore.self) private var themes
    let bridge: EditorBridge
    @Bindable var settings: AppSettings

    var body: some View {
        Menu {
            Button("페이지에 맞추기", systemImage: "arrow.down.right.and.arrow.up.left") { bridge.zoom(nil) }
            Section("배율") {
                ForEach([125, 150, 200, 300], id: \.self) { percent in
                    Button("\(percent)%") { bridge.zoom(Double(percent)) }
                }
            }
            Toggle(isOn: $settings.zoomLocked) {
                Label("확대 고정 (핀치 끄기)", systemImage: "lock")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: settings.zoomLocked ? "lock.fill" : "plus.magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(bridge.zoomPercent)%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(bridge.zoomPercent)))
            }
            .foregroundStyle(settings.zoomLocked ? themes.accent : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .menuIndicator(.hidden)
        .glassEffect(themes.glass.interactive(), in: .capsule)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: bridge.zoomPercent)
        .accessibilityLabel("배율 \(bridge.zoomPercent)%")
    }
}

/// 펜슬 프로를 쥐면 펜슬 끝에 뜨는 빠른 팔레트: 도구 + 지금 도구의 색
struct QuickPalette: View {
    @Environment(ThemeStore.self) private var themes
    @Bindable var tools: InkToolState
    /// 창 좌표
    let at: CGPoint
    let dismiss: () -> Void
    @State private var appeared = false

    private let shown: [InkToolState.Tool] = [.pen, .highlighter, .eraser, .lasso]

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let width: CGFloat = 250, height: CGFloat = 104
            let x = min(max(width / 2 + 8, at.x - origin.x), geo.size.width - width / 2 - 8)
            let y = min(max(height / 2 + 8, at.y - origin.y - height / 2 - 24), geo.size.height - height / 2 - 8)
            ZStack {
                // 바깥을 누르면 닫힘
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(shown) { tool in
                            let selected = tools.tool == tool
                            Button {
                                tools.selectTool(tool)
                                dismiss()
                            } label: {
                                Image(systemName: tool == .pen ? tools.penStyle.icon : (tool == .eraser ? tools.eraserMode.icon : tool.icon))
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .frame(width: 48, height: 40)
                                    .background {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(themes.accent.gradient)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScaleStyle())
                            .accessibilityLabel(tool.title)
                        }
                    }
                    HStack(spacing: 10) {
                        ForEach(0..<tools.paletteColors.count, id: \.self) { index in
                            let selected = index == tools.paletteColorIndex && tools.tool == tools.inkTool
                            Button {
                                tools.selectColor(index)
                                dismiss()
                            } label: {
                                Circle().fill(tools.paletteColors[index].color)
                                    .frame(width: 26, height: 26)
                                    .overlay { Circle().strokeBorder(Color.primary.opacity(0.15)) }
                                    .padding(3)
                                    .overlay { if selected { Circle().strokeBorder(themes.accent, lineWidth: 2.5) } }
                                    .contentShape(Circle())
                            }
                            .buttonStyle(PressScaleStyle())
                            .accessibilityLabel("색 \(index + 1)")
                        }
                    }
                }
                .padding(10)
                .frame(width: width, height: height)
                .glassEffect(themes.glass, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .scaleEffect(appeared ? 1 : 0.6, anchor: .bottom)
                .position(x: x, y: y)
            }
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { appeared = true } }
    }
}
