import SwiftUI

/// Above the abilities of the mock editor: which made-up league they are converted with, or why
/// they are not. Real players have no such strip.
struct LeagueStrip: View {
    @ObservedObject var model: EditModel

    static let meaning = "내부값은 저장된 값, 환산은 기준 리그의 평균으로 계산한 20~80 값입니다. 스카우트의 평가는 이 둘과 다르며 읽지 않습니다."

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text("리그 환산").font(.callout.bold()).fixedSize()
                Picker("모의 리그 정보", selection: $model.mockLeague) {
                    ForEach(MockLeague.allCases) { Text($0.rawValue).tag($0) }
                }
                .controlSize(.small).labelsHidden().fixedSize()
                .help("지어낸 리그 정보의 상태를 고릅니다")
                state.font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            Text(Self.meaning).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
    }

    @ViewBuilder private var state: some View {
        switch model.league.current(model.identity) {
        case .success(let league):
            Text("기준 \(league.name) · \(Messages.date(model.league.identity.date))").foregroundStyle(.secondary)
        case .failure(let missing):
            Label(missing.text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).help(missing.text)
        }
    }
}
