import Combine
import Foundation

/// What the game said last, for one screen: the connection, the save and its players. A
/// screen adds what it asks for. At most one request is under way, and an answer to any
/// but the newest question is thrown away.
@MainActor
class GameModel: ObservableObject {
    enum Link: Equatable {
        case connecting, connected, waiting, disconnected
        case refused(StudioReadonlyCode)
        case unreliable
    }

    // Changed only here and by the screen's own model.
    @Published var link = Link.connecting
    @Published var save: SaveInfo?
    @Published var roster: Roster?
    @Published var notice: String?
    @Published private(set) var lastRead: Date?
    @Published var search = ""

    /// Where the search was typed and the choices were made, also if no player was chosen.
    /// Kept while nothing can be read and while the screen is closed.
    private var seen: SaveIdentity?

    private var number: UInt64 = 0
    private var startedAt: TimeInterval?
    private var timer: AnyCancellable?
    private var isStopped = false

    /// How long an unanswered request leaves the last result on screen. An answer that
    /// takes longer is not used at all.
    var patience: TimeInterval = 3
    var interval: TimeInterval = 2

    var isReading: Bool { startedAt != nil }
    var found: [Player] { roster?.search(search) ?? [] }

    // MARK: For the screen's own model

    /// Sends the question as it is now, and has the answer go through `accepts(number)`.
    func ask(_ number: UInt64) {}
    /// Takes away what nobody can vouch for any more.
    func dropResult() {}

    /// Before every answer is used. False if it came too late or to an old question.
    func accepts(_ asked: UInt64) -> Bool {
        let late = isLate // whether or not `tick` has noticed
        startedAt = nil
        guard !isStopped else { return false }
        if late { giveUp() }
        guard !late, asked == number else {
            refresh()
            return false
        }
        lastRead = Date()
        return true
    }

    /// For every roster that was read. Another save or club than the last one seen takes the
    /// search along, whether or not a player was chosen in it. Another day does not.
    func arrive(_ identity: SaveIdentity) -> ReadChange? {
        defer { seen = identity }
        guard let seen else { return nil }
        let change: ReadChange? = seen.generation != identity.generation ? .save
            : seen.teamID != identity.teamID ? .team : nil
        if change != nil { search = "" }
        return change
    }

    /// The question is another one now.
    func askAgain() {
        number += 1
        dropResult()
        notice = nil
        refresh()
    }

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
        notice = nil
        lastRead = nil
        dropResult()
    }

    func tick() {
        if isLate { giveUp() }
        refresh()
    }

    /// At most one request is under way, also after it is too late, so that none pile up
    /// behind a game that does not answer. `accepts` starts the next.
    func refresh() {
        guard startedAt == nil, !isStopped else { return }
        startedAt = TeamReader.now
        ask(number)
    }

    private var isLate: Bool { startedAt.map { TeamReader.now - $0 >= patience } ?? false }

    /// Nobody can say any more whether what is on screen is still true. The choice stays
    /// and is checked with the next answer.
    private func giveUp() {
        dropResult()
        link = .waiting
    }
}
