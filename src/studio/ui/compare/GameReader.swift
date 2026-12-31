import Foundation

/// The save, team and day that what is on screen belongs to.
struct SaveIdentity: Equatable {
    let generation: UInt64
    let teamID: Int32
    let date: UInt32

    init(_ identity: StudioReadonlyIdentity) {
        generation = identity.generation
        teamID = identity.team_id
        date = identity.date
    }
}

struct SaveInfo: Equatable {
    let identity: SaveIdentity
    let teamName: String
    let leagueName: String
}

struct Player: Identifiable, Hashable {
    let id: Int32
    let birthDate: UInt32
    let name: String
    let originalName: String

    init(_ player: StudioUIPlayer) {
        id = player.player_id
        birthDate = player.birth_date
        originalName = String(cString: player.original_name)
        let shown = String(cString: player.name)
        name = !shown.isEmpty ? shown
            : !originalName.isEmpty ? originalName : "선수 \(player.player_id)"
    }
}

/// A copy of the team view that never changes, so any thread may search it.
final class Roster: @unchecked Sendable {
    private let view: UnsafeMutablePointer<StudioTeamView>
    let players: [Player]
    let isTruncated: Bool

    init(copying source: UnsafePointer<StudioTeamView>) {
        view = .allocate(capacity: 1)
        view.initialize(from: source, count: 1)
        let copy = view
        players = (0..<source.pointee.roster.count).map {
            Player(studio_ui_player(copy, $0))
        }
        isTruncated = source.pointee.roster.truncated
    }

    deinit { view.deallocate() }

    func search(_ text: String) -> [Player] {
        guard !players.isEmpty else { return [] }
        var positions = [UInt32](repeating: 0, count: players.count)
        let found = studio_team_view_search(view, text, &positions, positions.count)
        return positions.prefix(min(found, positions.count)).map { players[Int($0)] }
    }
}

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
    enum Outcome: Equatable {
        case read
        case refused(StudioReadonlyCode)
        case disconnected
        /// The roster has the same ID twice.
        case unreliable
    }
    enum Change: Equatable { case save, team, date, players, stats }

    var outcome: Outcome
    var save: SaveInfo?
    var roster: Roster?
    var players: [Player?] = [nil, nil]
    var comparison: Comparison?
    /// Why the seasons could not be read although the roster was.
    var statsRefusal: Outcome?
    var change: Change?
}

/// Owns the copies of the game's data. All of it, and every request to the game, stays
/// on one queue of its own, so a slow game never holds up the main thread.
final class GameReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ootp-studio.reader", qos: .userInitiated)
    private let ask: StudioTeamViewAsk
    private let user: UnsafeMutableRawPointer?
    private let team = UnsafeMutablePointer<StudioTeamView>.allocate(capacity: 1)
    private let stats = UnsafeMutablePointer<StudioStatsView>.allocate(capacity: 1)
    private var roster: Roster?
    private var rosterSnapshot: UInt64 = 0
    private var lastAsked: (players: [Int32], seasonsBack: UInt32) = ([], 0)
    private var deadline: TimeInterval = 0

    /// The user pointer has to outlive the reader.
    init(ask: @escaping StudioTeamViewAsk, user: UnsafeMutableRawPointer?) {
        self.ask = ask
        self.user = user
        // As the C side wants them: zeroed.
        for (memory, size) in [(UnsafeMutableRawPointer(team), MemoryLayout<StudioTeamView>.size),
                               (UnsafeMutableRawPointer(stats), MemoryLayout<StudioStatsView>.size)] {
            memset(memory, 0, size)
        }
    }

    deinit {
        team.deallocate()
        stats.deallocate()
    }

    /// Counts neither sleep nor changes of the clock.
    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Answers on the main thread. The limit is for all requests of this reading
    /// together: after it the game is asked nothing more, as nobody waits for that.
    func read(_ query: CompareQuery, limit: TimeInterval,
              done: @escaping @MainActor (Reading) -> Void) {
        queue.async {
            self.deadline = Self.now + limit
            let reading = self.readNow(query)
            DispatchQueue.main.async { done(reading) }
        }
    }

    /// What the C side asks through; the user is the reader, which `read` keeps alive.
    private static let askInTime: StudioTeamViewAsk = { user, request, reply in
        let reader = Unmanaged<GameReader>.fromOpaque(user!).takeUnretainedValue()
        guard now < reader.deadline else {
            memset(reply!, 0, MemoryLayout<StudioReadonlyReply>.size)
            return false
        }
        return reader.ask(reader.user, request, reply)
    }
    private var me: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    private func readNow(_ query: CompareQuery) -> Reading {
        let change = studio_team_view_refresh(team, Self.askInTime, me)
        let failure: Reading.Outcome? = switch change {
        case STUDIO_TEAM_VIEW_DISCONNECTED: .disconnected
        case STUDIO_TEAM_VIEW_REFUSED: .refused(team.pointee.code)
        case STUDIO_TEAM_VIEW_UNRELIABLE: .unreliable
        default: nil
        }
        if let failure {
            studio_stats_view_clear(stats)
            roster = nil
            return Reading(outcome: failure)
        }
        if roster == nil || rosterSnapshot != team.pointee.snapshot {
            roster = Roster(copying: team)
            rosterSnapshot = team.pointee.snapshot
        }
        let identity = SaveIdentity(team.pointee.roster.identity)
        var reading = Reading(outcome: .read)
        reading.roster = roster
        reading.save = SaveInfo(identity: identity,
                                teamName: String(cString: studio_ui_team_name(team)),
                                leagueName: String(cString: studio_ui_league_name(team)))
        reading.players = keep(query, identity: identity, change: &reading.change)
        compare(query, into: &reading)
        return reading
    }

    /// The chosen players that are still the same people on the same team. A new day
    /// keeps them, once the roster of that day has them.
    private func keep(_ query: CompareQuery, identity: SaveIdentity,
                      change: inout Reading.Change?) -> [Player?] {
        if let basis = query.basis, basis != identity {
            change = basis.generation != identity.generation ? .save
                : basis.teamID != identity.teamID ? .team : .date
            if change != .date { return [nil, nil] }
        }
        let kept = query.players.map { player -> Player? in
            guard let player else { return nil }
            // The team view refuses a roster with an ID twice. Never pick one of them.
            let known = roster!.players.filter { $0.id == player.id }
            guard known.count == 1, known[0].birthDate == player.birthDate else { return nil }
            return known[0]
        }
        if zip(kept, query.players).contains(where: { ($0 == nil) != ($1 == nil) }) {
            change = .players
        }
        return kept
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
