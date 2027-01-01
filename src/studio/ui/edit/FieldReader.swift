import Foundation

/// The same as `studio_client_fields`.
typealias FieldsAsk = @convention(c) (
    UnsafeMutableRawPointer?, UnsafePointer<StudioReadonlyIdentity>?,
    UnsafePointer<StudioReadonlyFieldsQuery>?, UnsafeMutablePointer<StudioReadonlyCode>?,
    UnsafeMutablePointer<StudioReadonlyFields>?) -> Bool

struct FieldQuery: Equatable {
    var player: Player?
    /// Where the player was last seen. They are dropped in any other save or team.
    var basis: SaveIdentity?
    var tab = FieldTab.running
}

/// Raw values of one player and one tab, as they were in the save they belong to.
struct FieldValues: Equatable {
    let identity: SaveIdentity
    let player: Player
    let tab: FieldTab
    let position: Int32
    /// By place in the game's record, as in the catalog.
    let values: [Int: Int]
}

struct FieldReading {
    var outcome: ReadOutcome
    var save: SaveInfo?
    var roster: Roster?
    var player: Player?
    var values: FieldValues?
    /// Why there are no values although the roster was read.
    var refusal: ReadOutcome?
    var change: ReadChange?
}

extension FieldTab {
    /// What the host calls it; nil for a tab of which nothing is read.
    var group: UInt32? {
        switch self {
        case .running: STUDIO_READONLY_RUNNING.rawValue
        case .batting: STUDIO_READONLY_HITTING.rawValue
        case .pitching: STUDIO_READONLY_THROWING.rawValue
        case .fielding: STUDIO_READONLY_FIELDING.rawValue
        case .contract, .other: nil
        }
    }
    static let readable = allCases.filter { $0.group != nil }
}

/// Reads the Editor's fields, which the Assistant must not see. It only reads.
final class FieldReader: TeamReader, @unchecked Sendable {
    private let askFields: FieldsAsk

    init(ask: @escaping StudioTeamViewAsk, fields: @escaping FieldsAsk,
         user: UnsafeMutableRawPointer?) {
        askFields = fields
        super.init(ask: ask, user: user)
    }

    /// Answers on the main thread.
    func read(_ query: FieldQuery, limit: TimeInterval,
              done: @escaping @MainActor (FieldReading) -> Void) {
        queue.async {
            self.deadline = Self.now + limit
            let reading = self.readNow(query)
            DispatchQueue.main.async { done(reading) }
        }
    }

    private func readNow(_ query: FieldQuery) -> FieldReading {
        let outcome = readTeam()
        guard outcome == .read else { return FieldReading(outcome: outcome) }
        var reading = FieldReading(outcome: .read)
        reading.roster = roster
        reading.save = save
        reading.player = keep([query.player], basis: query.basis, change: &reading.change)[0]
        if let player = reading.player, let group = query.tab.group {
            readFields(player, query.tab, group, into: &reading)
        }
        return reading
    }

    private func readFields(_ player: Player, _ tab: FieldTab, _ group: UInt32,
                            into reading: inout FieldReading) {
        var identity = team.pointee.roster.identity
        var query = StudioReadonlyFieldsQuery(player_id: player.id, birth_date: player.birthDate,
                                              group: group)
        var code = STUDIO_READONLY_NO_REPLY
        var fields = StudioReadonlyFields()
        guard Self.now < deadline, askFields(user, &identity, &query, &code, &fields) else {
            return reading.refusal = .disconnected
        }
        guard code == STUDIO_READONLY_OK else { return reading.refusal = .refused(code) }
        // The client has checked that this is the answer to exactly this question.
        var values: [Int: Int] = [:]
        for i in 0..<fields.count {
            let field = studio_ui_field(&fields, i)
            values[Int(field.place)] = Int(field.value)
        }
        reading.values = FieldValues(identity: SaveIdentity(identity), player: player, tab: tab,
                                     position: fields.position, values: values)
    }
}
