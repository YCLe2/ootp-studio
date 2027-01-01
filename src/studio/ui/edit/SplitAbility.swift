import Foundation

/// An ability with its values against left and right handers, and what the others become
/// when one of the four is changed. The rules are those of tests/studio/editor/splits.py and
/// plan/02-pipeline/split-edit.txt. Calculated for the mock editor only: no value from here
/// goes to a game, and editing these abilities is not approved.
struct SplitAbility: Equatable {
    enum Part: String, CaseIterable, Identifiable {
        case overall = "전체", left = "좌투수 상대", right = "우투수 상대", ratio = "좌우 비율"
        var id: String { rawValue }
    }

    enum Refusal: Error, Equatable {
        case outside, tooLow, tooHigh, badRatio, mismatch, same, nothingChanges, unexplained

        var text: String {
            switch self {
            case .outside: "0이거나 1~600 밖의 값은 계산하지 않습니다"
            case .tooLow: "계산 불가: 좌우 중 한쪽이 1보다 작아집니다"
            case .tooHigh: "계산 불가: 좌우 중 한쪽이 600을 넘습니다. 그 위에서 게임이 어떻게 하는지 확인하지 못했습니다"
            case .badRatio: "계산 불가: 비율은 0보다 커야 합니다"
            case .mismatch: "계산 불가: 현재 네 값이 계산식과 맞지 않는 선수입니다"
            case .same: "현재 값과 같습니다"
            case .nothingChanges: "반올림하면 바뀌는 값이 없습니다"
            case .unexplained: "계산 불가: 반올림으로 설명되지 않는 차이가 생깁니다"
            }
        }
    }

    struct Preview: Equatable {
        let after: SplitAbility
        /// The overall made again from both sides, minus the one that was entered or kept.
        let rounding: Int
    }

    /// Contact is made another way.
    static let names = ["파워", "갭", "선구안", "삼진 회피", "BABIP"]

    var overall: Int
    var left: Int
    var right: Int
    /// level(right) / level(left)
    var ratio: Double

    private static let values: [Double] = [1, 150, 300, 400, 500, 600]
    private static let levels: [Double] = [1, 150, 450, 900, 1800, 3500]
    private static let leftShare = 0.25
    private static let overallOff = 1, splitOff = 2

    /// An overall and a ratio give both sides; the overall is then made from those.
    init(overall: Int, ratio: Double) throws {
        (left, right) = try Self.sides(overall, ratio)
        self.overall = try Self.overall(left, right)
        self.ratio = ratio
    }

    init(overall: Int, left: Int, right: Int, ratio: Double) {
        (self.overall, self.left, self.right, self.ratio) = (overall, left, right, ratio)
    }

    static func level(_ value: Int) throws -> Double {
        guard (1...600).contains(value) else { throw Refusal.outside }
        return bend(Double(value), values, levels)
    }

    static func value(_ level: Double) throws -> Int {
        guard level >= levels[0] else { throw Refusal.tooLow }
        guard level <= levels[5] else { throw Refusal.tooHigh }
        return Int((bend(level, levels, values) + 0.5).rounded(.down))
    }

    private static func bend(_ x: Double, _ from: [Double], _ to: [Double]) -> Double {
        let i = (0..<5).first { x <= from[$0 + 1] }!
        return to[i] + (x - from[i]) / (from[i + 1] - from[i]) * (to[i + 1] - to[i])
    }

    private static func sides(_ overall: Int, _ ratio: Double) throws -> (Int, Int) {
        guard ratio.isFinite, ratio > 0 else { throw Refusal.badRatio }
        let left = try value(level(overall) / ((1 - leftShare) * ratio + leftShare))
        return (left, try value(level(left) * ratio))
    }

    private static func overall(_ left: Int, _ right: Int) throws -> Int {
        try value(leftShare * level(left) + (1 - leftShare) * level(right))
    }

    /// Whether the four follow the rule at all. They do not for every player.
    private func check() throws {
        let (left, right) = try Self.sides(overall, ratio)
        guard try abs(Self.overall(self.left, self.right) - overall) <= Self.overallOff,
              max(abs(left - self.left), abs(right - self.right)) <= Self.splitOff else {
            throw Refusal.mismatch
        }
    }

    /// The overall keeps the ratio, a side keeps the other side, and the ratio the overall.
    func changing(_ part: Part, to asked: Double) throws -> Preview {
        try check()
        var new = self
        let kept: Int
        switch part {
        case .left, .right:
            guard let asked = Int(exactly: asked) else { throw Refusal.outside }
            if part == .left { new.left = asked } else { new.right = asked }
            new.ratio = try Self.level(new.right) / Self.level(new.left)
            kept = try Self.overall(new.left, new.right)
        case .overall:
            guard let asked = Int(exactly: asked) else { throw Refusal.outside }
            kept = asked
            (new.left, new.right) = try Self.sides(asked, ratio)
        case .ratio:
            kept = overall
            new.ratio = asked
            (new.left, new.right) = try Self.sides(overall, asked)
        }
        guard asked != self[part] else { throw Refusal.same }
        new.overall = try Self.overall(new.left, new.right)
        guard abs(new.overall - kept) <= Self.overallOff else { throw Refusal.unexplained }
        guard new != self else { throw Refusal.nothingChanges }
        try new.check()
        return Preview(after: new, rounding: new.overall - kept)
    }

    /// The batting fields of the table that hold the three whole values. The ratio has none.
    static func fields(_ name: String) -> [(part: Part, id: FieldID)] {
        [(Part.overall, ""), (.left, " (좌투수 상대)"), (.right, " (우투수 상대)")].map {
            ($0.0, FieldID(group: "타격", name: name + $0.1))
        }
    }

    subscript(part: Part) -> Double {
        switch part {
        case .overall: Double(overall)
        case .left: Double(left)
        case .right: Double(right)
        case .ratio: ratio
        }
    }

}

/// How a ratio is written. As many decimals can be entered as are ever shown, and the values of
/// one row, with their difference, are all shown with the same number of them.
enum RatioText {
    static let fewest = 3, most = 6
    private static let whole = 1_000_000 // ten to the power of `most`

    private static func units(_ value: Double) -> Int { Int((value * Double(whole)).rounded()) }

    /// As few as show all of these as well as the most would.
    static func decimals(_ values: [Double]) -> Int {
        var count = most, step = 10
        while count > fewest, values.allSatisfy({ units($0) % step == 0 }) { (count, step) = (count - 1, step * 10) }
        return count
    }

    private static func write(_ units: Int, _ decimals: Int) -> String {
        "\(units / whole)." + String(String(units % whole + whole).dropFirst().prefix(decimals))
    }

    static func text(_ value: Double, decimals: Int) -> String { write(units(value), decimals) }

    /// Between the values as they are shown. Nothing only if they are the same, and never a zero.
    static func difference(from old: Double, to new: Double) -> String {
        guard old != new else { return "" }
        let change = units(new) - units(old), sign = new < old ? "−" : "+"
        return change == 0 ? "\(sign)\(write(1, most)) 미만" : sign + write(abs(change), decimals([old, new]))
    }
}
