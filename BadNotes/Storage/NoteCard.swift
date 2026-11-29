import Foundation

nonisolated struct NoteAnchor: Codable, Hashable, Sendable {
    let title: String
    let path: String
    let bookmark: Data?
    let kind: Kind
    var webSource: WebCardSource? = nil

    enum Kind: String, Codable, Sendable {
        case note, preview, file, web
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

    static func website(title: String, url: URL) -> Self {
        Self(title: title, path: url.absoluteString, bookmark: nil, kind: .web)
    }

    static func webpage(title: String, source: WebCardSource) -> Self {
        Self(title: title, path: "", bookmark: nil, kind: .web, webSource: source)
    }

    var webURL: URL? { kind == .web && webSource == nil ? WebCardSource.url(path) : nil }

    func resolve() -> URL? {
        guard kind != .web else { return nil }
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

nonisolated struct WebCardSource: Codable, Hashable, Sendable {
    var html = ""
    var css = ""
    var javascript = ""

    static func url(_ input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        let withScheme = value.contains("://") ? value : "https://" + value
        guard let url = URL(string: withScheme), allows(url), url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func allows(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
    }

    var document: String {
        // Base64 keeps edited CSS and JS intact even when they contain HTML closing tags.
        let css = Data(css.utf8).base64EncodedString()
        let js = Data(javascript.utf8).base64EncodedString()
        return html + """

        <script>
        (() => {
          const decode = (source) => new TextDecoder().decode(Uint8Array.from(atob(source), c => c.charCodeAt(0)));
          if (document.head && !document.querySelector('meta[name="viewport"]')) {
            const viewport = document.createElement('meta');
            viewport.name = 'viewport';
            viewport.content = 'width=device-width, initial-scale=1';
            document.head.append(viewport);
          }
          const style = document.createElement('style');
          style.textContent = decode('\(css)');
          (document.head || document.documentElement).append(style);
          const script = document.createElement('script');
          script.textContent = decode('\(js)');
          (document.body || document.documentElement).append(script);
        })();
        </script>
        """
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
