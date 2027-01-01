enum SampleLineup {
    static let roster: [LineupBatter] = {
        var players = [LineupBatter]()
        func add(_ name: String, _ left: Int, _ right: Int, _ defense: [FieldSpot: Int], _ available: Bool = true) {
            players.append(LineupBatter(id: players.count + 1, name: name, vsLeft: left,
                                       vsRight: right, defense: defense, available: available))
        }
        add("김민석", 58, 69, [.catcher: 84])
        add("박지후", 78, 47, [.catcher: 73, .first: 60])
        add("정시우", 62, 90, [.first: 77])
        add("강도현", 83, 68, [.second: 81, .short: 71])
        add("한재원", 74, 76, [.third: 83, .first: 80])
        add("이태준", 64, 61, [.short: 96, .second: 88])
        add("최현우", 44, 84, [.left: 75, .right: 66])
        add("임건우", 73, 72, [.center: 91, .left: 90])
        add("송준호", 76, 79, [.right: 85, .center: 68])
        add("유지환", 87, 89, [:])
        add("남성민", 89, 54, [.left: 79, .first: 68])
        add("배지훈", 51, 73, [.third: 71, .second: 74, .short: 69])
        add("윤동찬", 86, 51, [.first: 82])
        add("서우진", 99, 99, [.center: 99], false)
        return players
    }()
}
