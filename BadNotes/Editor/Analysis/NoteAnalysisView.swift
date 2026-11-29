import SwiftUI

@Observable
final class NoteAnalysisCache {
    var revision: Int?
    var pages: [NoteAnalysisPage] = []
    var overview: NoteOverview?
    var overviewKey: String?
    /// 디스크에 저장해 둔 결과를 이미 읽었는지
    var loadedRecord = false
    /// 다시 분석: 저장된 결과를 무시하고 처음부터
    var forceFresh = false
}

struct NoteAnalysisView: View {
    let note: NoteDocument
    let cache: NoteAnalysisCache
    let openPage: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.overview
    @State private var runID = UUID()
    @State private var work: Work?
    @State private var scanError: String?
    @State private var aiMessage: String?
    @State private var search = ""
    @State private var question = ""
    @State private var answer: NoteAnswer?
    @State private var questionError = false
    @State private var questionTask: Task<Void, Never>?

    private enum Tab: String, CaseIterable {
        case overview = "개요"
        case pages = "페이지"
        case question = "질문"
    }

    private enum Work {
        case saving
        case scanning(Int, Int)
        case writing(Int, Int)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("분석 보기", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                if let work { progress(work) }
                if let scanError {
                    ContentUnavailableView("노트를 읽을 수 없어요", systemImage: "doc.badge.ellipsis",
                                           description: Text(scanError))
                } else {
                    switch tab {
                    case .overview: overview
                    case .pages: pages
                    case .question: questions
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("AI 노트 분석")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("다시 분석", systemImage: "arrow.clockwise", action: refresh)
                        .disabled(work != nil || questionTask != nil)
                }
            }
        }
        .task(id: runID) { await analyze(runID) }
        .onDisappear {
            questionTask?.cancel()
            questionTask = nil
        }
    }

    private func progress(_ work: Work) -> some View {
        Group {
            switch work {
            case .saving:
                ProgressView("현재 노트를 확인하는 중…")
            case .scanning(let completed, let total):
                ProgressView(value: Double(completed), total: Double(max(1, total))) {
                    Text("페이지 읽는 중 · \(completed)/\(total)")
                }
            case .writing(let completed, let total):
                if completed >= total {
                    ProgressView("전체 요약을 정리하는 중…")
                } else {
                    ProgressView(value: Double(completed), total: Double(max(1, total))) {
                        Text("핵심 내용 정리 중 · \(completed)/\(total)")
                    }
                }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    private var overview: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(note.title).font(.title2.weight(.semibold))
                    if !cache.pages.isEmpty {
                        let readable = cache.pages.count { !$0.blocks.isEmpty }
                        Text("\(cache.pages.count)쪽 · \(readable)쪽에서 텍스트 확인")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            if let overview = cache.overview {
                Section("전체 요약") {
                    Text(overview.summary).textSelection(.enabled)
                }
                if !overview.points.isEmpty {
                    Section("핵심 내용") {
                        ForEach(Array(overview.points.enumerated()), id: \.offset) { _, point in
                            Label(point, systemImage: "circle.fill")
                                .labelStyle(AnalysisBulletStyle())
                                .textSelection(.enabled)
                        }
                    }
                }
                if !overview.sections.isEmpty {
                    Section("주제별 구조") {
                        ForEach(overview.sections) { section in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.title).font(.headline)
                                Text(section.summary).font(.subheadline)
                                if section.pages.count == 1, let page = section.pages.first {
                                    Button { openPage(page) } label: {
                                        Label("\(page + 1)쪽 열기", systemImage: "arrow.up.right")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.borderless)
                                } else {
                                    Menu {
                                        ForEach(section.pages, id: \.self) { page in
                                            Button("\(page + 1)쪽 열기") { openPage(page) }
                                        }
                                    } label: {
                                        Label(sectionLabel(section.pages), systemImage: "arrow.up.right")
                                            .font(.caption.weight(.semibold))
                                    }
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            } else if let aiMessage {
                Section { Label(aiMessage, systemImage: "info.circle").foregroundStyle(.secondary) }
            }
            if cache.pages.contains(where: \.scanIncomplete) {
                Section {
                    Label("일부 페이지의 내용을 읽지 못했어요. 페이지 목록에서 확인할 수 있어요.",
                          systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                }
            }
            if !cache.pages.isEmpty {
                Section("페이지 구조") {
                    ForEach(cache.pages) { page in pageLink(page) }
                }
            }
        }
    }

    private var pages: some View {
        List {
            ForEach(cache.pages.filter { page in
                search.isEmpty || page.title.localizedStandardContains(search)
                    || page.blocks.contains { $0.text.localizedStandardContains(search) }
            }) { page in
                pageLink(page, query: search)
            }
        }
        .searchable(text: $search, prompt: "인식된 텍스트 검색")
        .overlay {
            if work == nil, !search.isEmpty,
               !cache.pages.contains(where: { $0.title.localizedStandardContains(search)
                   || $0.blocks.contains { $0.text.localizedStandardContains(search) } }) {
                ContentUnavailableView.search(text: search)
            }
        }
    }

    private func pageLink(_ page: NoteAnalysisPage, query: String = "") -> some View {
        NavigationLink {
            TranscriptPage(page: page, open: { openPage(page.id) })
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(page.id + 1)쪽").font(.caption.weight(.medium)).foregroundStyle(.tint)
                Text(page.title).font(.headline).lineLimit(2)
                if !query.isEmpty, let match = page.blocks.lazy.flatMap({ $0.text.split(whereSeparator: \.isNewline) })
                    .first(where: { String($0).localizedStandardContains(query) }) {
                    Text(match).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text(contentsLabel(page)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
        }
    }

    private var questions: some View {
        List {
            if let availability = NoteIntelligence.unavailableMessage {
                Section { Label(availability, systemImage: "info.circle").foregroundStyle(.secondary) }
            } else if cache.pages.contains(where: { !$0.blocks.isEmpty }) {
                Section {
                    TextField("이 노트에서 궁금한 점", text: $question, axis: .vertical)
                        .lineLimit(1...4)
                    Button("질문하기", systemImage: "arrow.up.circle.fill", action: ask)
                        .disabled(cleanQuestion.isEmpty || work != nil || questionTask != nil)
                }
                if questionTask != nil {
                    Section { ProgressView("노트에서 근거를 찾는 중…") }
                } else if questionError {
                    Section { Label("답변을 만들지 못했어요. 잠시 뒤 다시 시도해 주세요.", systemImage: "info.circle") }
                } else if let answer {
                    Section("답변") { Text(answer.text).textSelection(.enabled) }
                    if !answer.pages.isEmpty {
                        Section("근거 페이지") {
                            ForEach(answer.pages, id: \.self) { page in
                                Button { openPage(page) } label: { Label("\(page + 1)쪽 열기", systemImage: "arrow.up.right") }
                            }
                        }
                    }
                }
            } else if work == nil {
                Section { Text("질문에 사용할 텍스트를 찾지 못했어요.").foregroundStyle(.secondary) }
            }
        }
    }

    private var cleanQuestion: String {
        String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(420))
    }

    private func ask() {
        let prompt = cleanQuestion
        guard !prompt.isEmpty, questionTask == nil, NoteIntelligence.unavailableMessage == nil else { return }
        answer = nil
        questionError = false
        questionTask = Task {
            defer { questionTask = nil }
            let pages = cache.pages
            let evidence = await Task.detached(priority: .userInitiated) { NoteEvidence.passages(from: pages) }.value
            do {
                try Task.checkCancellation()
                let result = try await NoteIntelligence.answer(prompt, evidence: evidence)
                try Task.checkCancellation()
                answer = result
            } catch {
                if !Task.isCancelled { questionError = true }
            }
        }
    }

    private func refresh() {
        cache.revision = nil
        cache.pages = []
        cache.overview = nil
        cache.overviewKey = nil
        cache.forceFresh = true
        answer = nil
        questionError = false
        runID = UUID()
    }

    private func analyze(_ id: UUID) async {
        scanError = nil
        aiMessage = nil
        defer { if id == runID { work = nil } }
        if cache.revision != note.contentRevision {
            // 앱을 껐다 켜도 전에 읽은 페이지와 요약을 다시 씀
            if !cache.loadedRecord, !cache.forceFresh, let record = NoteAnalysisStore.load(for: note.url) {
                cache.pages = record.pages
                cache.overview = record.overview
                cache.overviewKey = record.overviewKey
            }
            cache.loadedRecord = true
            let reuse = cache.forceFresh ? [:] : Dictionary(cache.pages.filter { !$0.fingerprint.isEmpty }
                .map { ($0.fingerprint, $0) }, uniquingKeysWith: { first, _ in first })
            work = .saving
            // Saving should finish even if the analysis sheet is dismissed.
            let save = Task { await note.flush(reason: "AI 노트 분석") }
            await save.value
            guard !Task.isCancelled, id == runID else { return }
            guard !note.hasUnsavedChanges else {
                scanError = "변경 사항을 저장한 뒤 다시 분석해 주세요."
                return
            }
            let url = note.url
            let revision = note.contentRevision
            work = .scanning(0, note.pageCount)
            let scanner = Task.detached(priority: .userInitiated) {
                try NoteAnalysisScan.read(url, reuse: reuse) { completed, total in
                    Task { @MainActor in
                        guard id == runID, case .scanning(let current, _) = work, completed >= current else { return }
                        work = .scanning(completed, total)
                    }
                }
            }
            do {
                let pages = try await withTaskCancellationHandler {
                    try await scanner.value
                } onCancel: { scanner.cancel() }
                try Task.checkCancellation()
                guard id == runID else { return }
                guard revision == note.contentRevision else {
                    scanError = "분석 중에 노트가 바뀌었어요. 다시 분석해 주세요."
                    return
                }
                cache.pages = pages
                cache.revision = revision
                cache.forceFresh = false
            } catch {
                if !Task.isCancelled, id == runID { scanError = error.localizedDescription }
                return
            }
        }
        let pages = cache.pages
        let evidence = await Task.detached(priority: .userInitiated) { NoteEvidence.passages(from: pages) }.value
        guard id == runID else { return }
        let key = NoteAnalysisStore.overviewKey(evidence)
        // 글자가 그대로면 요약도 그대로 (필기 모양만 바뀐 경우 등)
        if cache.overview != nil, cache.overviewKey == key { return }
        cache.overview = nil
        cache.overviewKey = nil
        persist()
        guard cache.pages.contains(where: { !$0.blocks.isEmpty }) else {
            aiMessage = "요약할 수 있는 글자를 찾지 못했어요. 페이지 목록에서 필기와 이미지가 있는 쪽을 확인할 수 있어요."
            return
        }
        if let message = NoteIntelligence.unavailableMessage {
            aiMessage = message
            return
        }
        work = .writing(0, 1)
        do {
            try Task.checkCancellation()
            let result = try await NoteIntelligence.summarize(evidence) { done, total in
                if id == runID { work = .writing(done, total) }
            }
            try Task.checkCancellation()
            if id == runID {
                cache.overview = result
                cache.overviewKey = key
                persist()
            }
        } catch {
            if !Task.isCancelled, id == runID {
                aiMessage = "AI 요약을 만들지 못했어요. 페이지 목록에서 인식된 텍스트를 확인할 수 있어요."
            }
        }
    }

    private func persist() {
        NoteAnalysisStore.save(NoteAnalysisRecord(pages: cache.pages, overview: cache.overview,
                                                  overviewKey: cache.overviewKey), for: note.url)
    }

    private func sectionLabel(_ pages: [Int]) -> String {
        let numbers = pages.map { String($0 + 1) }.joined(separator: ", ")
        return "\(numbers)쪽"
    }

    private func contentsLabel(_ page: NoteAnalysisPage) -> String {
        let counts = [(page.inkCount, "획"), (page.memoCount, "메모지"), (page.imageCount, "이미지"),
                      (page.anchorCount, "앵커"), (page.widgetCount, "미니앱")]
        var parts = counts.compactMap { count, title in count > 0 ? "\(title) \(count)" : nil }
        if page.scanIncomplete { parts.append("일부 인식 실패") }
        if parts.isEmpty { return page.blocks.isEmpty ? "텍스트 없음" : "텍스트 있음" }
        return parts.joined(separator: " · ")
    }
}

private struct TranscriptPage: View {
    let page: NoteAnalysisPage
    let open: () -> Void

    var body: some View {
        List {
            if page.blocks.isEmpty {
                ContentUnavailableView("인식된 글자 없음", systemImage: "text.viewfinder")
            }
            if page.scanIncomplete {
                Label("이 페이지에서 일부 내용을 읽지 못했어요.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                Section(block.source) {
                    Text(block.text).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("\(page.id + 1)쪽")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("이 페이지 열기", systemImage: "arrow.up.right", action: open) }
        }
    }
}

private struct AnalysisBulletStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon.font(.system(size: 5)).foregroundStyle(.tint)
            configuration.title
        }
    }
}
