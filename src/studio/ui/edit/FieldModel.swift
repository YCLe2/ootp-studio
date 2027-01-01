import Foundation

/// What the screen with a real player's raw values shows. There is nothing here that can
/// change one.
@MainActor
final class FieldModel: GameModel {
    /// A row of the table: a field whose meaning is confirmed, with its value.
    struct Row: Identifiable, Equatable {
        let field: EditField
        let raw: Int
        var id: FieldID { field.id }
        /// On the game's 20 to 80 scale, if its formula is known.
        var shown: Int? { field.formula.map { $0.shown(raw) } }
    }

    let catalog: FieldCatalog?
    @Published private(set) var query = FieldQuery()
    @Published private(set) var values: FieldValues?
    @Published private(set) var refusal: ReadOutcome?
    @Published var visibility = EditModel.Visibility.all

    private let reader: FieldReader

    init(reader: FieldReader, catalog: FieldCatalog?) {
        self.reader = reader
        self.catalog = catalog
    }

    override func ask(_ number: UInt64) {
        reader.read(query, limit: patience) { [weak self] in
            if let self, accepts(number) { use($0) }
        }
    }

    override func dropResult() {
        values = nil
        refusal = nil
    }

    private func use(_ reading: FieldReading) {
        switch reading.outcome {
        case .disconnected: clear(link: .disconnected)
        case .unreliable: clear(link: .unreliable)
        case .refused(let code):
            // As in the comparison: the choice is checked again before it is used.
            let chosen = Messages.isPassing(code) ? query : nil
            let typed = search
            clear(link: .refused(code))
            if let chosen { query = chosen; search = typed }
        case .read:
            link = .connected
            save = reading.save
            if roster !== reading.roster { roster = reading.roster }
            query.player = reading.player
            query.basis = reading.player == nil ? nil : reading.save?.identity
            if values != reading.values { values = reading.values }
            refusal = reading.refusal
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
        notice = nil
        search = ""
        query.player = nil
        query.basis = nil
        dropResult()
    }

    // MARK: Choosing

    func choose(_ player: Player) {
        guard player != query.player else { return }
        query.player = player
        query.basis = save?.identity
        askAgain()
    }

    func setTab(_ tab: FieldTab) {
        guard tab != query.tab, tab.group != nil else { return }
        query.tab = tab
        askAgain()
    }

    func step(_ by: Int) {
        let list = found
        guard !list.isEmpty else { return }
        guard let now = list.firstIndex(where: { $0.id == query.player?.id }) else {
            return choose(list[by > 0 ? 0 : list.count - 1])
        }
        choose(list[min(max(now + by, 0), list.count - 1)])
    }

    func chooseFirst() { if let first = found.first { choose(first) } }

    // MARK: Showing

    /// In the order of the catalog. A value whose place the catalog does not confirm is
    /// not shown, whatever the host sent.
    var rows: [Row] {
        guard let values else { return [] }
        return fields.filter(\.isConfirmed).compactMap { field in
            values.values[field.place].map { Row(field: field, raw: $0) }
        }
    }

    /// Fields of this tab that are left out as nobody can say for sure what they mean.
    var unreadCount: Int { fields.filter { !$0.isConfirmed }.count }

    var leavesOutPotential: Bool { fields.contains { !$0.isConfirmed && $0.id.group.hasSuffix("잠재") } }

    private var fields: [EditField] {
        (catalog?.fields ?? []).filter {
            FieldTab.of($0.id.group) == query.tab &&
                (visibility == .all || $0.isHidden == (visibility == .hidden))
        }
    }

    var age: Int? {
        guard let save, let player = query.player else { return nil }
        return Messages.age(born: player.birthDate, on: save.identity.date)
    }
}
