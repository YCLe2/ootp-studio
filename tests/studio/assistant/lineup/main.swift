let roster = SampleLineup.roster
for left in [false, true] {
    for dh in [false, true] {
        let team = try Lineup.solve(roster, left: left, dh: dh).starters
        let ids = Set(team.values.map(\.id))
        precondition(ids.count == (dh ? 9 : 8) && team.count == ids.count)
        precondition((team[.dh] != nil) == dh && !ids.contains(14))
        precondition(team[.catcher]?.id == (left ? 2 : 1))
        let reversed = try Lineup.solve(roster.reversed(), left: left, dh: dh)
        precondition(team.mapValues(\.id) == reversed.starters.mapValues(\.id))
    }
}
let gap = try Lineup.solve(roster, left: false, dh: true, excluded: [1,2])
precondition(gap.starters.count == 8 && gap.starters[.catcher] == nil)
let locked = try Lineup.solve(roster, left: true, dh: true, locks: [.catcher: 1])
precondition(locked.starters[.catcher]?.id == 1)
for locks: [FieldSpot: Int] in [[.catcher: 2, .first: 2], [.center: 14], [.catcher: 3],
                               [.dh: 1], [.left: 7], [.first: 500]] {
    do {
        _ = try Lineup.solve(roster, left: true, dh: false, excluded: [7], locks: locks)
        fatalError("accepted impossible locks")
    } catch Lineup.Failure.invalidLock {}
}
do {
    _ = try Lineup.solve(roster + [roster[0]], left: false, dh: true)
    fatalError("duplicate id")
} catch Lineup.Failure.invalidRoster {}

// Taking the best catcher first would leave first base vacant.
let pair = try Lineup.solve(Array(roster.prefix(2)), left: true, dh: true)
precondition(pair.starters[.catcher]?.id == 1 && pair.starters[.first]?.id == 2)
precondition(pair.starters[.dh] == nil)
precondition(pair.score == 7 * (58 + 78) + 3 * (84 + 60))

// Compare with exhaustive enumeration where both defenders have several viable replacements.
for seed in 1...32 {
    var pool: [LineupBatter] = []
    for id in 1...6 {
        let bat = (seed * id * 7) % 101
        let glove: [FieldSpot: Int] = [.second: (id * 31 + seed) % 101, .short: (id * 11 * seed) % 101]
        pool.append(LineupBatter(id: id, name: "test", vsLeft: 0, vsRight: bat, defense: glove, available: true))
    }
    var best = 0
    for a in pool {
        for b in pool where b.id != a.id {
            for c in pool where c.id != a.id && c.id != b.id {
                let bat = a.vsRight + b.vsRight + c.vsRight
                let glove = a.defense[.second]! + b.defense[.short]!
                best = max(best, 7 * bat + 3 * glove)
            }
        }
    }
    let result = try Lineup.solve(pool, left: false, dh: true)
    precondition(result.score == best)
}
print("Assistant lineup checks passed")
