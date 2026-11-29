import CryptoKit
import Foundation

/// AI 노트 분석 결과를 노트마다 저장해 둠.
/// 페이지는 지문이 같으면 다시 읽지 않고, 요약은 읽은 글자가 같으면 다시 만들지 않음
nonisolated struct NoteAnalysisRecord: Codable, Sendable {
    var version = NoteAnalysisStore.version
    var pages: [NoteAnalysisPage] = []
    var overview: NoteOverview?
    /// 요약을 만들 때 쓴 글자의 지문
    var overviewKey: String?
}

nonisolated enum NoteAnalysisStore {
    static let version = 1

    static var folder: URL { AppPaths.support.appendingPathComponent("Analysis", isDirectory: true) }

    static func url(for note: URL) -> URL {
        folder.appendingPathComponent(AppPaths.key(for: note) + ".json")
    }

    static func load(for note: URL) -> NoteAnalysisRecord? {
        guard let data = try? Data(contentsOf: url(for: note)),
              let record = try? JSONDecoder().decode(NoteAnalysisRecord.self, from: data),
              record.version == version else { return nil }
        return record
    }

    static func save(_ record: NoteAnalysisRecord, for note: URL) {
        do {
            try AppPaths.ensure(folder, excludeFromBackup: true)
            try JSONEncoder().encode(record).write(to: url(for: note), options: .atomic)
        } catch {
            Log.warn("AI 분석 결과 저장 실패: \(error.localizedDescription)")
        }
    }

    /// 요약에 들어가는 글자(쪽 번호 포함) 전체의 지문
    static func overviewKey(_ evidence: [NoteEvidence]) -> String {
        var hasher = SHA256()
        for passage in evidence {
            hasher.update(data: Data(passage.labelled.utf8))
            hasher.update(data: Data([0]))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
