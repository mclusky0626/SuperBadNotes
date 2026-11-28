import SwiftUI
import QuickLook

struct ChooseNoteAnchor: View {
    let source: URL
    let embedded: Bool
    let select: (NoteAnchor) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [LibraryItem] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List(items) { item in
                Button {
                    select(.note(item.url, embedded: embedded))
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(item.name, systemImage: "book.closed")
                        let folder = item.url.deletingLastPathComponent()
                        if folder.standardizedFileURL != AppPaths.documents.standardizedFileURL {
                            Text(AppPaths.relativePath(folder)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if !loaded { ProgressView() }
                else if items.isEmpty { ContentUnavailableView("연결할 다른 노트가 없어요", systemImage: "book.closed") }
            }
            .navigationTitle(embedded ? "노트 미리보기 넣기" : "노트 앵커 넣기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
            }
            .task {
                items = await Task.detached(priority: .userInitiated) {
                    LibraryStore.sorted(LibraryStore.scanAll(AppPaths.documents), by: .name)
                        .filter { $0.url.standardizedFileURL != source.standardizedFileURL }
                }.value
                loaded = true
            }
        }
    }
}

struct EditNoteWidget: View {
    @State private var widget: NoteWidget
    @State private var lines: String
    @State private var minutes: Int
    let save: (NoteWidget) -> Void
    @Environment(\.dismiss) private var dismiss

    init(widget: NoteWidget, save: @escaping (NoteWidget) -> Void) {
        _widget = State(initialValue: widget)
        _lines = State(initialValue: widget.entries.map(\.text).joined(separator: "\n"))
        _minutes = State(initialValue: max(1, widget.duration / 60))
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("이름", text: $widget.title)
                switch widget.kind {
                case .checklist:
                    Section("항목 · 한 줄에 하나") {
                        TextEditor(text: $lines).frame(minHeight: 130)
                    }
                case .timer:
                    Stepper("시간 \(minutes)분", value: $minutes, in: 1...180)
                case .counter:
                    TextField("숫자", value: $widget.count, format: .number).keyboardType(.numbersAndPunctuation)
                }
            }
            .navigationTitle(widget.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") {
                        if widget.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { widget.title = widget.kind.title }
                        if widget.kind == .checklist {
                            var previous = widget.entries
                            widget.entries = lines.split(whereSeparator: \.isNewline)
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }.prefix(12).map { text in
                                    if let index = previous.firstIndex(where: { $0.text == text }) { return previous.remove(at: index) }
                                    return NoteWidget.Entry(text: text)
                                }
                        } else if widget.kind == .timer, widget.duration != minutes * 60 {
                            widget.duration = minutes * 60
                            widget.remaining = widget.duration
                            widget.deadline = nil
                        } else if widget.kind == .counter {
                            widget.count = min(999999, max(-999999, widget.count))
                        }
                        save(widget)
                        dismiss()
                    }
                }
            }
        }
    }
}

struct OpenAnchorFile: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if QLPreviewController.canPreview(url as NSURL) {
                    AnchorFilePreview(url: url)
                } else {
                    ContentUnavailableView("이 파일을 미리 볼 수 없어요", systemImage: "doc",
                                           description: Text("공유 메뉴에서 이 파일을 지원하는 앱으로 보낼 수 있어요."))
                }
            }
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: url) }
            }
        }
    }
}

struct AnchorFilePreview: UIViewControllerRepresentable {
    let url: URL

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }

    func makeCoordinator() -> Coordinator { Coordinator(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}
