import SwiftUI
import PencilKit

/// 공유할 사본을 임시 폴더에 만든다. 원본 파일은 건드리지 않는다.
nonisolated enum FileSharing {
    struct Item: Identifiable {
        let id = UUID()
        let url: URL
        let directory: URL
    }

    static func prepare(_ source: URL, asPDF: Bool) throws -> Item {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BadNotes-Share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let convert = asPDF && NoteFormat.of(source) == .badnote
        let ext = convert ? "pdf" : source.pathExtension
        let target = directory.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(ext)
        do {
            try NoteLoader.coordinatedRead(source).write(to: target, options: .atomic)
            if convert {
                let loaded = try NoteLoader.load(target)
                guard loaded.problems.isEmpty else {
                    throw NSError(domain: "BadNotes.Share", code: 1, userInfo: [NSLocalizedDescriptionKey: "필기 데이터를 읽지 못해 PDF를 만들 수 없어요."])
                }
                var pages: [Int: PageContent] = [:]
                for index in Set(loaded.drawings.keys).union(loaded.elements.keys) {
                    pages[index] = PageContent(drawing: loaded.drawings[index] ?? PKDrawing(),
                                               elements: loaded.elements[index] ?? [])
                }
                if !pages.isEmpty {
                    _ = try PDFInkWriter.apply(content: pages, images: loaded.images, to: target)
                }
            }
            return Item(url: target, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

struct FileShareSheet: UIViewControllerRepresentable {
    let item: FileSharing.Item

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [item.url], applicationActivities: nil)
        let directory = item.directory
        controller.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: directory)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
