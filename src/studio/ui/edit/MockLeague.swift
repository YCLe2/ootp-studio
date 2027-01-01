import Foundation

/// Made-up leagues, and everything that can keep a league from being used. They go through the
/// same checks as a host's would.
enum MockLeague: String, CaseIterable, Identifiable {
    case first = "가상 1부 기준", second = "가상 2부 기준", off = "상대평가 꺼짐",
         changing = "평균이 바뀌는 중", missing = "리그 정보 없음", yesterday = "어제의 평균"
    var id: String { rawValue }

    /// In the order of league.h. No league has these.
    private static let high: [Int32] = [415, 395, 420, 405, 390, 425, 400, 418]
    private static let low: [Int32] = [335, 310, 342, 328, 318, 350, 325, 372]

    private func look(_ averages: [Int32], id: Int32, name: String) -> StudioLeagueLook {
        var look = StudioLeagueLook()
        look.relative = true
        look.league.league_id = id
        studio_ui_set_scale_name(&look.league, name)
        for (i, average) in averages.enumerated() {
            studio_ui_set_ability(&look.league, UInt32(i),
                                  StudioUIAbility(average: average, spread: 36.5 + Double(i) * 2.25))
        }
        return look
    }

    func reading(_ now: StudioReadonlyIdentity) -> LeagueReading {
        var before = self == .second ? look(Self.low, id: 902, name: "가상 2부")
            : look(Self.high, id: 901, name: "가상 1부")
        if self == .off { before.relative = false }
        if self == .missing { before.league.league_id = 0 }
        var after = before
        if self == .changing { after.relative = false }
        var sent = StudioLeagueScale()
        studio_league_take(&before, &after, &sent)
        var identity = now
        if self == .yesterday { identity.date -= 1 }
        return LeagueReading(sent, identity: SaveIdentity(identity))
    }
}
