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

/// How asking went, whatever was asked.
enum ReadOutcome: Equatable {
    case read
    case refused(StudioReadonlyCode)
    case disconnected
    /// The roster has the same ID twice.
    case unreliable
}

/// Why what was read before is no longer shown.
enum ReadChange: Equatable { case save, team, date, players, stats }

/// Owns the copy of the club's roster. That, and every request to the game, stays on one
/// queue of its own, so a slow game never holds up the main thread. The comparison and the
/// editor each have a reader, which can ask only for what that screen may show.
class TeamReader: @unchecked Sendable {
    let queue = DispatchQueue(label: "ootp-studio.reader", qos: .userInitiated)
    let user: UnsafeMutableRawPointer?
    let team = UnsafeMutablePointer<StudioTeamView>.allocate(capacity: 1)
    private let ask: StudioTeamViewAsk
    private(set) var roster: Roster?
    private var rosterSnapshot: UInt64 = 0
    /// For all requests of one reading together: after it the game is asked nothing more,
    /// as nobody waits for that.
    var deadline: TimeInterval = 0

    /// The user pointer has to outlive the reader.
    init(ask: @escaping StudioTeamViewAsk, user: UnsafeMutableRawPointer?) {
        self.ask = ask
        self.user = user
        memset(team, 0, MemoryLayout<StudioTeamView>.size) // as the C side wants it
    }

    deinit { team.deallocate() }

    /// Counts neither sleep nor changes of the clock.
    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// What the C side asks through; the user is the reader, which a reading keeps alive.
    static let askInTime: StudioTeamViewAsk = { user, request, reply in
        let reader = Unmanaged<TeamReader>.fromOpaque(user!).takeUnretainedValue()
        guard now < reader.deadline else {
            memset(reply!, 0, MemoryLayout<StudioReadonlyReply>.size)
            return false
        }
        return reader.ask(reader.user, request, reply)
    }
    var me: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    /// The roster as it is now, or why there is none.
    func readTeam() -> ReadOutcome {
        let change = studio_team_view_refresh(team, Self.askInTime, me)
        let failure: ReadOutcome? = switch change {
        case STUDIO_TEAM_VIEW_DISCONNECTED: .disconnected
        case STUDIO_TEAM_VIEW_REFUSED: .refused(team.pointee.code)
        case STUDIO_TEAM_VIEW_UNRELIABLE: .unreliable
        default: nil
        }
        if let failure {
            roster = nil
            return failure
        }
        if roster == nil || rosterSnapshot != team.pointee.snapshot {
            roster = Roster(copying: team)
            rosterSnapshot = team.pointee.snapshot
        }
        return .read
    }

    /// After `readTeam` has read.
    var save: SaveInfo {
        SaveInfo(identity: SaveIdentity(team.pointee.roster.identity),
                 teamName: String(cString: studio_ui_team_name(team)),
                 leagueName: String(cString: studio_ui_league_name(team)))
    }

    /// The chosen players that are still the same people on the same team. A new day
    /// keeps them, once the roster of that day has them.
    func keep(_ players: [Player?], basis: SaveIdentity?,
              change: inout ReadChange?) -> [Player?] {
        let identity = save.identity
        if let basis, basis != identity {
            change = basis.generation != identity.generation ? .save
                : basis.teamID != identity.teamID ? .team : .date
            if change != .date { return players.map { _ in nil } }
        }
        let kept = players.map { player -> Player? in
            guard let player else { return nil }
            // The team view refuses a roster with an ID twice. Never pick one of them.
            let known = roster!.players.filter { $0.id == player.id }
            guard known.count == 1, known[0].birthDate == player.birthDate else { return nil }
            return known[0]
        }
        if zip(kept, players).contains(where: { ($0 == nil) != ($1 == nil) }) {
            change = .players
        }
        return kept
    }
}
