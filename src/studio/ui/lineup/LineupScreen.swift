import SwiftUI

final class LineupSelection: ObservableObject {
    @Published var showOrder = false
    @Published var left = false
    @Published var dh = true
    @Published var excluded = Set<Int>()
    @Published var locks = [FieldSpot: Int]()
}

struct LineupScreen: View {
    @StateObject private var selection = LineupSelection()
    private let roster = SampleLineup.roster

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("상대 선발", selection: $selection.left) {
                    Text("우투수").tag(false)
                    Text("좌투수").tag(true)
                }.pickerStyle(.segmented).frame(width: 220)
                Toggle("지명타자", isOn: $selection.dh).onChange(of: selection.dh) { _, enabled in
                    if !enabled { selection.locks[.dh] = nil }
                }
                Spacer()
                Button("고정·제외 해제") { selection.locks.removeAll(); selection.excluded.removeAll() }
            }
            Text("모의 선수 14명 · 게임에 저장되지 않습니다. 투수는 추천에서 제외됩니다.")
                .foregroundStyle(.secondary)
            if let plan = try? Lineup.solve(roster, left: selection.left, dh: selection.dh, excluded: selection.excluded,
                                            locks: selection.dh ? selection.locks : selection.locks.filter { $0.key != .dh }) {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("보기", selection: $selection.showOrder) {
                            Text("수비 배치").tag(false)
                            Text("추천 타순").tag(true)
                        }.labelsHidden().pickerStyle(.segmented)
                        if selection.showOrder {
                            orderView(plan)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                                GridRow {
                                    Text("위치"); Text("선수"); Text("타격"); Text("수비"); Text("배치")
                                }.foregroundStyle(.secondary)
                                ForEach(FieldSpot.allCases.filter { selection.dh || $0 != .dh }, id: \.self) { spot in
                                    GridRow {
                                        Text(spot.rawValue).bold()
                                        if let p = plan.starters[spot] {
                                            Text(p.name)
                                            Text(String(p.bat(left: selection.left)))
                                            Text(p.defense[spot].map { String($0) } ?? "—")
                                            Button(selection.locks[spot] == nil ? "고정" : "해제") {
                                                selection.locks[spot] = selection.locks[spot] == nil ? p.id : nil
                                            }
                                        } else {
                                            Text("공백 · 가용 선수 부족").foregroundStyle(.orange).gridCellColumns(4)
                                        }
                                    }
                                }
                            }.monospacedDigit()
                            Text("모의 지수 0~100 · 타격 70% + 수비 30%\n지명타자는 타격만 반영합니다.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    VStack(alignment: .leading) {
                        Text("출전 후보").font(.headline)
                        Text("체크를 끄면 선발을 다시 계산합니다.").foregroundStyle(.secondary)
                        ScrollView {
                            ForEach(roster) { p in
                                HStack {
                                    Toggle(p.name, isOn: Binding(get: {
                                        p.available && !selection.excluded.contains(p.id)
                                    }, set: { enabled in
                                        if enabled { selection.excluded.remove(p.id) } else { selection.excluded.insert(p.id) }
                                    })).disabled(!p.available || selection.locks.values.contains(p.id))
                                    Spacer()
                                    Text(positions(p)).font(.caption).foregroundStyle(.secondary)
                                    Text(status(p, plan)).frame(width: 64, alignment: .trailing)
                                }.padding(.vertical, 3)
                            }
                        }
                    }.frame(maxWidth: .infinity)
                }
            } else {
                Text("배치 조건을 확인하세요. 고정·제외를 해제하면 다시 계산합니다.")
            }
        }.padding(20).frame(maxHeight: .infinity, alignment: .top)
    }

    private func positions(_ p: LineupBatter) -> String {
        let fields = FieldSpot.allCases.filter { p.defense[$0] != nil }
        return fields.isEmpty ? "DH" : fields.map(\.rawValue).joined(separator: " / ")
    }

    private func status(_ p: LineupBatter, _ plan: Lineup.Plan) -> String {
        if !p.available { return "부상" }
        if selection.excluded.contains(p.id) { return "제외" }
        return plan.starters.first { $0.value.id == p.id }?.key.rawValue ?? "벤치"
    }

    @ViewBuilder private func orderView(_ plan: Lineup.Plan) -> some View {
        if let order = BattingOrder.recommend(plan, dh: selection.dh, rates: { p in
            selection.left ? p.splits?.left : p.splits?.right
        }) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("타순"); Text("선수"); Text("위치"); Text("출루율"); Text("ISO")
                }.foregroundStyle(.secondary)
                ForEach(order.indices, id: \.self) { i in
                    let row = order[i]
                    GridRow {
                        Text(String(i + 1)).bold()
                        Text(row.batter.name)
                        Text(row.spot.rawValue)
                        Text(String(format: "%.3f", Double(row.rates.obp) / 1000))
                        Text(String(format: "%.3f", Double(row.rates.iso) / 1000))
                    }
                }
            }.monospacedDigit()
            if !selection.dh { Text("9번은 투수 자리로 비워 둡니다.") }
            Text("상대 투수 유형별 모의 기록으로 계산합니다. 1번은 출루율, 4번은 순수장타율(ISO)에 가장 큰 가중치를 둡니다.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("선발 자리가 비었거나 기록이 부족합니다. 수비 배치와 출전 후보를 확인하세요.")
        }
    }
}
