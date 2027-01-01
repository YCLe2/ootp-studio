import SwiftUI

/// Above the batting fields: the four values of one ability together. One of them can be
/// entered, and the others show what they would become. They are applied to the made-up player
/// together or not at all. Nothing here knows a game.
struct SplitSection: View {
    @ObservedObject var model: EditModel
    let subject: EditSubject

    static let ratioMeaning = "좌우 비율은 내부 변환 척도에서 우투수 상대를 좌투수 상대로 나눈 값입니다. 1보다 크면 우투수 상대가 더 높고, 위의 두 값을 바로 나눈 것과는 다릅니다."

    var body: some View {
        let state = model.splitState
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("좌우 능력치").font(.callout.bold()).fixedSize()
                Picker("능력치", selection: $model.splitName) {
                    ForEach(SplitAbility.names, id: \.self) { Text($0) }
                }
                .pickerStyle(.segmented).controlSize(.small).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                Button("지우기") { model.clearSplit() }.controlSize(.small)
                    .disabled(model.splitEntry == nil).help("입력한 값을 지웁니다")
                Button("모의 적용") { model.applySplitToMock() }.controlSize(.small)
                    .disabled(!model.canApplySplit)
                    .accessibilityLabel("\(model.splitName) 네 값을 한 작업으로 모의 적용")
                    .help("지어낸 선수의 네 값을 한 작업으로 함께 바꿉니다")
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 3)
            ForEach(SplitAbility.Part.allCases) { part in
                SplitRow(model: model, part: part, ability: subject.splits[model.splitName], state: state)
            }
            message(state).font(.caption).lineLimit(2)
                .padding(.horizontal, 16).padding(.top, 5)
            Text(Self.ratioMeaning).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.top, 2)
            Text("네 값을 한 작업으로 지어낸 선수에게만 적용합니다. 1~600은 계산식을 확인한 범위이고, 게임의 실제 상한은 확인하지 못했습니다.")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 8)
            Divider()
        }
    }

    @ViewBuilder private func message(_ state: EditModel.SplitState) -> some View {
        switch state {
        case .unavailable(let reason):
            Label(reason, systemImage: "lock").foregroundStyle(.secondary)
        case .empty:
            Text("한 칸에 값을 입력하면 나머지의 예상값을 계산합니다. 전체는 비율을, 좌우는 반대쪽을, 비율은 전체를 유지합니다.")
                .foregroundStyle(.secondary)
        case .refused(let reason):
            Label(reason, systemImage: "exclamationmark.circle").foregroundStyle(.red)
        case .preview(let preview):
            if preview.rounding == 0 {
                Text("반올림 오차 없음").foregroundStyle(.secondary)
            } else {
                Label("반올림 오차: 전체가 \(model.splitEntry?.part == .overall ? "입력한" : "원래") 값과 \(EditText.signed(preview.rounding)) 다릅니다.",
                      systemImage: "plusminus").foregroundStyle(.orange)
            }
        }
    }
}

struct SplitRow: View {
    @ObservedObject var model: EditModel
    let part: SplitAbility.Part
    let ability: SplitAbility?
    let state: EditModel.SplitState

    var body: some View {
        let isEntered = model.splitEntry?.part == part
        HStack(spacing: 8) {
            (Text(part.rawValue) + Text(part == .ratio ? "  우 ÷ 좌" : "").font(.caption).foregroundStyle(.secondary))
                .help(part == .ratio ? SplitSection.ratioMeaning : "")
                .lineLimit(1).frame(minWidth: Column.name, maxWidth: Column.widestName, alignment: .leading)
            Text("").frame(width: Column.kind)
            Text(now.map(text) ?? "–")
                .frame(width: Column.now, alignment: .trailing)
            input.frame(width: Column.new, alignment: .trailing)
            Text(difference).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: Column.difference, alignment: .trailing)
            expected(isEntered).font(.callout).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
        }
        .monospacedDigit()
        .padding(.horizontal, 16)
        .frame(height: 26)
        .background(isEntered ? Color.accentColor.opacity(0.1) : .clear)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .accessibilityElement(children: .contain)
    }

    private var now: Double? { ability?[part] }
    private var after: Double? { if case .preview(let preview) = state { preview.after[part] } else { nil } }

    @ViewBuilder private var input: some View {
        if case .unavailable = state {
            Image(systemName: "lock").foregroundStyle(.tertiary).accessibilityLabel("잠김")
        } else {
            TextField(part.rawValue, text: Binding { model.splitText(part) } set: { model.setSplit($0, part) },
                      prompt: Text(now.map(text) ?? ""))
                .labelsHidden()
                .textFieldStyle(.roundedBorder).controlSize(.small)
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
                .accessibilityLabel("\(model.splitName) \(part.rawValue) 미리보기 입력")
        }
    }

    private var difference: String {
        guard let now, let after, now != after else { return "" }
        return part == .ratio ? RatioText.difference(from: now, to: after) : EditText.signed(Int(after - now))
    }

    /// The row's values all with the same number of decimals.
    private func text(_ value: Double) -> String {
        part == .ratio ? RatioText.text(value, decimals: RatioText.decimals([now, after].compactMap { $0 }))
            : "\(Int(value))"
    }

    @ViewBuilder private func expected(_ isEntered: Bool) -> some View {
        if let after, let now {
            let value = Text("예상 \(text(after))").fontWeight(.semibold).foregroundStyle(.tint)
            let source = Text(after == now ? "유지" : isEntered && after == model.splitAsked ? "입력한 값" : "계산값")
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) { // the number is never cut
                HStack(spacing: 6) { value; source }
                value
                value.font(.caption)
            }
        } else {
            Color.clear // keeps the row as wide as the others
        }
    }
}
