//
//  HandwritingText.swift
//  BadNotes
//
//  손글씨 → 텍스트: 올가미로 고른 획을 흰 바탕에 그려서 기기 안 글자 인식(Vision)으로 읽음.
//

import UIKit
import PencilKit
import Vision

nonisolated enum HandwritingText {
    struct Result: Sendable {
        /// 위에서 아래 줄 순서, 줄바꿈으로 이음
        let text: String
        /// 한 줄 글자 높이 (페이지 pt). 글자 크기를 정하는 데 씀
        let lineHeight: CGFloat
    }

    static func recognize(_ strokes: [PKStroke]) throws -> Result? {
        let drawing = PKDrawing(strokes: strokes)
        let bounds = drawing.bounds.insetBy(dx: -12, dy: -12)
        guard bounds.width > 4, bounds.height > 4 else { return nil }
        // 인식이 잘 되게 글자 높이가 넉넉하도록 키워서 그림 (긴 변 최대 3000px)
        let scale = min(4, 3000 / max(bounds.width, bounds.height))
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            // 색이 연해도 잘 읽히게 검은색으로
            let dark = PKDrawing(strokes: strokes.map { stroke in
                var copy = stroke
                copy.ink = PKInk(stroke.ink.inkType == .marker ? .pen : stroke.ink.inkType, color: .black)
                return copy
            })
            InkRenderer.draw(dark, in: cg, transform: CGAffineTransform(scaleX: scale, y: scale)
                .translatedBy(x: -bounds.minX, y: -bounds.minY))
        }
        guard let cgImage = image.cgImage else { return nil }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if let supported = try? request.supportedRecognitionLanguages() {
            let wanted = (Locale.preferredLanguages + ["ko-KR", "en-US"]).compactMap { code in
                supported.first { $0 == code } ?? supported.first { $0.split(separator: "-").first == code.split(separator: "-").first }
            }
            var seen: Set<String> = []
            let unique = wanted.filter { seen.insert($0).inserted }
            if !unique.isEmpty { request.recognitionLanguages = Array(unique.prefix(3)) }
        }
        try VNImageRequestHandler(cgImage: cgImage).perform([request])
        let lines = (request.results ?? []).compactMap { observation -> (String, CGRect)? in
            guard let best = observation.topCandidates(1).first else { return nil }
            return (best.string, observation.boundingBox)
        }
        guard !lines.isEmpty else { return nil }
        // Vision 좌표는 아래가 0 → 위에서 아래로
        let ordered = lines.sorted { $0.1.midY > $1.1.midY }
        let heights = ordered.map { $0.1.height * size.height / scale }.sorted()
        return Result(text: ordered.map(\.0).joined(separator: "\n"), lineHeight: heights[heights.count / 2])
    }
}
