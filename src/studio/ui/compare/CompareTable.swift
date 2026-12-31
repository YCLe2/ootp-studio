import Foundation

/// The comparison as text. Differences are taken between the rounded values, so that
/// what is on screen always adds up.
struct CompareTable {
    enum Better: Equatable { case first, second, even, unjudged }

    struct Row: Identifiable, Equatable {
        let id: String
        let label: String
        /// What happened; nil where there is no such value.
        let values: [String?]
        /// At equal playing time. Always nil for rates, which are not scaled.
        let scaled: [String?]
        /// First minus second, of the rates or the scaled counts.
        let difference: String?
        let better: Better
    }

    let rates: [Row]
    let counts: [Row]
    /// Too little was played to call either better: every row is unjudged.
    let isSmallSample: Bool

    private enum Good { case high, low, neither }
    private enum Format {
        case average, percent, decimal, count

        /// In units of the last digit shown.
        func units(_ value: Double) -> Int? {
            guard value.isFinite else { return nil }
            switch self {
            case .average, .percent: return Int((value * 1000).rounded())
            case .decimal: return Int((value * 100).rounded())
            case .count: return Int((value * 10).rounded())
            }
        }

        func text(_ units: Int, signed: Bool = false) -> String {
            let sign = units < 0 ? "−" : signed && units > 0 ? "+" : ""
            let n = abs(units)
            switch self {
            case .average:
                let whole = n / 1000
                return sign + (whole > 0 ? "\(whole)" : "") + String(format: ".%03d", n % 1000)
            case .percent: return sign + "\(n / 10).\(n % 10)" + (signed ? "%p" : "%")
            case .decimal: return sign + String(format: "%d.%02d", n / 100, n % 100)
            case .count: return sign + "\(n / 10).\(n % 10)"
            }
        }
    }

    private static let battingRates: [(String, Format, Good)] = [
        ("타율", .average, .high), ("출루율", .average, .high), ("장타율", .average, .high),
        ("OPS", .average, .high), ("BABIP", .average, .neither),
        ("볼넷%", .percent, .high), ("삼진%", .percent, .low)
    ]
    private static let pitchingRates: [(String, Format, Good)] = [
        ("평균자책점", .decimal, .low), ("WHIP", .decimal, .low), ("K/9", .decimal, .high),
        ("BB/9", .decimal, .low), ("HR/9", .decimal, .low)
    ]
    // In the order of the counts in readonly.h.
    private static let battingCounts: [(String, Good)] = [
        ("경기", .neither), ("타석", .neither), ("타수", .neither), ("안타", .high),
        ("2루타", .high), ("3루타", .high), ("홈런", .high), ("볼넷", .high),
        ("삼진", .low), ("사구", .neither), ("희생플라이", .neither)
    ]
    private static let pitchingCounts: [(String, Good)] = [
        ("경기", .neither), ("선발", .neither), ("이닝", .neither), ("피안타", .low),
        ("피홈런", .low), ("볼넷", .low), ("삼진", .high), ("사구", .low), ("자책점", .low)
    ]

    init(_ comparison: Comparison) {
        let kind = comparison.kind
        let sides = comparison.sides
        let isScaled = comparison.result.outcome == STUDIO_COMPARE_SCALED
        let isSmall = sides.contains { $0.small_sample }
        isSmallSample = isSmall
        let hasCounts = sides.map {
            $0.state == STUDIO_RECORD_OK || $0.state == STUDIO_RECORD_UNUSED
        }
        let rateValues = sides.map { withUnsafeBytes(of: $0.rates) { Array($0.bindMemory(to: Double.self)) } }
        let countValues = sides.map { withUnsafeBytes(of: $0.counts) { Array($0.bindMemory(to: Int32.self)) } }
        let scaledValues = sides.map { withUnsafeBytes(of: $0.scaled) { Array($0.bindMemory(to: Double.self)) } }

        rates = (kind == .batting ? Self.battingRates : Self.pitchingRates).enumerated().map {
            let (i, (label, format, good)) = $0
            let units = rateValues.map { format.units($0[i]) }
            let (difference, better) = Self.judge(units, format, isSmall ? .neither : good)
            return Row(id: "rate-\(i)", label: label, values: units.map { $0.map { format.text($0) } },
                       scaled: [nil, nil], difference: difference, better: better)
        }
        counts = (kind == .batting ? Self.battingCounts : Self.pitchingCounts).enumerated().map {
            let (i, (label, good)) = $0
            let isOuts = kind == .pitching && i == Int(STUDIO_PITCHING_OUTS)
            let isSample = isOuts || kind == .batting && i == Int(STUDIO_BATTING_PA)
            let values = (0..<2).map { s -> String? in
                guard hasCounts[s] else { return nil }
                return isOuts ? Playing.innings(countValues[s][i]) : "\(countValues[s][i])"
            }
            // The same for both by definition.
            if isScaled && isSample {
                let target = isOuts ? Playing.innings(comparison.result.target)
                    : "\(comparison.result.target)"
                return Row(id: "count-\(i)", label: label, values: values,
                           scaled: [target, target], difference: nil, better: .unjudged)
            }
            let units = scaledValues.map { isScaled ? Format.count.units($0[i]) : nil }
            let (difference, better) = Self.judge(units, .count, isSmall ? .neither : good)
            return Row(id: "count-\(i)", label: label, values: values,
                       scaled: units.map { $0.map { Format.count.text($0) } },
                       difference: difference, better: better)
        }
    }

    private static func judge(_ units: [Int?], _ format: Format, _ good: Good) -> (String?, Better) {
        guard let a = units[0], let b = units[1] else { return (nil, .unjudged) }
        let difference = format.text(a - b, signed: true)
        if good == .neither { return (difference, .unjudged) }
        if a == b { return (difference, .even) }
        return (difference, (a > b) == (good == .high) ? .first : .second)
    }
}
