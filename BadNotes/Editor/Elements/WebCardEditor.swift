import SwiftUI

struct WebCardEditor: View {
    private enum Mode: String, CaseIterable { case address = "웹 주소", code = "직접 코딩" }
    private enum Language: String, CaseIterable { case html = "HTML", css = "CSS", js = "JavaScript" }

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var address: String
    @State private var source: WebCardSource
    @State private var mode: Mode
    @State private var language = Language.html
    @State private var aiRequest = ""
    @State private var aiWorking = false
    @State private var aiError: String?
    let saving: Bool
    let save: (NoteAnchor) -> Void

    init(anchor: NoteAnchor? = nil, save: @escaping (NoteAnchor) -> Void) {
        _title = State(initialValue: anchor?.title ?? "")
        _address = State(initialValue: anchor?.path ?? "")
        _source = State(initialValue: anchor?.webSource ?? WebCardSource())
        _mode = State(initialValue: anchor?.webSource == nil ? .address : .code)
        saving = anchor != nil
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("종류", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("카드 이름", text: $title)
                if mode == .address {
                    Section {
                        TextField("https://example.com", text: $address)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } footer: {
                        if !address.isEmpty, WebCardSource.url(address) == nil {
                            Text("HTTPS 웹 주소를 입력해 주세요.")
                        }
                    }
                } else {
                    aiSection
                    Section {
                        Picker("언어", selection: $language) {
                            ForEach(Language.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        TextEditor(text: activeCode)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 220)
                            .accessibilityLabel(language.rawValue + " 코드")
                    } footer: {
                        Text("카드가 화면에 보이면 저장한 코드가 자동으로 실행돼요.")
                    }
                }
            }
            .navigationTitle(saving ? "웹 카드 편집" : "웹 카드 넣기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "저장" : "넣기") {
                        if let anchor {
                            save(anchor)
                            dismiss()
                        }
                    }
                    .disabled(anchor == nil)
                }
            }
        }
    }

    // MARK: AI로 만들기

    private var hasCode: Bool {
        !(source.html + source.css + source.javascript).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var aiSection: some View {
        Section {
            if let unavailable = WebCardAI.unavailableMessage {
                Label(unavailable, systemImage: "info.circle").foregroundStyle(.secondary)
            } else {
                TextField(hasCode ? "어떻게 고칠까요? 예: 버튼을 파란색으로, 기록 초기화 버튼 추가"
                                  : "무엇을 만들까요? 예: 영단어 플래시카드, 25분 공부 타이머",
                          text: $aiRequest, axis: .vertical)
                    .lineLimit(1...4)
                    .disabled(aiWorking)
                Button {
                    runAI()
                } label: {
                    HStack {
                        if aiWorking { ProgressView().padding(.trailing, 4) }
                        Label(aiWorking ? "코드 쓰는 중…" : (hasCode ? "AI로 고치기" : "AI로 만들기"), systemImage: "sparkles")
                    }
                }
                .disabled(aiWorking || aiRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let aiError {
                    Text(aiError).font(.footnote).foregroundStyle(.red)
                }
            }
        } header: {
            Text("AI")
        } footer: {
            Text("기기 안의 Apple Intelligence가 HTML·CSS·JavaScript를 써요. 만든 코드는 아래에서 직접 고칠 수 있어요.")
        }
    }

    private func runAI() {
        let request = aiRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        aiWorking = true
        aiError = nil
        let current = hasCode ? source : nil
        Task {
            defer { aiWorking = false }
            do {
                let result = try await WebCardAI.write(request, current: current)
                guard !(result.source.html + result.source.css + result.source.javascript).isEmpty else {
                    aiError = "코드를 만들지 못했어요. 조금 더 구체적으로 적어 보세요."
                    return
                }
                source = result.source
                if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = result.title }
                aiRequest = ""
                language = .html
            } catch {
                aiError = "AI가 코드를 쓰지 못했어요: \(error.localizedDescription)"
            }
        }
    }

    private var activeCode: Binding<String> {
        switch language {
        case .html: $source.html
        case .css: $source.css
        case .js: $source.javascript
        }
    }

    private var anchor: NoteAnchor? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if mode == .address {
            guard let url = WebCardSource.url(address) else { return nil }
            return .website(title: name.isEmpty ? (url.host ?? "웹페이지") : name, url: url)
        }
        let code = [source.html, source.css, source.javascript]
        guard code.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        return .webpage(title: name.isEmpty ? "직접 만든 웹페이지" : name, source: source)
    }
}
