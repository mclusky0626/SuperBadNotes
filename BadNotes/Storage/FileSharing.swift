import SwiftUI
import PDFKit
import PencilKit

/// 공유할 사본을 임시 폴더에 만든다. 원본 파일은 건드리지 않는다.
nonisolated enum FileSharing {
    struct Item: Identifiable {
        let id = UUID()
        let url: URL
        let directory: URL
    }

    /// asPDF: 다른 앱에서도 열리는 PDF로. 아니면 BadNotes 원본 그대로 (.badnotes는 zip으로 묶음)
    static func prepare(_ source: URL, asPDF: Bool) throws -> Item {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BadNotes-Share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let format = NoteFormat.of(source)
        let name = source.deletingPathExtension().lastPathComponent
        do {
            let target: URL
            if asPDF && format.isBadNotes {
                target = directory.appendingPathComponent(name).appendingPathExtension("pdf")
                try NoteExport.writePDF(from: source, to: target)
            } else if format.isPackage {
                target = directory.appendingPathComponent("\(name).\(NotePackage.ext).zip")
                try NotePackage.archive(source, to: target)
            } else {
                target = directory.appendingPathComponent(name).appendingPathExtension(source.pathExtension)
                try NoteLoader.coordinatedRead(source).write(to: target, options: .atomic)
            }
            return Item(url: target, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

/// BadNotes 노트 → 다른 앱용 PDF (유리는 비슷한 그림으로 구워 넣음)
nonisolated enum NoteExport {
    enum ExportError: LocalizedError {
        case unreadableInk(String)
        var errorDescription: String? {
            switch self {
            case .unreadableInk(let why): "필기 데이터를 읽지 못해 만들 수 없어요 (\(why))"
            }
        }
    }

    static func writePDF(from source: URL, to target: URL) throws {
        let loaded = try NoteLoader.load(source)
        guard loaded.problems.isEmpty else { throw ExportError.unreadableInk(loaded.problems[0]) }
        if NotePackage.isPackage(source) {
            let document = try NotePackage.compose(loaded, bakeGlass: true)
            let temp = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: temp) }
            guard document.write(to: temp) else { throw PDFInkWriter.WriteError.writeFailed }
            guard let check = PDFDocument(url: temp), check.pageCount == document.pageCount else {
                throw PDFInkWriter.WriteError.verifyFailed("내보낸 PDF를 다시 열 수 없음")
            }
            try FileManager.default.moveItem(at: temp, to: target)
            return
        }
        try NoteLoader.coordinatedRead(source).write(to: target, options: .atomic)
        var pages: [Int: PageContent] = [:]
        for index in Set(loaded.drawings.keys).union(loaded.elements.keys) {
            pages[index] = PageContent(drawing: loaded.drawings[index] ?? PKDrawing(), elements: loaded.elements[index] ?? [])
        }
        if !pages.isEmpty {
            _ = try PDFInkWriter.apply(content: pages, images: loaded.images, to: target)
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
