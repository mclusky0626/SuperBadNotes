import UniformTypeIdentifiers

/// BadNotes 파일 종류 (Info.plist의 UTExportedTypeDeclarations와 짝)
nonisolated enum NoteTypes {
    /// .badnote: 속은 PDF 한 파일
    static let badnote = UTType(exportedAs: "com.geonu9xpy.badnote", conformingTo: .pdf)
    /// .badnotes: 폴더형 패키지 (파일 앱에서 파일 하나로 보임)
    static let badnotes = UTType(exportedAs: "com.geonu9xpy.badnotes", conformingTo: .package)

    /// 서재로 가져올 수 있는 것 (zip은 공유받은 .badnotes)
    static var importable: [UTType] { [.pdf, badnote, badnotes, .zip] }
}
