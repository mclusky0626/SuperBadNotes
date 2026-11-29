import SwiftUI
import PDFKit

/// Controls are dispatched by the page's tap recognizer so the card can also be moved and resized.
struct NoteCardView: View {
    static let header: CGFloat = 38
    static let footer: CGFloat = 38
    static let row: CGFloat = 30

    let element: PageElement
    let pageIndex: Int
    let preview: NoteCardPreview?
    let darkPaper: Bool

    private var accent: Color {
        darkPaper && element.usesGlass ? Color(uiColor: .systemCyan) : ThemeStore.shared.accent
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: element.widget?.kind.icon ?? (element.anchor?.kind == .web ? "globe" : (element.anchor?.kind == .preview ? "book.pages" : "link")))
                    .foregroundStyle(accent)
                Text(element.anchor?.title ?? element.widget?.title ?? "").lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 24)
                    .background(.primary.opacity(0.06), in: .capsule)
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.leading, 12)
            .padding(.trailing, 5)
            .frame(height: Self.header)
            if let anchor = element.anchor {
                if anchor.kind == .web {
                    VStack(spacing: 8) {
                        Image(systemName: anchor.webSource == nil ? "globe" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 26, weight: .light))
                        Text(anchor.webSource == nil ? "웹페이지 열기" : "코드 실행")
                            .font(.subheadline.weight(.semibold))
                        if let host = anchor.webURL?.host {
                            Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if anchor.kind == .preview {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(.primary.opacity(element.usesGlass ? 0.10 : 0.055))
                        if let image = preview?.image {
                            Image(uiImage: image).resizable().scaledToFit()
                                .shadow(color: .black.opacity(0.16), radius: 3, y: 2)
                                .padding(7)
                        } else if preview != nil {
                            Label("노트를 열 수 없어요", systemImage: "doc.badge.ellipsis")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                        }
                    }
                    .padding(.horizontal, 8)
                    HStack {
                        arrow("chevron.left", enabled: pageIndex > 0)
                        Spacer(minLength: 0)
                        if let count = preview?.count, count > 0 {
                            Text("\(pageIndex + 1) / \(count)").monospacedDigit()
                        }
                        Spacer(minLength: 0)
                        arrow("chevron.right", enabled: pageIndex + 1 < (preview?.count ?? 0))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .frame(height: Self.footer)
                } else {
                    Label(anchor.kind == .file ? "파일 열기" : "노트 열기", systemImage: "arrow.up.right")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if let widget = element.widget {
                switch widget.kind {
                case .checklist:
                    VStack(spacing: 0) {
                        ForEach(widget.entries.indices, id: \.self) { index in
                            let entry = widget.entries[index]
                            Label(entry.text, systemImage: entry.checked ? "checkmark.circle.fill" : "circle")
                                .lineLimit(1)
                                .foregroundStyle(entry.checked ? accent : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Self.row)
                        }
                    }
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    Spacer(minLength: 0)
                case .counter:
                    valueControls(value: String(widget.count), left: "minus", right: "plus")
                case .timer:
                    TimelineView(.animation(minimumInterval: 1, paused: widget.deadline == nil)) { context in
                        let seconds = widget.seconds(at: context.date)
                        valueControls(value: String(format: "%02d:%02d", seconds / 60, seconds % 60),
                                      left: "arrow.counterclockwise", right: widget.deadline != nil && seconds > 0 ? "pause.fill" : "play.fill")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.primary)
        .background {
            if !element.usesGlass {
                RoundedRectangle(cornerRadius: element.cornerRadius)
                    .fill(Color(uiColor: .systemBackground))
                    .overlay { RoundedRectangle(cornerRadius: element.cornerRadius).strokeBorder(.secondary.opacity(0.22)) }
            }
        }
        .clipShape(.rect(cornerRadius: element.cornerRadius))
        .environment(\.colorScheme, darkPaper && element.usesGlass ? .dark : .light)
    }

    private func arrow(_ icon: String, enabled: Bool = true) -> some View {
        Image(systemName: icon)
            .foregroundStyle(enabled ? accent : Color.secondary.opacity(0.5))
            .frame(width: 27, height: 27)
            .background(accent.opacity(enabled ? 0.11 : 0.035), in: .circle)
            .frame(width: 44, height: Self.footer)
    }

    private func valueControls(value: String, left: String, right: String) -> some View {
        HStack(spacing: 0) {
            arrow(left)
            Text(value).font(.system(size: 24, weight: .semibold).monospacedDigit())
                .minimumScaleFactor(0.65).lineLimit(1)
                .frame(maxWidth: .infinity)
            arrow(right)
        }
        .frame(maxHeight: .infinity)
        .padding(.horizontal, 3)
    }
}

nonisolated struct NoteCardPreview: @unchecked Sendable {
    var image: UIImage?
    var count = 0

    static func load(_ anchor: NoteAnchor, index: Int) -> Self {
        guard let url = anchor.resolve() else { return Self() }
        return load(url, index: index)
    }

    static func load(_ url: URL, index: Int) -> Self {
        guard let data = try? NoteLoader.coordinatedRead(url),
              let pdf = PDFDocument(data: data), !pdf.isLocked,
              let page = pdf.page(at: index) else { return Self() }
        let size = PageGeometry(page: page).canvasSize
        guard size.width > 0, size.height > 0 else { return Self() }
        if NoteFormat.of(url) == .pdf {
            return Self(image: page.thumbnail(of: CGSize(width: 640, height: 640), for: .cropBox), count: pdf.pageCount)
        }
        let ink = InkPayload.read(from: page)
        let elements = ElementPayload.read(from: page)
        for annotation in ink.annotations + elements.annotations { page.removeAnnotation(annotation) }
        let scale = min(2, 640 / max(size.width, size.height))
        let output = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = PDFPageTileRenderer(page: page, size: size, documentLock: ReadWriteLock())
        let image = UIGraphicsImageRenderer(size: output, format: format).image { context in
            let cg = context.cgContext
            cg.scaleBy(x: scale, y: scale)
            renderer.drawTile(in: cg)
            for element in elements.elements {
                ElementRenderer.drawBackground(element, in: cg, rect: element.frame, live: false)
                let picture = element.imageID.flatMap { elements.images[$0] }.flatMap(ElementImages.decode)
                ElementRenderer.drawContent(element, image: picture, in: cg, rect: element.frame, forPDF: true)
                if let drawing = element.memoDrawing {
                    ElementRenderer.drawMemoInk(drawing, at: element.frame.origin, in: cg)
                }
            }
            InkRenderer.draw(ink.drawing, in: cg, transform: .identity)
        }
        return Self(image: image, count: pdf.pageCount)
    }
}
