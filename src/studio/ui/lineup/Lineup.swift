enum FieldSpot: String, CaseIterable {
    case catcher = "C", first = "1B", second = "2B", third = "3B", short = "SS"
    case left = "LF", center = "CF", right = "RF", dh = "DH"
}

struct LineupBatter: Identifiable {
    let id: Int
    let name: String
    let vsLeft, vsRight: Int
    let defense: [FieldSpot: Int] // Missing means ineligible. DH needs no fielding grade.
    let available: Bool

    var splits: (left: BattingOrder.Rates, right: BattingOrder.Rates)?

    func bat(left: Bool) -> Int { left ? vsLeft : vsRight }
}

enum Lineup {
    enum Failure: Error { case invalidRoster, invalidLock }
    struct Plan {
        var starters: [FieldSpot: LineupBatter] = [:]
        var score = 0
    }

    // Scores are synthetic 0...100 indices, not OOTP ratings or projected runs.
    static func solve(_ roster: [LineupBatter], left: Bool, dh: Bool,
                      excluded: Set<Int> = [], locks: [FieldSpot: Int] = [:]) throws -> Plan {
        let spots = FieldSpot.allCases.filter { dh || $0 != .dh }
        guard Set(roster.map(\.id)).count == roster.count, roster.allSatisfy({ p in
            (0...100).contains(p.vsLeft) && (0...100).contains(p.vsRight)
                && p.defense.values.allSatisfy { (0...100).contains($0) }
        }) else { throw Failure.invalidRoster }
        let eligible = roster.filter { $0.available && !excluded.contains($0.id) }
        let fixed = Set(locks.values)
        guard fixed.count == locks.count, locks.allSatisfy({ spot, id in
            spots.contains(spot) && eligible.contains { $0.id == id && (spot == .dh || $0.defense[spot] != nil) }
        }) else { throw Failure.invalidLock }

        // Descending masks prevent reusing the current batter. Stable iteration breaks ties.
        let count = 1 << spots.count
        var plans = [Plan?](repeating: nil, count: count)
        plans[0] = Plan()
        for player in eligible.sorted(by: { $0.id < $1.id }) {
            let options = spots.enumerated().filter { _, spot in
                if let id = locks[spot] { return id == player.id }
                return !fixed.contains(player.id) && (spot == .dh || player.defense[spot] != nil)
            }
            for mask in (0..<count).reversed() {
                guard let base = plans[mask] else { continue }
                for (index, spot) in options {
                    let next = mask | (1 << index)
                    if next == mask { continue }
                    let field = spot == .dh ? 0 : (player.defense[spot] ?? 0)
                    let score = base.score + 7 * player.bat(left: left) + 3 * field
                    if score > (plans[next]?.score ?? -1) {
                        var plan = base
                        plan.starters[spot] = player
                        plan.score = score
                        plans[next] = plan
                    }
                }
            }
        }
        // Fill defensive holes before using DH when the roster is short.
        func rank(_ plan: Plan) -> (Int, Int, Int) {
            let n = plan.starters.count
            return (n - (plan.starters[.dh] == nil ? 0 : 1), n, plan.score)
        }
        return plans.compactMap { $0 }.max { rank($0) < rank($1) } ?? Plan()
    }
}
