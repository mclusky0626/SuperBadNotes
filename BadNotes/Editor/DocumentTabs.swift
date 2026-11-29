//
//  DocumentTabs.swift
//  BadNotes
//
//  굿노트처럼 연 노트들을 위에 탭으로 늘어놓음. 누르면 그 노트로, ×로 탭 닫기.
//  탭 목록은 Documents 기준 상대 경로로 기억 (앱을 다시 켜도 남음)
//

import SwiftUI

enum OpenTabs {
    private static let key = "openTabs"
    static let limit = 10

    static func load() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        return paths.map { AppPaths.documents.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func save(_ urls: [URL]) {
        UserDefaults.standard.set(urls.map(AppPaths.relativePath), forKey: key)
    }

    /// 이미 있으면 그 자리 그대로, 없으면 지금 탭 바로 뒤에 넣음 (넘치면 오래된 쪽부터 뺌)
    static func adding(_ url: URL, to tabs: [URL], after current: URL?) -> [URL] {
        let key = url.standardizedFileURL
        if tabs.contains(where: { $0.standardizedFileURL == key }) { return tabs }
        var result = tabs
        let index = current.flatMap { c in result.firstIndex { $0.standardizedFileURL == c.standardizedFileURL } }
        result.insert(url, at: index.map { $0 + 1 } ?? result.count)
        while result.count > limit {
            guard let drop = result.firstIndex(where: { $0.standardizedFileURL != key && $0.standardizedFileURL != current?.standardizedFileURL })
            else { break }
            result.remove(at: drop)
        }
        return result
    }

    /// 탭을 닫으면 갈 곳: 오른쪽 이웃, 없으면 왼쪽
    static func neighbor(of url: URL, in tabs: [URL]) -> URL? {
        guard let index = tabs.firstIndex(where: { $0.standardizedFileURL == url.standardizedFileURL }) else { return nil }
        if index + 1 < tabs.count { return tabs[index + 1] }
        return index > 0 ? tabs[index - 1] : nil
    }
}

struct DocumentTabStrip: View {
    @Environment(ThemeStore.self) private var themes
    let tabs: [URL]
    let current: URL
    let onSelect: (URL) -> Void
    let onClose: (URL) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(tabs, id: \.self) { url in
                        tab(url)
                            .id(url)
                    }
                }
                .padding(.horizontal, 6)
            }
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: current) { _, url in withAnimation { proxy.scrollTo(url, anchor: .center) } }
        }
        .frame(height: 38)
        .glassEffect(themes.glass, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .padding(.horizontal, 6)
    }

    private func tab(_ url: URL) -> some View {
        let selected = url.standardizedFileURL == current.standardizedFileURL
        return HStack(spacing: 6) {
            Image(systemName: NoteFormat.of(url) == .badnote ? "doc.richtext" : "book.closed")
                .font(.system(size: 11, weight: .semibold))
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: 170)
            Button { onClose(url) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("\(url.deletingPathExtension().lastPathComponent) 탭 닫기")
        }
        .foregroundStyle(selected ? Color.primary : Color.secondary)
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 30)
        .background {
            if selected {
                Capsule().fill(themes.accent.opacity(0.18))
                    .overlay { Capsule().strokeBorder(themes.accent.opacity(0.35), lineWidth: 1) }
            }
        }
        .contentShape(Capsule())
        .onTapGesture { if !selected { onSelect(url) } }
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
