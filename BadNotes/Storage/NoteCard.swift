import Foundation

nonisolated struct NoteAnchor: Codable, Hashable, Sendable {
    let title: String
    let path: String
    let bookmark: Data?
    let kind: Kind

    enum Kind: String, Codable, Sendable {
        case note, preview, file
    }

    static func note(_ url: URL, embedded: Bool) -> Self {
        Self(title: url.deletingPathExtension().lastPathComponent,
             path: AppPaths.relativePath(url), bookmark: try? url.bookmarkData(),
             kind: embedded ? .preview : .note)
    }

    static func copyFile(_ source: URL) throws -> Self {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
        let id = UUID().uuidString
        let folder = try AppPaths.ensure(files.appendingPathComponent(id, isDirectory: true))
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        do {
            var error: NSError?
            var result: Result<Void, Error> = .failure(CocoaError(.fileReadUnknown))
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &error) { url in
                result = Result { try FileManager.default.copyItem(at: url, to: destination) }
            }
            if let error { throw error }
            try result.get()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return Self(title: source.lastPathComponent, path: id + "/" + source.lastPathComponent,
                    bookmark: nil, kind: .file)
    }

    func resolve() -> URL? {
        let root = kind == .file ? Self.files : AppPaths.documents
        if kind != .file, let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               Self.exists(url, inside: root) { return url }
        }
        let url = root.appendingPathComponent(path)
        return Self.exists(url, inside: root) ? url : nil
    }

    private static let files = AppPaths.support.appendingPathComponent("AnchorFiles", isDirectory: true)

    private static func exists(_ url: URL, inside root: URL) -> Bool {
        url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root.resolvingSymlinksInPath().standardizedFileURL.path + "/")
            && (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }
}

nonisolated struct NoteWidget: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case checklist, timer, counter
        var id: Self { self }
        var title: String {
            switch self {
            case .checklist: "체크리스트"
            case .timer: "타이머"
            case .counter: "카운터"
            }
        }
        var icon: String {
            switch self {
            case .checklist: "checklist"
            case .timer: "timer"
            case .counter: "number"
            }
        }
    }

    struct Entry: Codable, Hashable, Sendable {
        var text: String
        var checked = false
    }

    var kind: Kind
    var title: String
    var entries: [Entry] = []
    var duration = 300
    var remaining = 300
    var deadline: Date?
    var count = 0

    func seconds(at now: Date) -> Int {
        guard let deadline else { return remaining }
        return Int(max(0, min(Double(duration), ceil(deadline.timeIntervalSince(now)))))
    }
}
