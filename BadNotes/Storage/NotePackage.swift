//
//  NotePackage.swift
//  BadNotes
//
//  .badnotes: 폴더형 노트 패키지 (파일 앱에서는 파일 하나로 보임).
//
//    manifest.json          형식 버전, 페이지 순서(페이지마다 고유 ID), 화이트보드 책갈피
//    background.pdf         페이지 바탕 (종이·표지·가져온 PDF). BadNotes 필기는 안 들어감
//    pages/<ID>.drawing     그 페이지 필기 (PKDrawing)
//    pages/<ID>.elements    텍스트 상자·메모지·사진·위젯 (JSON)
//    assets/<사진 ID>        사진 원본 (같은 사진은 한 번만)
//    cache/                 AI 분석, 서재 표지 그림 (지워도 다시 만듦)
//
//  저장은 바뀐 페이지 파일만 새로 씀: 임시 파일에 쓰고 다시 읽어 확인한 뒤 바꿔치기.
//  PDF 주석에 필기를 숨기지 않으니 PDFKit이 필기를 지우는 문제가 생길 수 없음.
//

import Foundation
import PDFKit
import PencilKit

nonisolated enum NotePackage {
    static let ext = "badnotes"
    static let version = 1

    struct Manifest: Codable {
        var format = "BadNotesPackage"
        var version = NotePackage.version
        var pages: [Page]
        var boardPlaces: [BoardPlace]?
        var modified: Date?

        struct Page: Codable, Equatable {
            var id: String
        }
    }

    enum PackageError: LocalizedError {
        case noManifest
        case unreadableManifest(String)
        case newerVersion(Int)
        case noBackground
        case pageOutOfRange(Int, Int)
        case missingImage(String)
        case verifyFailed(String)
        case notAPackage

        var errorDescription: String? {
            switch self {
            case .noManifest: "노트 목록(manifest.json)이 없음"
            case .unreadableManifest(let why): "노트 목록을 읽을 수 없음: \(why)"
            case .newerVersion(let v): "더 새 버전의 BadNotes에서 만든 노트예요 (형식 \(v)). 앱을 업데이트해 주세요."
            case .noBackground: "페이지 바탕(background.pdf)이 없음"
            case .pageOutOfRange(let p, let n): "\(p + 1)쪽이 없음 (전체 \(n)쪽)"
            case .missingImage(let id): "사진 원본이 없음 (\(id))"
            case .verifyFailed(let why): "저장한 노트 검증 실패: \(why)"
            case .notAPackage: "BadNotes 패키지가 아님"
            }
        }
    }

    static func isPackage(_ url: URL) -> Bool { url.pathExtension.lowercased() == ext }

    // MARK: 경로

    static func manifestURL(_ root: URL) -> URL { root.appendingPathComponent("manifest.json") }
    static func backgroundURL(_ root: URL) -> URL { root.appendingPathComponent("background.pdf") }
    static func pagesURL(_ root: URL) -> URL { root.appendingPathComponent("pages", isDirectory: true) }
    static func assetsURL(_ root: URL) -> URL { root.appendingPathComponent("assets", isDirectory: true) }
    static func cacheURL(_ root: URL) -> URL { root.appendingPathComponent("cache", isDirectory: true) }
    static func drawingURL(_ root: URL, _ id: String) -> URL { pagesURL(root).appendingPathComponent("\(id).drawing") }
    static func elementsURL(_ root: URL, _ id: String) -> URL { pagesURL(root).appendingPathComponent("\(id).elements") }
    static func assetURL(_ root: URL, _ id: String) -> URL { assetsURL(root).appendingPathComponent(safeName(id)) }

    /// 사진 ID를 파일 이름으로 (원래 16진수 해시라 그대로 나옴)
    private static func safeName(_ id: String) -> String {
        let allowed = id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return allowed.isEmpty ? "image" : String(allowed.prefix(80))
    }

    static func newID() -> String { UUID().uuidString.lowercased() }

    // MARK: 읽기

    static func readManifest(_ root: URL) throws -> Manifest {
        guard let data = try? Data(contentsOf: manifestURL(root)) else { throw PackageError.noManifest }
        let manifest: Manifest
        do { manifest = try JSONDecoder().decode(Manifest.self, from: data) } catch {
            throw PackageError.unreadableManifest(error.localizedDescription)
        }
        guard manifest.version <= version else { throw PackageError.newerVersion(manifest.version) }
        return manifest
    }

    /// 바탕 PDF 쪽수에 목록을 맞춤. 페이지를 붙이다 멈췄으면 남는 쪽에 새 ID를 줌 (그 쪽엔 아직 내용이 없음)
    static func reconcile(_ manifest: inout Manifest, pageCount: Int) throws {
        if manifest.pages.count < pageCount {
            manifest.pages += (manifest.pages.count..<pageCount).map { _ in Manifest.Page(id: newID()) }
        } else if manifest.pages.count > pageCount {
            throw PackageError.verifyFailed("바탕 \(pageCount)쪽 < 목록 \(manifest.pages.count)쪽")
        }
    }

    private static func background(_ root: URL) throws -> PDFDocument {
        guard let data = try? Data(contentsOf: backgroundURL(root), options: .alwaysMapped) else {
            throw PackageError.noBackground
        }
        guard let pdf = PDFDocument(data: data) else { throw NoteLoader.LoadError.unreadable }
        if pdf.isLocked { throw NoteLoader.LoadError.locked }
        return pdf
    }

    static func readDrawing(_ root: URL, _ id: String) throws -> PKDrawing? {
        let file = drawingURL(root, id)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let drawing = try PKDrawing(data: Data(contentsOf: file))
        return drawing.strokes.isEmpty ? nil : drawing
    }

    static func readElements(_ root: URL, _ id: String) throws -> [PageElement]? {
        let file = elementsURL(root, id)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let elements = try JSONDecoder().decode([PageElement].self, from: Data(contentsOf: file))
        return elements.isEmpty ? nil : elements
    }

    /// 화면용으로 엶: 바탕 PDF + 페이지별 필기·요소 + 쓰는 사진
    static func load(_ url: URL) throws -> LoadedNote {
        try coordinatedRead(url) { root in
            var manifest = try readManifest(root)
            let pdf = try background(root)
            try reconcile(&manifest, pageCount: pdf.pageCount)
            var drawings: [Int: PKDrawing] = [:]
            var elements: [Int: [PageElement]] = [:]
            var problems: [String] = []
            for (index, page) in manifest.pages.enumerated() {
                do {
                    if let drawing = try readDrawing(root, page.id) { drawings[index] = drawing }
                } catch { problems.append("\(index + 1)쪽 필기: \(error.localizedDescription)") }
                do {
                    if let list = try readElements(root, page.id) { elements[index] = list }
                } catch { problems.append("\(index + 1)쪽 요소: \(error.localizedDescription)") }
            }
            var images: [String: Data] = [:]
            for id in Set(elements.values.joined().compactMap(\.imageID)) {
                // 메모리 매핑: 사진이 많아도 그릴 때까지 메모리를 거의 안 씀
                if let data = try? Data(contentsOf: assetURL(root, id), options: .alwaysMapped) {
                    images[id] = data
                } else {
                    problems.append("사진 원본이 없음 (\(id))")
                }
            }
            // 화이트보드 책갈피는 목록에 두고, 화면용 문서에는 예전처럼 키워드로 넣어 줌
            if let places = manifest.boardPlaces, !places.isEmpty { try? BoardPlace.write(places, to: pdf) }
            return LoadedNote(pdf: pdf, drawings: drawings, elements: elements, images: images, problems: problems)
        }
    }

    /// 다른 곳(서재 표지, 노트 카드, AI 분석, PDF 내보내기)이 PDF 한 권처럼 읽을 수 있게
    /// 필기·요소를 주석으로 붙인 문서를 메모리에서 만듦 (파일은 안 건드림)
    static func compose(_ loaded: LoadedNote, bakeGlass: Bool) throws -> PDFDocument {
        let pdf = loaded.pdf
        for index in 0..<pdf.pageCount {
            guard let page = pdf.page(at: index) else { continue }
            let geometry = PageGeometry(page: page)
            if let list = loaded.elements[index], !list.isEmpty {
                page.addAnnotation(try ElementAnnotation(elements: list, images: loaded.images,
                                                         geometry: geometry, bakeGlass: bakeGlass))
            }
            if let drawing = loaded.drawings[index], !drawing.strokes.isEmpty {
                page.addAnnotation(try InkAnnotation(drawing: drawing, geometry: geometry, bakeGlass: bakeGlass))
            }
        }
        return pdf
    }

    // MARK: 만들기

    /// 새 노트북·화이트보드 PDF 데이터로 패키지를 만듦
    static func create(at url: URL, pdfData: Data) throws {
        guard let pdf = PDFDocument(data: pdfData) else { throw NoteLoader.LoadError.unreadable }
        try create(at: url, from: LoadedNote(pdf: pdf, drawings: [:], problems: []))
    }

    /// 화면용 문서(필기 주석을 뗀 PDF)와 필기·요소로 새 패키지를 만듦. url에는 아무것도 없어야 함.
    /// 다 만든 뒤 다시 열어서 쪽마다 내용 수가 같은지 확인하고, 다르면 지우고 실패
    static func create(at url: URL, from loaded: LoadedNote) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: url.deletingLastPathComponent(), create: true)
        defer { try? fm.removeItem(at: staging) }
        let root = staging.appendingPathComponent(url.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: pagesURL(root), withIntermediateDirectories: true)
        try fm.createDirectory(at: assetsURL(root), withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheURL(root), withIntermediateDirectories: true)

        // 바탕: 책갈피 키워드를 뺀 사본 (책갈피는 목록으로)
        let places = BoardPlace.load(from: loaded.pdf)
        guard let data = loaded.pdf.dataRepresentation(), let background = PDFDocument(data: data) else {
            throw PDFInkWriter.WriteError.writeFailed
        }
        try BoardPlace.write([], to: background)
        guard background.write(to: backgroundURL(root)) else { throw PDFInkWriter.WriteError.writeFailed }
        guard let check = PDFDocument(url: backgroundURL(root)), check.pageCount == loaded.pdf.pageCount else {
            throw PackageError.verifyFailed("바탕 PDF를 다시 열 수 없음")
        }

        var manifest = Manifest(pages: (0..<loaded.pdf.pageCount).map { _ in .init(id: newID()) })
        manifest.boardPlaces = places.isEmpty ? nil : places
        manifest.modified = Date()
        for (index, page) in manifest.pages.enumerated() {
            if let drawing = loaded.drawings[index], !drawing.strokes.isEmpty {
                try drawing.dataRepresentation().write(to: drawingURL(root, page.id))
            }
            if let list = loaded.elements[index], !list.isEmpty {
                try JSONEncoder().encode(list).write(to: elementsURL(root, page.id))
            }
        }
        for id in Set(loaded.elements.values.joined().compactMap(\.imageID)) {
            guard let image = loaded.images[id] else { throw PackageError.missingImage(id) }
            try image.write(to: assetURL(root, id))
        }
        try JSONEncoder().encode(manifest).write(to: manifestURL(root))

        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing,
                                                         error: &coordinationError) { target in
            do { try fm.moveItem(at: root, to: target) } catch { failure = error }
        }
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }

        // 다시 열어서 쪽마다 확인
        do {
            let reopened = try load(url)
            guard reopened.problems.isEmpty, reopened.pdf.pageCount == loaded.pdf.pageCount else {
                throw PackageError.verifyFailed(reopened.problems.first ?? "쪽수가 다름")
            }
            for index in 0..<loaded.pdf.pageCount {
                let strokes = (loaded.drawings[index]?.strokes.count ?? 0, reopened.drawings[index]?.strokes.count ?? 0)
                let items = (loaded.elements[index]?.count ?? 0, reopened.elements[index]?.count ?? 0)
                guard strokes.0 == strokes.1, items.0 == items.1 else {
                    throw PackageError.verifyFailed("\(index + 1)쪽 내용 수가 다름")
                }
            }
        } catch {
            try? fm.removeItem(at: url)
            throw error
        }
    }

    // MARK: 저장 (바뀐 페이지만)

    /// PDFInkWriter.apply와 같은 약속: nil인 종류는 손대지 않음, 비어 있으면 지움, appending은 맨 뒤에 붙일 페이지.
    /// liveImages: 노트 전체에서 쓰는 사진 ID. 주면 안 쓰는 사진 파일을 정리함
    static func apply(content pages: [Int: PageContent], images: [String: Data], appending newPages: [Data] = [],
                      pageSizes: [Int: CGSize] = [:], boardPlaces: [BoardPlace]? = nil,
                      liveImages: Set<String>? = nil, to url: URL) throws -> PDFInkWriter.Report {
        let start = Date()
        return try coordinatedWrite(url) { root in
            let fm = FileManager.default
            var manifest = try readManifest(root)
            var bytes = 0

            // 1. 바탕 PDF: 페이지 붙이기·화이트보드 크기. 아니면 필요할 때만 쪽수를 맞춰 봄
            if !newPages.isEmpty || !pageSizes.isEmpty {
                bytes += try rewriteBackground(root, manifest: &manifest) { document, _ in
                    for (index, size) in pageSizes {
                        guard let page = document.page(at: index) else { continue }
                        let box = CGRect(origin: .zero, size: size)
                        page.setBounds(box, for: .mediaBox)
                        page.setBounds(box, for: .cropBox)
                    }
                    var sources: [PDFDocument] = []
                    for pageData in newPages {
                        guard let source = PDFDocument(data: pageData), let page = source.page(at: 0) else {
                            throw PDFInkWriter.WriteError.unreadable
                        }
                        sources.append(source)
                        document.insert(page, at: document.pageCount)
                    }
                    return sources
                }
            } else if let last = pages.keys.max(), last >= manifest.pages.count {
                let count = PDFDocument(url: backgroundURL(root))?.pageCount ?? 0
                try reconcile(&manifest, pageCount: count)
            }

            // 2. 사진 원본 먼저 (페이지가 가리키는 사진이 파일에 없는 순간이 없게)
            try fm.createDirectory(at: assetsURL(root), withIntermediateDirectories: true)
            for id in Set(pages.values.flatMap { $0.elements ?? [] }.compactMap(\.imageID)) {
                let file = assetURL(root, id)
                guard !fm.fileExists(atPath: file.path) else { continue }
                guard let data = images[id] else { throw PackageError.missingImage(id) }
                try commit(data, to: file) { guard $0 == data else { throw PackageError.verifyFailed("사진 파일이 다름") } }
                bytes += data.count
            }

            // 3. 바뀐 페이지 파일만. 임시 파일에 쓰고 다시 읽어 확인한 뒤 바꿔치기
            try fm.createDirectory(at: pagesURL(root), withIntermediateDirectories: true)
            for (index, content) in pages.sorted(by: { $0.key < $1.key }) {
                guard index >= 0, index < manifest.pages.count else {
                    throw PackageError.pageOutOfRange(index, manifest.pages.count)
                }
                let id = manifest.pages[index].id
                if let drawing = content.drawing {
                    let file = drawingURL(root, id)
                    keepUnreadable(file) { _ = try PKDrawing(data: $0) }
                    if drawing.strokes.isEmpty {
                        try removeIfPresent(file)
                    } else {
                        let data = drawing.dataRepresentation()
                        try commit(data, to: file) { saved in
                            let count = try PKDrawing(data: saved).strokes.count
                            guard count == drawing.strokes.count else {
                                throw PackageError.verifyFailed("\(index + 1)쪽 획 수 \(count) ≠ \(drawing.strokes.count)")
                            }
                        }
                        bytes += data.count
                    }
                }
                if let list = content.elements {
                    let file = elementsURL(root, id)
                    keepUnreadable(file) { _ = try JSONDecoder().decode([PageElement].self, from: $0) }
                    if list.isEmpty {
                        try removeIfPresent(file)
                    } else {
                        let data = try JSONEncoder().encode(list)
                        try commit(data, to: file) { saved in
                            let read = try JSONDecoder().decode([PageElement].self, from: saved)
                            guard read.count == list.count else {
                                throw PackageError.verifyFailed("\(index + 1)쪽 요소 수 \(read.count) ≠ \(list.count)")
                            }
                            for (a, b) in zip(read, list) where a.attachedInk != b.attachedInk {
                                throw PackageError.verifyFailed("\(index + 1)쪽 메모지 필기가 다름")
                            }
                        }
                        bytes += data.count
                    }
                }
            }

            // 4. 목록
            if let boardPlaces { manifest.boardPlaces = boardPlaces.isEmpty ? nil : boardPlaces }
            manifest.modified = Date()
            let data = try JSONEncoder().encode(manifest)
            try commit(data, to: manifestURL(root)) { _ = try JSONDecoder().decode(Manifest.self, from: $0) }
            bytes += data.count

            // 5. 안 쓰는 사진 정리
            if let liveImages {
                let live = Set(liveImages.map(safeName))
                for file in (try? fm.contentsOfDirectory(at: assetsURL(root), includingPropertiesForKeys: nil)) ?? []
                where !live.contains(file.lastPathComponent) && !file.lastPathComponent.hasPrefix(".") {
                    try? fm.removeItem(at: file)
                }
            }
            touch(root)
            return PDFInkWriter.Report(pages: pages.count + newPages.count, bytes: bytes,
                                       seconds: Date().timeIntervalSince(start))
        }
    }

    /// 노트북 표지를 바꿈 (없으면 맨 앞에 넣음). 표지 위 필기는 같은 페이지 ID라 그대로 따라감.
    /// 표지를 새로 넣었으면 true (페이지 번호가 하나씩 밀림)
    static func replaceCover(of url: URL, with cover: CoverStyle, title: String) throws -> Bool {
        try? BackupStore.snapshot(url, reason: "cover")
        return try coordinatedWrite(url) { root in
            var manifest = try readManifest(root)
            var inserted = false
            _ = try rewriteBackground(root, manifest: &manifest) { document, manifest -> [PDFDocument] in
                guard let first = document.page(at: 0) else { throw PDFInkWriter.WriteError.unreadable }
                if PaperSpec.isBoard(document.documentAttributes) {
                    throw PackageError.verifyFailed("화이트보드에는 표지를 넣을 수 없음")
                }
                let hadCover = PaperSpec.hasCover(document.documentAttributes)
                let size = PageGeometry(page: first).canvasSize
                guard let source = PDFDocument(data: PaperRenderer.coverPDF(cover, title: title, size: size)),
                      let page = source.page(at: 0) else { throw PDFInkWriter.WriteError.unreadable }
                if hadCover {
                    document.removePage(at: 0)
                } else {
                    manifest.pages.insert(.init(id: newID()), at: 0)
                    inserted = true
                }
                document.insert(page, at: 0)
                var attributes = document.documentAttributes ?? [:]
                var keywords = PaperSpec.keywords(attributes).filter { !$0.hasPrefix(PaperSpec.coverPrefix) }
                if !keywords.contains("BadNotes") { keywords.insert("BadNotes", at: 0) }
                keywords.append("\(PaperSpec.coverPrefix)\(cover.rawValue)")
                attributes[PDFDocumentAttribute.keywordsAttribute] = keywords
                document.documentAttributes = attributes
                return [source]
            }
            manifest.modified = Date()
            let data = try JSONEncoder().encode(manifest)
            try commit(data, to: manifestURL(root)) { _ = try JSONDecoder().decode(Manifest.self, from: $0) }
            touch(root)
            return inserted
        }
    }

    /// 바탕 PDF를 고쳐 씀. edit 뒤 쪽수가 목록과 같아야 함 (목록도 edit 안에서 맞춰 둠)
    private static func rewriteBackground(_ root: URL, manifest: inout Manifest,
                                          edit: (PDFDocument, inout Manifest) throws -> [PDFDocument]) throws -> Int {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: backgroundURL(root)), let document = PDFDocument(data: data) else {
            throw PackageError.noBackground
        }
        if document.isLocked { throw PDFInkWriter.WriteError.locked }
        try reconcile(&manifest, pageCount: document.pageCount)
        let before = document.pageCount
        let sources = try edit(document, &manifest)
        // edit에서 붙인 페이지만큼 목록에도 새 ID (표지처럼 edit이 직접 맞춘 경우는 이미 같음)
        if manifest.pages.count < document.pageCount, document.pageCount > before {
            manifest.pages += (manifest.pages.count..<document.pageCount).map { _ in .init(id: newID()) }
        }
        guard manifest.pages.count == document.pageCount else {
            throw PackageError.verifyFailed("바탕 \(document.pageCount)쪽 ≠ 목록 \(manifest.pages.count)쪽")
        }
        let temp = root.appendingPathComponent(".background-\(UUID().uuidString.prefix(8)).pdf")
        defer { try? fm.removeItem(at: temp) }
        guard document.write(to: temp) else { throw PDFInkWriter.WriteError.writeFailed }
        guard let check = PDFDocument(url: temp), check.pageCount == document.pageCount else {
            throw PackageError.verifyFailed("새 바탕 PDF를 다시 열 수 없음")
        }
        let bytes = (try? temp.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard rename(temp.path, backgroundURL(root).path) == 0 else {
            throw PDFInkWriter.WriteError.replaceFailed(String(cString: strerror(errno)))
        }
        withExtendedLifetime(sources) {}
        return bytes
    }

    // MARK: 공유

    /// 공유용 zip (파일 앱의 '압축'과 같은 방식). 다른 기기의 BadNotes에서 가져오면 다시 패키지로 풂
    static func archive(_ url: URL, to target: URL) throws {
        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: .forUploading,
                                                         error: &coordinationError) { zip in
            do { try FileManager.default.copyItem(at: zip, to: target) } catch { failure = error }
        }
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }
    }

    /// 받은 zip을 풀어서 folder에 새 패키지로. 열어 볼 수 있는지 확인한 뒤 돌려줌
    static func unarchive(_ zip: URL, into folder: URL, uniqueURL: (String) -> URL) throws -> URL {
        let fm = FileManager.default
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? fm.removeItem(at: staging) }
        try ZipReader.extract(Data(contentsOf: zip, options: .alwaysMapped), to: staging)
        // 안에 "<이름>.badnotes/" 폴더가 있거나, 바로 manifest.json이 있음
        var root = staging
        if !fm.fileExists(atPath: manifestURL(staging).path) {
            let children = (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? []
            guard let inner = children.first(where: { fm.fileExists(atPath: manifestURL($0).path) }) else {
                throw PackageError.notAPackage
            }
            root = inner
        }
        _ = try readManifest(root)
        var name = root == staging ? zip.deletingPathExtension().lastPathComponent : root.lastPathComponent
        while ["badnotes", "zip"].contains((name as NSString).pathExtension.lowercased()) {
            name = (name as NSString).deletingPathExtension
        }
        let target = uniqueURL(name.isEmpty ? "받은 노트" : name)
        try fm.moveItem(at: root, to: target)
        do {
            let loaded = try load(target)
            guard loaded.problems.isEmpty else { throw PackageError.verifyFailed(loaded.problems[0]) }
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
        return target
    }

    // MARK: 도구

    private static func coordinatedRead<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error> = .failure(PackageError.notAPackage)
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { root in
            result = Result { try body(root) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    private static func coordinatedWrite<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error> = .failure(PackageError.notAPackage)
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [], error: &coordinationError) { root in
            result = Result { try body(root) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    /// 임시 파일에 쓰고 → 다시 읽어서 check → 통과하면 같은 폴더 안에서 rename (중간 상태 없음)
    private static func commit(_ data: Data, to file: URL, check: (Data) throws -> Void) throws {
        let temp = file.deletingLastPathComponent()
            .appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
        do {
            try data.write(to: temp)
            try check(try Data(contentsOf: temp))
            guard rename(temp.path, file.path) == 0 else {
                throw PDFInkWriter.WriteError.replaceFailed(String(cString: strerror(errno)))
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// 덮어쓰기 전에 원래 파일을 못 읽으면 옆에 남겨 둠 (나중에 살릴 수 있게)
    private static func keepUnreadable(_ file: URL, decode: (Data) throws -> Void) {
        guard let data = try? Data(contentsOf: file) else { return }
        if (try? decode(data)) == nil {
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(AppPaths.timestamp())"))
            Log.warn("읽을 수 없던 페이지 파일을 따로 남겨 둠: \(file.lastPathComponent)")
        }
    }

    private static func removeIfPresent(_ file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    /// 안쪽 파일만 바뀌면 폴더 수정 시각이 안 바뀔 수 있어서 직접 (서재 정렬·표지 그림 갱신용)
    static func touch(_ root: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: root.path)
    }
}
