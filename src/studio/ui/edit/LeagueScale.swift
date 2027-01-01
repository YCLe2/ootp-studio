import Foundation

/// How the game shows an ability relative to the averages of a league, as in
/// tests/studio/live/scale.py. It was checked in one save on one day, so only the mock editor
/// uses it: real players' abilities stay "미확인" (plan/02-pipeline/league-scale.txt).
struct LeagueScale: Equatable {
    struct Average: Equatable {
        let average: Int
        let spread: Double
    }

    let id: Int
    let name: String
    /// By the name of the ability, the same against left and right handers.
    let averages: [String: Average]

    /// In the order of league.h.
    static let abilities = ["갭", "파워", "선구안", "삼진 회피", "BABIP", "제구", "피홈런 억제", "피BABIP"]
    static let groundBalls = FieldID(group: "투구 기타", name: "땅볼 성향")

    /// The ability that a field is of, if the game shows it relative to a league.
    static func ability(of field: FieldID) -> String? {
        let name = field.name.components(separatedBy: " (")[0]
        guard let place = abilities.firstIndex(of: name) else { return nil }
        return field.group == (place < 5 ? "타격" : "투구") ? name : nil
    }

    /// Before the scale of the screens. Nil without what the ability needs, or if the sum leads
    /// to no ability.
    func value(_ raw: Int, of ability: String, groundBalls: Int?) -> Int? {
        guard let league = averages[ability] else { return nil }
        guard let value = Self.scaled(raw, league.average, league.spread) else { return nil }
        guard ability == "피홈런 억제" else { return value }
        return groundBalls.flatMap { Self.grounded(value, $0) }
    }

    func shown(_ raw: Int, of ability: String, groundBalls: Int?) -> Int? {
        value(raw, of: ability, groundBalls: groundBalls).map(Self.onScale)
    }

    // MARK: The formula. The game mixes floats and doubles, and both are kept.

    private static let stored: [Double] = [1, 150, 300, 400, 500, 600]
    private static let effects: [Double] = [1, 75, 375, 775, 1375, 2225]
    private static let homers: [Double] = [60, 35, 20, 12.5, 6, 2]

    private static func single(_ value: Double) -> Double { Double(Float(value)) }

    /// Of the game's 16 bits for an ability.
    private static let largest = 32767.0

    /// Towards zero. `Int` would stop the app on what is no number or too large.
    private static func whole(_ value: Double) -> Int? {
        value.isFinite && abs(value) <= largest ? Int(value) : nil
    }

    /// Nil if it is no quotient: `max` and `min` would pass over that.
    private static func over(_ value: Double, _ by: Double) -> Double? {
        guard by.isFinite, by > 0 else { return nil }
        let result = value / by
        return result.isFinite ? result : nil
    }

    private static func effect(_ raw: Int, _ steps: [Double]) -> Double {
        guard raw >= 2 else { return steps[0] }
        let at = (0..<4).first { Double(raw) < stored[$0 + 1] } ?? 4
        let part = single((Double(raw) - stored[at]) / (stored[at + 1] - stored[at]))
        return (1 - part) * steps[at] + part * steps[at + 1]
    }

    private static func ability(worth: Double) -> Double? {
        guard worth > effects[0] else { return 1 }
        let at = (0..<4).first { worth < effects[$0 + 1] } ?? 4
        guard worth > effects[at] else { return stored[at] }
        let part = single((worth - effects[at]) / (effects[at + 1] - effects[at]))
        return whole((1 - part) * stored[at] + single(part * stored[at + 1]) + 0.5).map(Double.init)
    }

    static func scaled(_ raw: Int, _ average: Int, _ spread: Double) -> Int? {
        guard raw != 0 else { return 0 }
        let own = effect(raw, effects), usual = effect(average, effects)
        guard let times = over(own, usual), let inverse = over(775, usual),
              spread.isFinite, let away = over(Double(raw - average), max(Double(average / 10), spread)) else { return nil }
        var worth = times * 775
        let lift = (inverse + 1) * 0.5, root = lift.squareRoot()
        let spread = max(Double(average / 10), spread)
        var width = raw > average ? spread / root : spread * root
        if width > 50 { width = (width + 50) * 0.5 }
        if usual < own, lift > 1 { worth /= root }
        guard let level = ability(worth: worth) else { return nil }
        var value = max(1, (level + width * away + 400) * 0.5)
        if value > 500, value > Double(raw) { value = (value + Double(max(500, raw))) * 0.5 }
        return whole(value)
    }

    /// Home runs allowed once more, by how many balls stay on the ground.
    static func grounded(_ value: Int, _ groundBalls: Int) -> Int? {
        var allowed = effect(value, homers)
        if groundBalls != 0 { allowed = max(0, allowed / min(max(Double(groundBalls) / 54, 0.5), 1.5)) }
        guard allowed <= homers[0] else { return 1 }
        let at = (0..<4).first { allowed > homers[$0 + 1] } ?? 4
        guard allowed < homers[at] else { return Int(stored[at]) }
        let part = single((allowed - homers[at + 1]) / (homers[at] - homers[at + 1]))
        return whole((1 - part) * stored[at + 1] + single(part * stored[at]) + 0.5).map { max(1, $0) }
    }

    /// 600 bent into 250, and then as for every other value.
    static func onScale(_ value: Int) -> Int {
        guard value != 0 else { return 0 }
        let value = min(value, 600)
        let bends = [(1, 150, -65.0, 10.0), (150, 300, 10, 60), (300, 350, 60, 75), (350, 400, 75, 100),
                     (400, 500, 100, 200), (500, 601, 200, 250)]
        let (low, high, start, end) = bends.first { value < $0.1 }!
        let span = low == 1 ? 149 : low == 500 ? 100 : high - low
        let part = single(Double(value - low) / Double(span))
        let bent = single(end * part) + (1 - part) * start
        return ShownFormula.general.shown(max(1, Int(bent < 0 ? bent - 0.5 : bent + 0.5)))
    }
}

/// What one answer says about the league, and of which moment it is.
struct LeagueReading: Equatable {
    enum Missing: Equatable {
        case off, changing, unavailable, otherMoment, incomplete

        /// Why there is no converted value. The stored one is shown all the same.
        var text: String {
            switch self {
            case .off: "리그 상대평가가 꺼져 있거나 게임이 평균을 다시 계산하고 있어 환산하지 않습니다"
            case .changing: "값을 읽는 동안 리그 평균이 바뀌어 환산하지 않습니다"
            case .unavailable: "기준 리그의 평균이 없거나 정상이 아니라 환산하지 않습니다"
            case .otherMoment: "리그 평균이 다른 세이브나 날짜의 것이라 환산하지 않습니다"
            case .incomplete: "환산에 필요한 다른 값이 없어 환산하지 않습니다"
            }
        }
    }

    enum Converted: Equatable {
        case shown(Int), missing(Missing)
    }

    let identity: SaveIdentity
    let league: Result<LeagueScale, Missing>

    init(_ sent: StudioLeagueScale, identity: SaveIdentity) {
        self.identity = identity
        switch UInt32(bitPattern: sent.status) {
        case STUDIO_SCALE_ON.rawValue: league = .success(LeagueScale(sent))
        case STUDIO_SCALE_OFF.rawValue: league = .failure(.off)
        case STUDIO_SCALE_CHANGING.rawValue: league = .failure(.changing)
        default: league = .failure(.unavailable)
        }
    }

    /// The league, if this is still of the save, club and day that are shown.
    func current(_ now: SaveIdentity) -> Result<LeagueScale, Missing> {
        identity == now ? league : .failure(.otherMoment)
    }

    /// Nil for a field that no league has to do with.
    func converted(_ field: FieldID, in values: [FieldID: Int], now: SaveIdentity) -> Converted? {
        guard let ability = LeagueScale.ability(of: field) else { return nil }
        switch current(now) {
        case .failure(let missing): return .missing(missing)
        case .success(let league):
            let balls = values[LeagueScale.groundBalls]
            guard let raw = values[field], ability != "피홈런 억제" || balls != nil else { return .missing(.incomplete) }
            return league.shown(raw, of: ability, groundBalls: balls).map { .shown($0) } ?? .missing(.unavailable)
        }
    }
}

extension LeagueReading.Missing: Error {}

extension LeagueScale {
    init(_ sent: StudioLeagueScale) {
        var sent = sent
        var averages: [String: Average] = [:]
        for (i, ability) in Self.abilities.enumerated() {
            let one = studio_ui_ability(&sent, UInt32(i))
            averages[ability] = Average(average: Int(one.average), spread: one.spread)
        }
        self.init(id: Int(sent.league_id), name: String(cString: studio_ui_scale_name(&sent)),
                  averages: averages)
    }
}
