import Combine
import Foundation

/// What the comparison screen shows. Every choice of the user starts a new request; an
/// answer to any but the newest one is thrown away.
@MainActor
final class CompareModel: ObservableObject {
    enum Link: Equatable {
        case connecting, connected, waiting, disconnected
        case refused(StudioReadonlyCode)
        case unreliable
    }

    @Published private(set) var link = Link.connecting
    @Published private(set) var save: SaveInfo?
    @Published private(set) var roster: Roster?
    @Published private(set) var query = CompareQuery()
    @Published private(set) var comparison: Comparison?
    @Published private(set) var statsRefusal: Reading.Outcome?
    @Published private(set) var notice: String?
    @Published private(set) var lastRead: Date?
    /// The place that the next chosen player takes.
    @Published private(set) var activeSlot = 0
    @Published var search = ""
    /// The playing time being typed; used only by `applyTargetText`.
    @Published var targetText = "" { didSet { isTargetWrong = false } }
    @Published private(set) var isTargetWrong = false

    private let reader: GameReader
    private var number: UInt64 = 0
    private var startedAt: TimeInterval?
    private var lastKind = StatKind.batting // so that a new request does not flip it
    private var timer: AnyCancellable?
    private var isStopped = false

    /// How long an unanswered request leaves the last result on screen. An answer that
    /// takes longer is not used at all.
    var patience: TimeInterval = 3
    var interval: TimeInterval = 2

    init(reader: GameReader) {
        self.reader = reader
    }

    var isReading: Bool { startedAt != nil }
    var found: [Player] { roster?.search(search) ?? [] }
    var hasBoth: Bool { query.players.allSatisfy { $0 != nil } }

    // MARK: Asking

    /// While the screen is open, and only then. Starting twice leaves one timer.
    func start() {
        isStopped = false
        refresh()
        timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    /// The game is asked nothing more, and an answer still on its way is thrown away. What
    /// was read goes too: nobody watches whether it stays true. Only the choice is kept, and
    /// the next answer checks it against the save, club and birth dates as always.
    func stop() {
        isStopped = true
        timer = nil
        number += 1
        link = .connecting
        save = nil
        roster = nil
        comparison = nil
        statsRefusal = nil
        notice = nil
        lastRead = nil
    }

    func tick() {
        if isLate { giveUp() }
        refresh()
    }

    /// At most one request is under way, also after it is too late, so that none pile up
    /// behind a game that does not answer. `receive` starts the next.
    func refresh() {
        guard startedAt == nil, !isStopped else { return }
        startedAt = GameReader.now
        let asked = number
        reader.read(query, limit: patience) { [weak self] in self?.receive($0, asked: asked) }
    }

    private var isLate: Bool { startedAt.map { GameReader.now - $0 >= patience } ?? false }

    /// Nobody can say any more whether what is on screen is still true. The choice stays
    /// and is checked with the next answer.
    private func giveUp() {
        comparison = nil
        statsRefusal = nil
        link = .waiting
    }

    private func change(_ edit: (inout CompareQuery) -> Void) {
        var next = query
        edit(&next)
        guard next != query else { return }
        query = next
        number += 1
        comparison = nil
        statsRefusal = nil
        notice = nil
        refresh()
    }

    private func receive(_ reading: Reading, asked: UInt64) {
        let late = isLate // whether or not `tick` has noticed
        startedAt = nil
        guard !isStopped else { return }
        if late { giveUp() }
        guard !late, asked == number else { return refresh() }
        lastRead = Date()
        switch reading.outcome {
        case .disconnected:
            clear(link: .disconnected)
        case .unreliable:
            clear(link: .unreliable)
        case .refused(let code):
            // The choice may be right again in a moment, and is checked against the
            // save, team and birth dates before it is used.
            let chosen = Messages.isPassing(code) ? query : nil
            let typed = search
            clear(link: .refused(code))
            if let chosen { query = chosen; search = typed }
        case .read:
            link = .connected
            save = reading.save
            if roster !== reading.roster { roster = reading.roster }
            if query.players != reading.players {
                query.players = reading.players
                activeSlot = reading.players.firstIndex { $0 == nil } ?? activeSlot
            }
            query.basis = query.players.contains { $0 != nil } ? reading.save?.identity : nil
            var leagueLost: StatKind?
            if let comparison = reading.comparison, query.leagueID != 0,
               comparison.leagueID != query.leagueID {
                query.leagueID = 0
                leagueLost = comparison.kind
            }
            comparison = reading.comparison
            if let comparison, comparison.kind != lastKind {
                lastKind = comparison.kind
                targetText = "" // in the other unit
            }
            statsRefusal = reading.statsRefusal
            if let change = reading.change {
                notice = Messages.notice(change)
                if change == .save || change == .team { search = "" }
            } else if let leagueLost {
                notice = Messages.leagueLost(leagueLost)
            }
        }
    }

    private func clear(link: Link) {
        self.link = link
        save = nil
        roster = nil
        comparison = nil
        statsRefusal = nil
        notice = nil
        activeSlot = 0
        search = "" // for players of another club, perhaps
        query.players = [nil, nil]
        query.basis = nil
        query.leagueID = 0
    }

    // MARK: Choosing

    func slot(of player: Player) -> Int? {
        query.players.firstIndex { $0?.id == player.id }
    }

    /// Puts the player in the active place, or takes them out if already chosen.
    func choose(_ player: Player) {
        if let slot = slot(of: player) { return remove(slot) }
        let slot = activeSlot
        change {
            if $0.basis == nil { $0.basis = save?.identity }
            $0.players[slot] = player
            $0.kind = nil
        }
        if let empty = query.players.firstIndex(where: { $0 == nil }) { activeSlot = empty }
    }

    func remove(_ slot: Int) {
        change {
            $0.players[slot] = nil
            $0.kind = nil
            if $0.players.allSatisfy({ $0 == nil }) { $0.basis = nil }
        }
        activeSlot = slot
    }

    func activate(_ slot: Int) { activeSlot = slot }
    func swapPlayers() { change { $0.players.swapAt(0, 1) } }
    func setSeasonsBack(_ value: UInt32) { change { $0.seasonsBack = value } }
    func setLeague(_ id: Int32) { change { $0.leagueID = id } }

    var kind: StatKind { query.kind ?? comparison?.kind ?? lastKind }
    func setKind(_ kind: StatKind) {
        targetText = "" // in the other unit
        change { $0.kind = kind }
    }

    /// Plate appearances or outs; 0 is the smaller of the two players'.
    func target(_ kind: StatKind) -> Int32 {
        kind == .batting ? query.plateAppearances : query.outs
    }

    func setTarget(_ value: Int32, _ kind: StatKind) {
        change {
            if kind == .batting { $0.plateAppearances = value } else { $0.outs = value }
        }
    }

    /// Changes nothing if the text is no such playing time.
    func applyTargetText() {
        guard let value = Playing.parse(targetText, kind) else { return isTargetWrong = true }
        setTarget(value, kind)
    }
}
