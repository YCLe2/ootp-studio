import Foundation

/// What the comparison screen shows. Every choice of the user starts a new request.
@MainActor
final class CompareModel: GameModel {
    @Published private(set) var query = CompareQuery()
    @Published private(set) var comparison: Comparison?
    @Published private(set) var statsRefusal: ReadOutcome?
    /// The place that the next chosen player takes.
    @Published private(set) var activeSlot = 0
    /// The playing time being typed; used only by `applyTargetText`.
    @Published var targetText = "" { didSet { isTargetWrong = false } }
    @Published private(set) var isTargetWrong = false

    private let reader: GameReader
    private var lastKind = StatKind.batting // so that a new request does not flip it

    init(reader: GameReader) {
        self.reader = reader
    }

    var hasBoth: Bool { query.players.allSatisfy { $0 != nil } }

    // MARK: Asking

    override func ask(_ number: UInt64) {
        reader.read(query, limit: patience) { [weak self] in
            if let self, accepts(number) { use($0) }
        }
    }

    override func dropResult() {
        comparison = nil
        statsRefusal = nil
    }

    private func change(_ edit: (inout CompareQuery) -> Void) {
        var next = query
        edit(&next)
        guard next != query else { return }
        query = next
        askAgain()
    }

    private func use(_ reading: Reading) {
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
            let moved = reading.save.flatMap { arrive($0.identity) }
            if moved != nil { query.leagueID = 0 } // of the other save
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
            if let change = moved ?? reading.change {
                notice = Messages.notice(change)
            } else if let leagueLost {
                notice = Messages.leagueLost(leagueLost)
            }
        }
    }

    private func clear(link: Link) {
        self.link = link
        save = nil
        roster = nil
        dropResult()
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
