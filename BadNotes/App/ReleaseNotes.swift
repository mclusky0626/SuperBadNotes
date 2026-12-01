import SwiftUI

struct AppRelease: Identifiable {
    struct Change {
        let icon: String
        let title: String
        let detail: String
    }

    let version: String
    let changes: [Change]
    var id: String { version }

    static let history = [
        AppRelease(version: "1.7.0", changes: [
            Change(icon: "shippingbox", title: "새 노트 형식 .badnotes",
                   detail: "노트북을 만들 때 ‘BadNotes 패키지 (.badnotes)’를 고를 수 있어요. 바뀐 페이지만 저장해서 빠르고, 한 페이지가 망가져도 다른 페이지는 안전해요. 사진은 원본 그대로 들어가고 AI 분석도 노트 안에 저장돼요. 파일 앱에서는 파일 하나로 보여요."),
            Change(icon: "doc.on.doc", title: "예전 노트는 그대로",
                   detail: "지금까지의 .pdf·.badnote 노트는 그대로 쓰여요. 원하면 노트 메뉴의 ‘새 형식(.badnotes) 사본 만들기’로 옮겨 볼 수 있어요. 원본은 남아요."),
            Change(icon: "square.and.arrow.up", title: "패키지 공유와 가져오기",
                   detail: "‘BadNotes 원본으로 공유’를 누르면 .badnotes.zip으로 묶여요. 다른 기기의 BadNotes에서 가져오기로 고르면 다시 노트로 풀려요. 다른 앱에 줄 땐 PDF로 공유하면 돼요.")
        ]),
        AppRelease(version: "1.6.7.1", changes: [
            Change(icon: "menubar.rectangle", title: "도구 설정이 노트 위에 떠요",
                   detail: "필기 도구를 누르면 나오는 설정 줄이 노트를 아래로 밀지 않고 노트 위에 겹쳐서 떠요.")
        ]),
        AppRelease(version: "1.6.7", changes: [
            Change(icon: "sparkles.rectangle.stack", title: "AI 노트 분석을 저장해요",
                   detail: "한 번 만든 요약과 읽은 페이지를 저장해 둬서, 노트가 그대로면 분석 창을 열자마자 바로 보여요. 페이지를 추가하거나 고친 쪽만 다시 읽고, 글자가 바뀌었을 때만 요약을 새로 만들어요.")
        ]),
        AppRelease(version: "1.6.6", changes: [
            Change(icon: "rectangle.stack", title: "문서 탭",
                   detail: "연 노트들이 위에 탭으로 늘어서요. 탭을 누르면 서재로 나가지 않고 바로 그 노트로 가고, ×로 탭을 닫아요. 앱을 다시 켜도 탭이 남아 있어요.")
        ]),
        AppRelease(version: "1.6.5", changes: [
            Change(icon: "triangle", title: "도형 자동 보정",
                   detail: "펜으로 원·네모·세모·선을 그리고 끝에서 펜을 잠깐 멈추면 반듯한 도형으로 바뀌어요. 펜 설정의 세모 버튼으로 켜고 꺼요."),
            Change(icon: "character.textbox", title: "손글씨를 텍스트로",
                   detail: "올가미로 손글씨를 고르고 ‘텍스트로 바꾸기’를 누르면 같은 자리에 텍스트 상자로 바뀌어요. 실행 취소로 되돌릴 수 있어요."),
            Change(icon: "menubar.rectangle", title: "도구를 바꿔도 노트가 안 밀려요",
                   detail: "도구 설정 줄의 자리를 늘 비워 둬서 도구를 바꿀 때 노트가 아래로 밀리지 않아요.")
        ]),
        AppRelease(version: "1.6.4", changes: [
            Change(icon: "magnifyingglass.circle", title: "유리 돋보기",
                   detail: "위 막대의 돋보기를 누르면 둥근 Liquid Glass 렌즈가 떠요. 끌고 다니면 그 아래 글씨와 필기가 크게 보이고, 두 번 탭하면 닫혀요."),
            Change(icon: "sparkles", title: "AI가 쓰는 웹 카드",
                   detail: "웹 카드의 ‘직접 코딩’에서 만들고 싶은 것을 적으면 Apple Intelligence가 HTML·CSS·JavaScript를 써 줘요. 이미 있는 코드는 말로 고쳐 달라고 할 수 있어요."),
            Change(icon: "square.3.layers.3d.bottom.filled", title: "맨 뒤로",
                   detail: "메모지·텍스트 상자·사진 메뉴에 ‘맨 뒤로’를 넣었어요."),
            Change(icon: "hand.raised", title: "젤 메모지가 더 자연스럽게",
                   detail: "고정하지 않은 젤 메모지는 가만히 있을 때 늘어지지 않고, 움직이는 방향과 속도에 따라 출렁여요. 돌아간 메모지도 실제 아래쪽으로 쏠리고, 보이는 모양 그대로 서로 부딪혀요.")
        ]),
        AppRelease(version: "1.6.3", changes: [
            Change(icon: "menubar.rectangle", title: "한 줄로 정리한 위 막대",
                   detail: "AI 분석, 실행 취소, 링크·웹 카드·미니앱 넣기, 보기, 테마, 공유를 더 보기 메뉴를 열지 않고 위 막대에서 바로 눌러요. 도구 설정은 그 아래 가운데에 떠요."),
            Change(icon: "drop.circle", title: "젤 메모지 합치기",
                   detail: "메모지 메뉴에서 ‘닿으면 합치기’를 켠 젤 메모지끼리 닿으면 하나로 합쳐져요. 글자와 필기도 함께 옮겨져요. 메모지마다 따로 켜고 꺼요."),
            Change(icon: "circle.circle", title: "젤 메모지 부딪히기",
                   detail: "메모지 메뉴에서 ‘다른 메모지와 부딪히기’를 켜면 그 메모지는 다른 젤 메모지를 뚫고 지나가지 않고 밀어내요. 메모지마다 따로 켜요."),
            Change(icon: "exclamationmark.shield", title: "필기·메모지가 사라지던 문제 수정",
                   detail: "페이지를 추가하거나 표지를 바꾸면 다른 쪽의 필기, Liquid Glass 펜, 메모지, 카드가 저장 중에 사라지던 문제를 고쳤어요. 이제 저장할 때마다 모든 쪽을 다시 세어 보고, 하나라도 줄면 저장하지 않고 원본을 지켜요."),
            Change(icon: "applepencil.squeeze", title: "Apple Pencil Pro",
                   detail: "펜슬을 쥐면 펜슬 끝에 빠른 도구 팔레트가 떠요. 젤 메모지 위에 펜슬을 띄우면 그림자가 지고, 젤이 벽에 부딪히거나 합쳐질 때 펜슬이 톡 울려요.")
        ]),
        AppRelease(version: "1.6.2.1", changes: [
            Change(icon: "rotate.right", title: "돌려도 맞게 쏠리는 젤 메모지",
                   detail: "iPad를 옆으로 돌려 세우면 젤 메모지가 위쪽이 된 변에 매달리고, 무게가 실제로 아래가 된 쪽으로 쏠려요.")
        ]),
        AppRelease(version: "1.6.2", changes: [
            Change(icon: "drop", title: "메모지마다 다른 점성도",
                   detail: "젤 메모지마다 묽거나 끈끈한 정도를 정해요. 글자와 필기가 젤 표면을 따라 움직이고, 윗부분 고정을 풀면 기울인 쪽으로 떨어져요."),
            Change(icon: "globe", title: "웹 카드 자동 로드",
                   detail: "웹 주소와 직접 만든 페이지가 화면에 보이면 자동으로 열려요. 여러 웹 카드를 함께 사용할 수 있어요."),
            Change(icon: "rectangle.dashed", title: "미리보기에서 내용만 보기",
                   detail: "웹 카드와 노트 미리보기의 바탕, 제목, 테두리를 숨길 수 있어요. 웹페이지를 길게 누르면 카드 메뉴를 다시 열 수 있어요.")
        ]),
        AppRelease(version: "1.6.1", changes: [
            Change(icon: "drop.fill", title: "흐르는 Liquid Glass 메모지",
                   detail: "메모지 메뉴에서 ‘흐르는 Liquid Glass’를 켜 보세요. iPad를 기울이면 유리가 낮은 쪽으로 쏠리고, 손가락으로 쓸면 물결이 생겨요."),
            Change(icon: "globe", title: "노트 안에서 쓰는 웹 카드",
                   detail: "웹 주소를 넣거나 HTML·CSS·JavaScript를 직접 작성해요. 카드를 열면 노트 안에서 웹페이지를 조작할 수 있어요."),
            Change(icon: "applepencil", title: "Apple Pencil로 사진과 카드 조작",
                   detail: "펜슬로 사진을 톡 눌러 선택하고 모서리를 끌어 크기를 바꿔요. 카운터 버튼도 펜슬로 누를 수 있어요."),
            Change(icon: "square.on.square", title: "카드 바탕 재질",
                   detail: "미니앱과 노트 미리보기에도 Liquid Glass를 적용했어요. 카드 메뉴에서 종이 바탕을 고를 수 있어요.")
        ]),
        AppRelease(version: "1.6", changes: [
            Change(icon: "sparkles", title: "AI 노트 분석",
                   detail: "노트 전체를 요약하고, 손글씨나 이미지 속 글자를 검색하고, 근거 페이지와 함께 답변을 볼 수 있어요."),
            Change(icon: "note.text", title: "메모지 위에 필기",
                   detail: "메모지 안에서 시작한 획은 메모지를 옮길 때 함께 움직여요."),
            Change(icon: "link", title: "앵커와 미니앱",
                   detail: "다른 노트나 파일을 연결하고, 노트 미리보기에서 페이지를 넘겨요. 체크리스트·타이머·카운터도 넣을 수 있어요."),
            Change(icon: "drop.halffull", title: "기울기에 반응하는 유리",
                   detail: "기기를 기울이면 유리펜·글자·메모지의 반사가 움직여요."),
            Change(icon: "square.and.arrow.up", title: "파일 공유",
                   detail: "편집기와 서재에서 PDF나 BadNotes 원본을 공유할 수 있어요.")
        ]),
        AppRelease(version: "1.5.3", changes: [
            Change(icon: "slider.horizontal.3", title: "Liquid Glass 세부 설정",
                   detail: "유리펜, 메모지·상자, 글자마다 색수차와 가장자리 굴절을 조절해요."),
            Change(icon: "character.textbox", title: "입력 중에도 보이는 유리 글자",
                   detail: "글자를 고치는 동안에도 글자 획에 유리가 비치고, 유리 메모지와 글상자를 누르면 가볍게 튕겨요.")
        ]),
        AppRelease(version: "1.5.2.1", changes: [
            Change(icon: "clock.arrow.circlepath", title: "변경 기록과 업데이트 안내",
                   detail: "설정에서 이전 버전의 변경 기록을 확인하고, 업데이트 안내 자동 표시를 켜거나 끌 수 있어요.")
        ]),
        AppRelease(version: "1.5.2", changes: [
            Change(icon: "map", title: "화이트보드 미니맵",
                   detail: "보드 전체에서 지금 보는 위치를 확인하고 미니맵을 눌러 이동해요. 자주 찾는 위치는 이름을 붙여 노트에 저장할 수 있어요.")
        ]),
        AppRelease(version: "1.5.1", changes: [
            Change(icon: "eraser", title: "부분 지우개 반응 개선",
                   detail: "노트에서 문지른 자리만 지워져요. 유리펜도 지운 상태로 저장하고 다시 열 수 있어요."),
            Change(icon: "drop.halffull", title: "펜과 글자에 Liquid Glass 적용",
                   detail: "유리펜의 곡선과 글자 획을 따라 iPadOS의 유리 재질이 적용돼요. 사진이나 필기 위에서 배경이 굴절되는 모습을 볼 수 있어요.")
        ]),
        AppRelease(version: "1.5", changes: [
            Change(icon: "book.pages", title: "화면 반씩 쓰는 가로 노트",
                   detail: "책등이 화면 한가운데에 오도록 두 쪽을 펼쳐요. 도구 막대 주변 여백도 줄여서 더 넓게 쓸 수 있어요."),
            Change(icon: "book", title: "자연스럽게 넘어가는 표지",
                   detail: "표지를 열면 첫 속지가 표지 뒷면을 따라 왼쪽에 내려앉아요. 표지를 닫을 때도 같은 순서로 돌아가요."),
            Change(icon: "pencil.and.scribble", title: "펜마다 다른 획",
                   detail: "볼펜은 고른 선을, 만년필은 펜촉 방향에 따라 굵기가 달라지는 선을 그려요. 붓펜은 필압에 반응하고, 연필은 눕혀서 질감 있는 면을 칠할 수 있어요.")
        ]),
        AppRelease(version: "1.4", changes: [
            Change(icon: "book", title: "종이처럼 말아 넘기기",
                   detail: "모서리를 끌어 페이지를 넘겨요. 가로에서는 표지가 오른쪽, 마지막에 홀로 남은 속지가 왼쪽에 놓여요."),
            Change(icon: "arrow.up.left.and.arrow.down.right", title: "확대 고정과 화이트보드 확장",
                   detail: "페이지를 넘겨도 선택한 배율을 유지할 수 있어요. 화이트보드 가장자리에서 쓰면 작업 공간이 늘어나요.")
        ]),
        AppRelease(version: "1.3", changes: [
            Change(icon: "book.pages", title: "책처럼 넘기는 노트",
                   detail: "페이지를 책처럼 넘기고 가로 화면에서 두 쪽을 펼쳐 볼 수 있어요. 도구 막대와 글꼴, 유리 투명도도 개선했어요.")
        ]),
        AppRelease(version: "1.2", changes: [
            Change(icon: "text.bubble", title: "텍스트와 메모지, 사진",
                   detail: "페이지에 텍스트 상자와 유리 메모지, 사진을 넣을 수 있어요. Apple 필기 도구도 사용할 수 있어요."),
            Change(icon: "eraser", title: "지우개와 표지 개선",
                   detail: "지우개와 노트북 표지를 새롭게 정리했어요.")
        ]),
        AppRelease(version: "1.0", changes: [
            Change(icon: "pencil.and.scribble", title: "BadNotes 시작",
                   detail: "PDF에 필기하고 저장하는 BadNotes의 첫 버전이에요.")
        ])
    ]

    static var installedVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// 여러 창을 열어도 새 버전 안내는 한 창에서만 표시한다.
    static func takeUnseenRelease() -> AppRelease? {
        let defaults = UserDefaults.standard
        let key = "lastPresentedReleaseVersion"
        guard let release = history.first(where: { $0.version == installedVersion }),
              release.version.compare(defaults.string(forKey: key) ?? "", options: .numeric) == .orderedDescending
        else { return nil }
        defaults.set(release.version, forKey: key)
        return AppSettings.shared.showUpdateNotes ? release : nil
    }
}

struct ReleaseNotesView: View {
    var release: AppRelease?

    var body: some View {
        List {
            ForEach(release.map { [$0] } ?? AppRelease.history) { entry in
                Section("BadNotes \(entry.version)") {
                    ForEach(entry.changes, id: \.title) { change in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: change.icon)
                                .font(.title3)
                                .foregroundStyle(.tint)
                                .frame(width: 26)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(change.title).font(.headline)
                                Text(change.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 5)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle(release == nil ? "변경 기록" : "이번 업데이트")
    }
}
