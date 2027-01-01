enum BattingOrder {
    // Thousandths. No rating conversion or additional platoon bonus.
    struct Rates {
        let obp, iso: Int
        var valid: Bool { (0...1000).contains(obp) && (0...3000).contains(iso) }
    }

    struct Entry {
        let spot: FieldSpot
        let batter: LineupBatter
        let rates: Rates
    }

    // Provisional importance of reaching base and extra bases by lineup slot.
    // These weights rank orders only. They do not estimate runs.
    static let weights = [(16, 3), (14, 10), (10, 8), (10, 13), (9, 10),
                          (9, 8), (8, 7), (7, 6), (7, 4)]

    static func recommend(_ team: Lineup.Plan, dh: Bool,
                          rates: (LineupBatter) -> Rates?) -> [Entry]? {
        let spots = FieldSpot.allCases.filter { dh || $0 != .dh }
        var players: [Entry] = []
        for spot in spots {
            guard let p = team.starters[spot], let line = rates(p), line.valid else { return nil }
            players.append(Entry(spot: spot, batter: p, rates: line))
        }
        guard Set(players.map { $0.batter.id }).count == spots.count else { return nil }
        // Each mask is the set already assigned to the first k slots.
        let count = 1 << players.count
        var best = Array(repeating: -1, count: count)
        var last = Array(repeating: 0, count: count)
        best[0] = 0
        for mask in 0..<(count - 1) {
            let (reach, power) = weights[mask.nonzeroBitCount]
            for i in players.indices where mask & (1 << i) == 0 {
                let next = mask | (1 << i)
                let line = players[i].rates
                let score = best[mask] + reach * line.obp + power * line.iso
                if score > best[next] {
                    best[next] = score
                    last[next] = i
                }
            }
        }
        var result: [Entry] = []
        var mask = count - 1
        while mask != 0 {
            let i = last[mask]
            result.append(players[i])
            mask ^= 1 << i
        }
        return result.reversed()
    }
}
