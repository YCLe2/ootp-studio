import SwiftUI

struct CompareResult: View {
    let comparison: Comparison

    var body: some View {
        let table = CompareTable(comparison)
        let isScaled = comparison.result.outcome == STUDIO_COMPARE_SCALED
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
                Note(reason, symbol: "exclamationmark.triangle")
            }
            if comparison.result.outcome == STUDIO_COMPARE_SCALED ||
                comparison.result.outcome == STUDIO_COMPARE_UNSCALED {
                Grid(alignment: .trailing, horizontalSpacing: 0, verticalSpacing: 0) {
                    header(["비율", "A", "B", "", "", "A−B", table.isSmallSample ? "" : "우위"])
                    ForEach(table.rates) { StatRow(row: $0, showsScaled: false) }
                    GridRow { Color.clear.frame(height: 12).gridCellColumns(7) }
                    header(["횟수", "A 실제", "B 실제",
                            isScaled ? "A 환산" : "", isScaled ? "B 환산" : "",
                            isScaled ? "환산 A−B" : "", isScaled && !table.isSmallSample ? "우위" : ""])
                    ForEach(table.counts) { StatRow(row: $0, showsScaled: isScaled) }
                }
                if isScaled {
                    Text("환산 기준 \(Playing.text(comparison.result.target, comparison.kind)) · A \(factor(0))배, B \(factor(1))배. 경기와 선발은 환산하지 않습니다.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var title: String {
        let league = comparison.leagueName.isEmpty ? "리그 \(comparison.leagueID)" : comparison.leagueName
        return "\(comparison.season) 시즌 · \(league) · \(comparison.kind.title)"
    }

    private var reasons: [String] {
        switch comparison.result.outcome {
        case STUDIO_COMPARE_BAD_LEAGUE: return ["지원하지 않는 리그의 기록이라 비교하지 않습니다."]
        case STUDIO_COMPARE_BAD_INPUT: return ["이 조건으로는 비교할 수 없습니다."]
        default: break
        }
        var reasons: [String] = []
        for (i, side) in comparison.sides.enumerated() {
            if let state = Messages.state(side.state, comparison.kind) {
                reasons.append("\(Place.letters[i]): \(state)")
                continue
            }
            let sample = withUnsafeBytes(of: side.counts) { $0.bindMemory(to: Int32.self)[
                Int(comparison.kind == .batting ? STUDIO_BATTING_PA : STUDIO_PITCHING_OUTS)] }
            if side.small_sample {
                reasons.append("\(Place.letters[i]): \(Messages.smallSample(sample, comparison.kind))")
            }
            if side.enlarged {
                reasons.append("\(Place.letters[i]): 확대 환산. 실제 \(Playing.text(sample, comparison.kind))의 기록을 \(factor(i))배로 늘린 값이니 주의해서 보세요.")
            }
        }
        if comparison.sides.contains(where: { $0.small_sample }) { reasons.append(Messages.notJudged) }
        if comparison.result.outcome == STUDIO_COMPARE_UNSCALED {
            reasons.append("두 선수의 기록이 모두 있어야 같은 출전량으로 환산합니다.")
        }
        let others = comparison.leagues.filter { $0.id != comparison.leagueID }
        if comparison.sides.contains(where: { $0.state == STUDIO_RECORD_NONE }), !others.isEmpty {
            reasons.append("다른 리그의 기록이 있습니다. 위의 리그에서 고르세요: \(others.map(\.name).joined(separator: ", "))")
        }
        if comparison.hasExcluded {
            reasons.append("지원하지 않는 리그의 \(comparison.kind.title) 기록이 더 있지만 표시하지 않습니다.")
        }
        return reasons
    }

    private func factor(_ i: Int) -> String { String(format: "%.2f", comparison.sides[i].factor) }

    private func header(_ titles: [String]) -> some View {
        GridRow {
            ForEach(Array(titles.enumerated()), id: \.offset) { i, title in
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.vertical, 5).padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : .trailing)
            }
        }
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct StatRow: View {
    let row: CompareTable.Row
    let showsScaled: Bool
    private static let height: CGFloat = 26 // the same for all cells, so the lines meet

    var body: some View {
        GridRow {
            cell(row.label, .leading)
            cell(row.values[0] ?? "–")
            cell(row.values[1] ?? "–")
            cell(showsScaled ? row.scaled[0] ?? "–" : "")
            cell(showsScaled ? row.scaled[1] ?? "–" : "")
            cell(row.difference ?? "")
            better.padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .trailing)
        }
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .accessibilityElement(children: .combine)
    }

    private func cell(_ text: String, _ alignment: Alignment = .trailing) -> some View {
        Text(text).monospacedDigit().lineLimit(1)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: alignment)
    }

    @ViewBuilder private var better: some View {
        switch row.better {
        case .first: PlaceBadge(slot: 0)
        case .second: PlaceBadge(slot: 1)
        case .even: Text("같음").foregroundStyle(.secondary)
        case .unjudged: Text("")
        }
    }
}
