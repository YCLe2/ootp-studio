enum SampleLineup {
    static let roster: [LineupBatter] = {
        var players = [LineupBatter]()
        func add(_ name: String, _ left: Int, _ right: Int,
                 _ leftOBP: Int, _ leftISO: Int, _ rightOBP: Int, _ rightISO: Int,
                 _ defense: [FieldSpot: Int], _ available: Bool = true) {
            players.append(LineupBatter(id: players.count + 1, name: name, vsLeft: left,
                                       vsRight: right, defense: defense, available: available,
                                       splits: (.init(obp: leftOBP, iso: leftISO),
                                                .init(obp: rightOBP, iso: rightISO))))
        }
        add("김민석", 58, 69, 310, 133, 335, 168, [.catcher: 84])
        add("박지후", 78, 47, 355, 195, 286, 115, [.catcher: 73, .first: 60])
        add("정시우", 62, 90, 321, 154, 371, 282, [.first: 77])
        add("강도현", 83, 68, 401, 155, 346, 139, [.second: 81, .short: 71])
        add("한재원", 74, 76, 341, 196, 344, 202, [.third: 83, .first: 80])
        add("이태준", 64, 61, 334, 118, 326, 116, [.short: 96, .second: 88])
        add("최현우", 44, 84, 277, 112, 354, 259, [.left: 75, .right: 66])
        add("임건우", 73, 72, 361, 148, 370, 132, [.center: 91, .left: 90])
        add("송준호", 76, 79, 345, 202, 354, 207, [.right: 85, .center: 68])
        add("유지환", 87, 89, 374, 258, 392, 235, [:])
        add("남성민", 89, 54, 356, 292, 302, 132, [.left: 79, .first: 68])
        add("배지훈", 51, 73, 306, 102, 389, 119, [.third: 71, .second: 74, .short: 69])
        add("윤동찬", 86, 51, 367, 259, 304, 110, [.first: 82])
        add("서우진", 99, 99, 415, 320, 415, 320, [.center: 99], false)
        return players
    }()
}
