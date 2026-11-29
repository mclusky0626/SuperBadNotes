//
//  WebCardAI.swift
//  BadNotes
//
//  웹 카드 코드를 Apple Intelligence(기기 안 모델)로 짓거나 고침.
//  카드 하나에 들어가는 작은 페이지라서 바깥 파일·라이브러리 없이 HTML·CSS·JS 세 칸으로만 받음.
//

import Foundation
import FoundationModels

enum WebCardAI {
    @Generable
    struct Page {
        @Guide(description: "Short card title in Korean, at most 24 characters.")
        var title: String
        @Guide(description: "HTML body content only. No <html>, <head>, <body>, <style> or <script> tags. No external resources.")
        var html: String
        @Guide(description: "CSS for the page. Fits a small card (about 420 by 360 points). Use system-ui font.")
        var css: String
        @Guide(description: "Plain JavaScript run after the HTML loads. No imports, no network requests. Empty if not needed.")
        var javascript: String
    }

    static var unavailableMessage: String? { NoteIntelligence.unavailableMessage }

    /// request: 무엇을 만들지 (한국어 그대로). current가 있으면 그 코드를 고침
    static func write(_ request: String, current: WebCardSource?) async throws -> (title: String, source: WebCardSource) {
        let session = LanguageModelSession(model: .default, instructions: """
        You write tiny self-contained interactive web pages that live inside a note card on iPad.
        Return HTML body markup, CSS and JavaScript separately. Never load external scripts, fonts, images or data.
        Never make network requests. Keep the code short, readable and working. Make it touch friendly.
        Use Korean for any visible text unless the user asks otherwise.
        """)
        var prompt = "Request: \(request)"
        if let current, !(current.html + current.css + current.javascript).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prompt += """

            Change this existing page to satisfy the request. Keep what still fits.
            Existing HTML:
            \(current.html.prefix(2400))
            Existing CSS:
            \(current.css.prefix(1600))
            Existing JavaScript:
            \(current.javascript.prefix(2400))
            """
        }
        let page = try await session.respond(to: prompt, generating: Page.self,
                                             options: GenerationOptions(temperature: 0.4, maximumResponseTokens: 2400)).content
        var source = WebCardSource()
        source.html = clean(page.html)
        source.css = clean(page.css)
        source.javascript = clean(page.javascript)
        return (page.title.trimmingCharacters(in: .whitespacesAndNewlines), source)
    }

    /// 모델이 가끔 붙이는 ``` 울타리를 걷어 냄
    static func clean(_ code: String) -> String {
        var lines = code.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
        if lines.last?.hasPrefix("```") == true { lines.removeLast() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
