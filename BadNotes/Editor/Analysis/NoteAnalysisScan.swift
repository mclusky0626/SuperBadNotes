import Foundation
import PDFKit
import PencilKit
import UIKit
import Vision

nonisolated struct NoteAnalysisPage: Identifiable, Sendable {
    let id: Int
    var isCover = false
    var inkCount = 0
    var memoCount = 0
    var imageCount = 0
    var anchorCount = 0
    var widgetCount = 0
    var scanIncomplete = false
    var blocks: [Block] = []

    struct Block: Sendable {
        let source: String
        let text: String
    }

    var title: String {
        if isCover { return "표지" }
        if let first = blocks.first?.text.split(whereSeparator: \.isNewline).first {
            return String(first.prefix(64))
        }
        return inkCount + imageCount > 0 ? "필기 또는 그림" : "인식된 글자 없음"
    }

    var text: String { blocks.map(\.text).joined(separator: "\n\n") }
}

nonisolated enum NoteAnalysisScan {
    static func read(_ url: URL, progress: @Sendable (Int, Int) -> Void) throws -> [NoteAnalysisPage] {
        let data = try NoteLoader.coordinatedRead(url)
        guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { throw NoteLoader.LoadError.unreadable }
        guard !pdf.isLocked else { throw NoteLoader.LoadError.locked }
        let attributes = pdf.documentAttributes
        let cover = PaperSpec.hasCover(attributes)
        let board = PaperSpec.isBoard(attributes)
        let notebook = PaperSpec.from(documentAttributes: attributes) != nil
        let ocr = NoteOCR()
        var photoText: [String: String] = [:]
        var pages: [NoteAnalysisPage] = []
        let pageCount = pdf.pageCount
        progress(0, pageCount)
        for index in 0..<pageCount {
            try Task.checkCancellation()
            let scanned = try autoreleasepool {
                var result = NoteAnalysisPage(id: index, isCover: index == 0 && cover)
                guard let page = pdf.page(at: index) else {
                    result.scanIncomplete = true
                    return result
                }
                let extracted = InkPayload.read(from: page)
                let elements = ElementPayload.read(from: page)
                for annotation in extracted.annotations + elements.annotations { page.removeAnnotation(annotation) }
                result.scanIncomplete = !extracted.problems.isEmpty || !elements.problems.isEmpty
                let nativeText = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                append(nativeText, source: "문서 텍스트", to: &result)
                let geometry = PageGeometry(page: page)
                let canvas = CGRect(origin: .zero, size: geometry.canvasSize)
                if (!notebook && !board) || (result.isCover && nativeText.isEmpty) {
                    do {
                        let renderer = PDFPageTileRenderer(page: page, size: canvas.size, documentLock: ReadWriteLock())
                        if let image = raster(canvas, maximumPixels: 2200, draw: renderer.drawTile(in:)) {
                            let normalized = normalize(nativeText)
                            let lines = try ocr.lines(in: image).map(\.text).filter {
                                let line = normalize($0)
                                return !line.isEmpty && !normalized.contains(line)
                            }
                            append(lines.joined(separator: "\n"), source: "페이지 이미지에서 인식", to: &result)
                        }
                    } catch {
                        try Task.checkCancellation()
                        result.scanIncomplete = true
                    }
                }

                result.inkCount = extracted.drawing.strokes.count
                for element in elements.elements.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
                    try Task.checkCancellation()
                    switch element.kind {
                    case .text:
                        append(element.text, source: "텍스트 상자", to: &result)
                    case .sticky:
                        result.memoCount += 1
                        append(element.text, source: "메모지", to: &result)
                        if let drawing = element.memoDrawing {
                            result.inkCount += drawing.strokes.count
                            var local = CGRect(origin: .zero, size: element.frame.size)
                            if !drawing.bounds.isEmpty { local = local.union(drawing.bounds) }
                            try readInk(drawing, in: local, using: ocr, source: "메모지 손글씨", result: &result)
                        } else if element.attachedInk != nil {
                            result.scanIncomplete = true
                        }
                    case .image:
                        result.imageCount += 1
                        if let id = element.imageID {
                            if let cached = photoText[id] {
                                append(cached, source: "삽입 이미지에서 인식", to: &result)
                            } else if let data = elements.images[id], let image = ElementImages.decode(data) {
                                do {
                                    let text = try ocr.lines(in: image).map(\.text).joined(separator: "\n")
                                    photoText[id] = text
                                    append(text, source: "삽입 이미지에서 인식", to: &result)
                                } catch {
                                    try Task.checkCancellation()
                                    result.scanIncomplete = true
                                }
                            } else { result.scanIncomplete = true }
                        }
                    case .anchor:
                        result.anchorCount += 1
                        if let anchor = element.anchor { append(anchor.title, source: "앵커 제목", to: &result) }
                    case .widget:
                        result.widgetCount += 1
                        if let widget = element.widget {
                            let details: String = switch widget.kind {
                            case .checklist:
                                widget.entries.map { ($0.checked ? "완료 · " : "미완료 · ") + $0.text }.joined(separator: "\n")
                            case .timer: "\(widget.duration / 60)분"
                            case .counter: String(widget.count)
                            }
                            append(widget.title + "\n" + details, source: widget.kind.title, to: &result)
                        }
                    }
                }
                try readInk(extracted.drawing, in: canvas, using: ocr, source: "페이지 손글씨", result: &result)
                if board, index == 0 {
                    append(BoardPlace.load(from: pdf).map(\.name).joined(separator: "\n"), source: "화이트보드 책갈피", to: &result)
                }
                return result
            }
            pages.append(scanned)
            progress(index + 1, pageCount)
        }
        return pages
    }

    private static func append(_ text: String, source: String, to page: inout NoteAnalysisPage) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { page.blocks.append(.init(source: source, text: text)) }
    }

    private static func normalize(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).filter {
            $0.isLetter || $0.isNumber
        })
    }

    private static func readInk(_ drawing: PKDrawing, in canvas: CGRect, using ocr: NoteOCR,
                                source: String, result: inout NoteAnalysisPage) throws {
        let strokes = drawing.strokes.map { stroke -> PKStroke in
            // 컬러와 재질 때문에 옅은 글씨도 인식할 수 있도록 OCR에만 짙은 잉크로 그린다.
            if GlassInk.isGlass(stroke) {
                return PKStroke(ink: PKInk(.monoline, color: .black), path: stroke.path,
                                transform: stroke.transform, mask: stroke.mask, randomSeed: InkOrigin.badNotesSeed())
            }
            let color = StrokeEditing.isHighlighter(stroke) ? UIColor.gray : UIColor.black
            return StrokeEditing.recolored(stroke, to: color)
        }
        guard !strokes.isEmpty else { return }
        let strokeBounds = strokes.map(\.renderBounds).filter { !$0.isNull && !$0.isInfinite }
        let region = strokeBounds.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -26, dy: -26).intersection(canvas)
        guard !region.isNull, !region.isEmpty, !region.isInfinite else { return }
        let renderer = InkTileRenderer(ink: PageInk(drawing: PKDrawing(strokes: strokes)))
        let step: CGFloat = 900
        var recognized: [(text: String, position: CGPoint)] = []
        for y in stride(from: region.minY, to: region.maxY, by: step) {
            for x in stride(from: region.minX, to: region.maxX, by: step) {
                try Task.checkCancellation()
                let core = CGRect(x: x, y: y, width: step, height: step).intersection(region)
                let tile = core.insetBy(dx: -100, dy: -72).intersection(region)
                guard strokeBounds.contains(where: { $0.intersects(tile) }) else { continue }
                do {
                    let lines = try autoreleasepool {
                        guard let image = raster(tile, maximumPixels: 2400, draw: { renderer.draw(in: $0, record: false) }) else {
                            return [NoteOCR.Line]()
                        }
                        return try ocr.lines(in: image)
                    }
                    for line in lines {
                        let center = CGPoint(x: tile.minX + line.box.midX * tile.width,
                                             y: tile.minY + (1 - line.box.midY) * tile.height)
                        if core.contains(center) { recognized.append((line.text, center)) }
                    }
                } catch {
                    try Task.checkCancellation()
                    result.scanIncomplete = true
                }
            }
        }
        recognized.sort { ($0.position.y / 12).rounded() == ($1.position.y / 12).rounded()
            ? $0.position.x < $1.position.x : $0.position.y < $1.position.y }
        append(recognized.map(\.text).joined(separator: "\n"), source: source, to: &result)
    }

    private static func raster(_ rect: CGRect, maximumPixels: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        guard !rect.isNull, !rect.isEmpty, !rect.isInfinite else { return nil }
        let scale = min(3, maximumPixels / max(rect.width, rect.height))
        let size = CGSize(width: max(1, rect.width * scale), height: max(1, rect.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: -rect.minX, y: -rect.minY)
            draw(cg)
        }.cgImage
    }
}

nonisolated private final class NoteOCR {
    struct Line {
        let text: String
        let box: CGRect
    }

    private let request = VNRecognizeTextRequest()

    init() {
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if let supported = try? request.supportedRecognitionLanguages() {
            let preferred = (Locale.preferredLanguages + ["ko-KR", "en-US"]).compactMap { code in
                supported.first { $0 == code } ?? supported.first { $0.split(separator: "-").first == code.split(separator: "-").first }
            }
            var seen: Set<String> = []
            let unique = preferred.filter { seen.insert($0).inserted }
            if !unique.isEmpty { request.recognitionLanguages = Array(unique.prefix(3)) }
        }
    }

    func lines(in image: CGImage) throws -> [Line] {
        try Task.checkCancellation()
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.3 else { return nil }
            return Line(text: candidate.string, box: observation.boundingBox)
        }
    }
}
