import Foundation

enum StatKind: Int, CaseIterable, Identifiable {
    case batting = 1, pitching = 2
    var id: Int { rawValue }
    var raw: StudioReadonlyKind { StudioReadonlyKind(UInt32(rawValue)) }
}

struct League: Identifiable, Hashable {
    let id: Int32
    let name: String
}

/// All that the user chose. The reader answers one of these at a time.
struct CompareQuery: Equatable {
    var players: [Player?] = [nil, nil]
    /// Where the players were last seen. They are dropped in any other save or team.
    var basis: SaveIdentity?
    var seasonsBack: UInt32 = 0
    /// nil: pitching for two pitchers, otherwise batting.
    var kind: StatKind?
    var leagueID: Int32 = 0 // 0: the club's
    var plateAppearances: Int32 = 0 // 0: the smaller of the two
    var outs: Int32 = 0
}

struct Comparison {
    let result: StudioComparison
    let kind: StatKind
    let season: Int32
    let clubLeagueID: Int32
    let leagueName: String
    /// Leagues either player has lines of, of the kind shown.
    let leagues: [League]
    /// There are lines of a league that is not supported.
    let hasExcluded: Bool
    let players: [Player]

    var leagueID: Int32 { result.league_id }
    var sides: [StudioCompareSide] { [result.sides.0, result.sides.1] }
}

struct Reading {
    var outcome: ReadOutcome
    var save: SaveInfo?
    var roster: Roster?
    var players: [Player?] = [nil, nil]
    var comparison: Comparison?
    /// Why the seasons could not be read although the roster was.
    var statsRefusal: ReadOutcome?
    var change: ReadChange?
}

/// Reads what the comparison shows: season lines, and never the Editor's fields.
final class GameReader: TeamReader, @unchecked Sendable {
    private let stats = UnsafeMutablePointer<StudioStatsView>.allocate(capacity: 1)
    private var lastAsked: (players: [Int32], seasonsBack: UInt32) = ([], 0)

    override init(ask: @escaping StudioTeamViewAsk, user: UnsafeMutableRawPointer?) {
        memset(stats, 0, MemoryLayout<StudioStatsView>.size)
        super.init(ask: ask, user: user)
    }

    deinit { stats.deallocate() }

    /// Answers on the main thread.
    func read(_ query: CompareQuery, limit: TimeInterval,
              done: @escaping @MainActor (Reading) -> Void) {
        queue.async {
            self.deadline = Self.now + limit
            let reading = self.readNow(query)
            DispatchQueue.main.async { done(reading) }
        }
    }

    private func readNow(_ query: CompareQuery) -> Reading {
        let outcome = readTeam()
        guard outcome == .read else {
            studio_stats_view_clear(stats)
            return Reading(outcome: outcome)
        }
        var reading = Reading(outcome: .read)
        reading.roster = roster
        reading.save = save
        reading.players = keep(query.players, basis: query.basis, change: &reading.change)
        compare(query, into: &reading)
        return reading
    }

    private func compare(_ query: CompareQuery, into reading: inout Reading) {
        let players = reading.players.compactMap { $0 }
        let ids = players.map(\.id)
        studio_ui_select(team, ids, ids.count)
        guard players.count == 2 else {
            studio_stats_view_clear(stats)
            lastAsked = ([], 0)
            return
        }
        let before = stats.pointee.revision
        let change = studio_stats_view_refresh(stats, team, query.seasonsBack,
                                               Self.askInTime, me)
        guard change == STUDIO_STATS_VIEW_SAME || change == STUDIO_STATS_VIEW_CHANGED else {
            reading.statsRefusal = change == STUDIO_STATS_VIEW_DISCONNECTED
                ? .disconnected : .refused(stats.pointee.code)
            return
        }
        if reading.change == nil, before != 0, before != stats.pointee.revision,
           lastAsked.players == ids, lastAsked.seasonsBack == query.seasonsBack {
            reading.change = .stats
        }
        lastAsked = (ids, query.seasonsBack)

        let lines = (0..<stats.pointee.stats.line_count).map { studio_ui_line(stats, $0) }
        let kind = query.kind ??
            (studio_ui_position(stats, 0) == 1 && studio_ui_position(stats, 1) == 1
                ? .pitching : .batting)
        // Another league only while one of the two has lines of it, of the kind shown.
        let league = lines.contains {
            !$0.excluded && $0.league_id == query.leagueID && $0.kind == Int32(kind.rawValue)
        } ? query.leagueID : 0
        var result = StudioComparison()
        studio_compare(stats, kind.raw, league,
                       kind == .batting ? query.plateAppearances : query.outs, &result)
        var leagues: [League] = []
        for line in lines where !line.excluded && line.kind == Int32(kind.rawValue) {
            if !leagues.contains(where: { $0.id == line.league_id }) {
                leagues.append(League(id: line.league_id,
                                      name: String(cString: line.league_name)))
            }
        }
        let named = String(cString: studio_ui_compared_league(&result))
        reading.comparison = Comparison(
            result: result, kind: kind, season: stats.pointee.stats.season,
            clubLeagueID: stats.pointee.stats.league_id,
            leagueName: !named.isEmpty ? named
                : result.league_id == stats.pointee.stats.league_id
                    ? reading.save?.leagueName ?? "" : lines.first {
                        $0.league_id == result.league_id && !$0.excluded
                    }.map { String(cString: $0.league_name) } ?? "",
            leagues: leagues,
            hasExcluded: lines.contains { $0.excluded && $0.kind == Int32(kind.rawValue) },
            players: players)
    }
}
