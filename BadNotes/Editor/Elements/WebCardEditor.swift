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
