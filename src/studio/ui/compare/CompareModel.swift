import Combine
import Foundation

/// What the comparison screen shows. Every choice of the user starts a new request; an
/// answer to any but the newest one is thrown away.
@MainActor
final class CompareModel: ObservableObject {
    enum Link: Equatable {
        case connecting, connected, waiting, disconnected
        case refused(StudioReadonlyCode)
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
    private var startedAt: Date?
    private var lastKind = StatKind.batting // so that a new request does not flip it
    private var timer: AnyCancellable?

    /// How long an unanswered request leaves the last result on screen.
    var patience: TimeInterval = 3

    init(reader: GameReader) {
        self.reader = reader
    }

    var isReading: Bool { startedAt != nil }
    var found: [Player] { roster?.search(search) ?? [] }
    var hasBoth: Bool { query.players.allSatisfy { $0 != nil } }

    // MARK: Asking

    func start(every seconds: TimeInterval = 2) {
        refresh()
        timer = Timer.publish(every: seconds, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    func stop() { timer = nil }

    func tick() {
        if let startedAt, Date().timeIntervalSince(startedAt) >= patience {
            // Nobody can say any more whether this is still true.
            comparison = nil
            link = .waiting
        }
        refresh()
    }

    /// At most one request is under way; `receive` starts the next.
    func refresh() {
        guard startedAt == nil else { return }
        startedAt = Date()
        let asked = number
        reader.read(query) { [weak self] in self?.receive($0, asked: asked) }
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
        startedAt = nil
        guard asked == number else { return refresh() }
        lastRead = Date()
        switch reading.outcome {
        case .disconnected:
            clear(link: .disconnected)
        case .refused(let code):
            // The choice may be right again in a moment, and is checked against the
            // save, day and birth dates before it is used.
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
            if let comparison = reading.comparison, query.leagueID != 0,
               comparison.leagueID != query.leagueID { query.leagueID = 0 }
            comparison = reading.comparison
            if let comparison, comparison.kind != lastKind {
                lastKind = comparison.kind
                targetText = "" // in the other unit
            }
            statsRefusal = reading.statsRefusal
            if let change = reading.change {
                notice = Messages.notice(change)
                if change == .save || change == .team { search = "" }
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
