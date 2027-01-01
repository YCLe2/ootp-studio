import Foundation

/// Whoever or whatever has fields. Only players for now; coaches and clubs have the same shape.
struct EditSubject: Identifiable, Equatable {
    let id: Int
    let name: String
    let position: String
    let club: String
    let birthDate: UInt32
    let hands: String
    var values: [FieldID: Int]
    /// By name of the ability; none for pitchers, whose two sides count differently.
    var splits: [String: SplitAbility] = [:]
}

struct FieldChange: Equatable, Identifiable {
    let field: FieldID
    let before: Int
    let after: Int
    var id: FieldID { field }
    var difference: Int { after - before }
}

/// An ability with both sides and the ratio, as the four values were and as they become.
struct SplitChange: Equatable {
    let name: String
    let before: SplitAbility
    let after: SplitAbility
}

/// One unit that is applied and undone as a whole: one field, or the four values of an ability,
/// which only make sense together.
struct EditJob: Equatable, Identifiable {
    enum Content: Equatable {
        case field(FieldChange)
        case split(SplitChange)
    }

    let id: Int
    let subject: Int
    let content: Content
    let date: UInt32
    var isUndone = false

    /// Also those fields that came out the same: they were part of it.
    var fields: Set<FieldID> {
        switch content {
        case .field(let change): [change.field]
        case .split(let change): Set(SplitAbility.fields(change.name).map(\.id))
        }
    }
}

extension EditSubject {
    /// The subject with all that the job changed put in, or taken back; nil, and so nothing at
    /// all, if any of it is not what the job found or left there. Undoing calculates nothing.
    func with(_ content: EditJob.Content, undo: Bool = false) -> EditSubject? {
        var new = self
        switch content {
        case .field(let change):
            let (from, to) = undo ? (change.after, change.before) : (change.before, change.after)
            guard values[change.field] == from else { return nil }
            new.values[change.field] = to
        case .split(let change):
            let (from, to) = undo ? (change.after, change.before) : (change.before, change.after)
            guard holds(from, change.name) else { return nil }
            new.splits[change.name] = to
            for (part, id) in SplitAbility.fields(change.name) { new.values[id] = Int(to[part]) }
        }
        return new
    }

    /// All four, and the same in the table.
    func holds(_ ability: SplitAbility, _ name: String) -> Bool {
        splits[name] == ability && SplitAbility.fields(name).allSatisfy { values[$0.id] == Int(ability[$0.part]) }
    }
}

enum Entry: Equatable {
    case none, same
    case change(FieldChange)
    case wrong(String)
}

/// The editor on made-up players, in memory only. It knows no game: there is nothing here
/// that could write to one. The rules are those of tests/studio/editor/change.py.
@MainActor
final class EditModel: ObservableObject {
    enum Visibility: String, CaseIterable, Identifiable {
        case all = "모두", open = "공개", hidden = "숨김"
        var id: String { rawValue }
    }

    let catalog: FieldCatalog?
    let date: UInt32
    @Published private(set) var subjects: [EditSubject]
    @Published private(set) var jobs: [EditJob] = []
    /// What the user has typed, also when it is no value. Kept when another player is chosen.
    @Published private var typed: [Int: [FieldID: String]] = [:]
    @Published private(set) var undoing: Int?
    @Published var selection: Int? {
        didSet { if selection != oldValue { undoing = nil; clearSplit() } }
    }
    @Published var search = ""
    @Published var tab = FieldTab.running
    @Published var visibility = Visibility.all

    init(catalog: FieldCatalog?, subjects: [EditSubject], date: UInt32) {
        self.catalog = catalog
        self.subjects = catalog == nil ? [] : subjects
        self.date = date
        selection = self.subjects.first?.id
    }

    // MARK: The made-up league

    @Published var mockLeague = MockLeague.first
    private var save: StudioReadonlyIdentity {
        StudioReadonlyIdentity(generation: 1, organization_id: 1, team_id: 1, date: date)
    }
    var identity: SaveIdentity { SaveIdentity(save) }
    var league: LeagueReading { mockLeague.reading(save) }

    /// On the 20 to 80 scale: relative to the league, or for a field without one by the formula
    /// that needs none. Nil if the game does not show the field so, or nobody knows how.
    func converted(_ field: EditField, _ values: [FieldID: Int]) -> LeagueReading.Converted? {
        if let relative = league.converted(field.id, in: values, now: identity) { return relative }
        guard case .formula(let formula) = field.conversion, let raw = values[field.id] else { return nil }
        return .shown(formula.shown(raw))
    }

    /// The values as they would be with all that is entered, both sides of an ability included.
    func planned(_ subject: EditSubject) -> [FieldID: Int] {
        var values = subject.values
        for change in changes(subject) { values[change.field] = change.after }
        if subject.id == selection, case .preview(let preview) = splitState {
            for (part, id) in SplitAbility.fields(splitName) { values[id] = Int(preview.after[part]) }
        }
        return values
    }

    func shown(_ field: EditField, _ subject: EditSubject, _ planned: [FieldID: Int]) -> Shown {
        Shown(now: converted(field, subject.values), planned: converted(field, planned),
              isSame: subject.values[field.id] == planned[field.id])
    }

    // MARK: Finding

    var found: [EditSubject] {
        let words = search.split(separator: " ")
        return subjects.filter { subject in
            words.allSatisfy { word in
                [subject.name, subject.club, subject.position, "\(subject.id)"].contains {
                    $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive,
                                                 .widthInsensitive]) != nil
                }
            }
        }
    }

    var selected: EditSubject? { subjects.first { $0.id == selection } }

    /// The next or previous one of the list, from wherever the keyboard is.
    func step(_ by: Int) {
        let list = found
        guard !list.isEmpty else { return }
        guard let now = list.firstIndex(where: { $0.id == selection }) else {
            return selection = list[by > 0 ? 0 : list.count - 1].id
        }
        selection = list[min(max(now + by, 0), list.count - 1)].id
    }

    func chooseFirst() { if let first = found.first { selection = first.id } }

    var shownFields: [EditField] {
        (catalog?.fields ?? []).filter {
            $0.isNamed && FieldTab.of($0.id.group) == tab &&
                (visibility == .all || $0.isHidden == (visibility == .hidden))
        }
    }

    /// What locks most of a group. Said once above it, and in a row only where it differs.
    func commonBlock(_ group: String) -> EditField.Block? {
        let blocks = shownFields.filter { $0.id.group == group }.compactMap(\.block)
        let counts = Dictionary(blocks.map { ($0, 1) }, uniquingKeysWith: +)
        guard let most = counts.values.max(), most > 1 else { return nil }
        return blocks.first { counts[$0] == most }
    }

    func age(_ subject: EditSubject) -> Int {
        Messages.age(born: subject.birthDate, on: date)
    }

    // MARK: Changing

    func text(_ field: FieldID) -> String { selection.flatMap { typed[$0]?[field] } ?? "" }

    func setText(_ text: String, _ field: FieldID) {
        guard let selection, rule(field) != nil else { return }
        typed[selection, default: [:]][field] = text.isEmpty ? nil : text
        if typed[selection]?.isEmpty == true { typed[selection] = nil }
    }

    private func rule(_ id: FieldID) -> EditRule? {
        catalog?.fields.first { $0.id == id }?.rule
    }

    func effect(_ id: FieldID) -> String? { rule(id)?.effect }
    func name(_ id: Int) -> String { subjects.first { $0.id == id }?.name ?? "번호 \(id)" }

    func entry(_ field: FieldID) -> Entry {
        guard let selected else { return .none }
        return entry(field, selected)
    }

    private func entry(_ field: FieldID, _ subject: EditSubject) -> Entry {
        guard let text = typed[subject.id]?[field] else { return .none }
        guard let rule = rule(field), let before = subject.values[field] else {
            return .wrong("편집할 수 없는 항목입니다")
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.utf8.allSatisfy({ (48...57).contains($0) }),
              let after = Int(trimmed), rule.range.contains(after) else {
            return .wrong("\(rule.range.lowerBound)~\(rule.range.upperBound) 정수만 가능")
        }
        return after == before ? .same : .change(FieldChange(field: field, before: before, after: after))
    }

    /// In the order of the catalog.
    func changes(_ subject: EditSubject) -> [FieldChange] {
        (catalog?.fields ?? []).compactMap {
            if case .change(let change) = entry($0.id, subject) { change } else { nil }
        }
    }

    func hasWrong(_ subject: EditSubject) -> Bool {
        typed[subject.id]?.keys.contains {
            if case .wrong = entry($0, subject) { true } else { false }
        } ?? false
    }

    func hasEntries(_ subject: EditSubject) -> Bool { typed[subject.id] != nil }

    var canApply: Bool {
        guard let selected else { return false }
        return !changes(selected).isEmpty && !hasWrong(selected)
    }

    func reset() { if let selection { typed[selection] = nil } }

    /// Into the made-up values, one job for each field as no two depend on each other yet.
    func applyToMock() {
        guard canApply, let selected else { return }
        for change in changes(selected) { apply(.field(change), to: selected.id) }
        typed[selected.id] = nil
        undoing = nil
    }

    /// All of it in one step, with its record, or nothing.
    @discardableResult private func apply(_ content: EditJob.Content, to id: Int) -> Bool {
        guard let place = subjects.firstIndex(where: { $0.id == id }),
              let new = subjects[place].with(content) else { return false }
        subjects[place] = new
        jobs.append(EditJob(id: (jobs.last?.id ?? 0) + 1, subject: id, content: content, date: date))
        return true
    }

    // MARK: Both sides of an ability

    struct SplitEntry: Equatable {
        let part: SplitAbility.Part
        let text: String
    }

    enum SplitState: Equatable {
        case unavailable(String), empty, refused(String)
        case preview(SplitAbility.Preview)
    }

    @Published var splitName = SplitAbility.names[0] { didSet { if splitName != oldValue { clearSplit() } } }
    /// One at a time: the other three follow from it.
    @Published private(set) var splitEntry: SplitEntry?

    func clearSplit() { splitEntry = nil }
    func splitText(_ part: SplitAbility.Part) -> String { splitEntry?.part == part ? splitEntry!.text : "" }

    func setSplit(_ text: String, _ part: SplitAbility.Part) {
        if !text.isEmpty {
            splitEntry = SplitEntry(part: part, text: text)
        } else if splitEntry?.part == part { // a field that is left empty says nothing
            splitEntry = nil
        }
    }

    /// Nil if what was typed is no number. Only digits, and for the ratio one point with no more
    /// decimals than are shown.
    var splitAsked: Double? {
        guard let splitEntry else { return nil }
        let text = splitEntry.text.trimmingCharacters(in: .whitespaces)
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= (splitEntry.part == .ratio ? 2 : 1), text.utf8.count <= 12,
              parts.count < 2 || parts[1].count <= RatioText.most,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        return Double(text)
    }

    /// The four values shown in the preview, into the made-up player as one job.
    func applySplitToMock() {
        guard let selected, let now = selected.splits[splitName], case .preview(let preview) = splitState,
              apply(.split(SplitChange(name: splitName, before: now, after: preview.after)), to: selected.id)
        else { return }
        clearSplit()
        undoing = nil
    }

    var canApplySplit: Bool { if case .preview = splitState { true } else { false } }

    var splitState: SplitState {
        guard let selected else { return .unavailable("선수를 선택하세요") }
        guard let now = selected.splits[splitName] else {
            return .unavailable(selected.position.hasSuffix("투수")
                ? "투수는 좌우 가중치가 달라 계산하지 않습니다" : "이 선수의 좌우 값이 없습니다")
        }
        guard selected.holds(now, splitName) else {
            return .unavailable("표의 값과 좌우 값이 서로 다릅니다")
        }
        guard let splitEntry else { return .empty }
        guard let asked = splitAsked else {
            return .refused(splitEntry.part == .ratio ? "0보다 큰 숫자만 가능 (소수점 \(RatioText.most)자리까지)" : "1~600 정수만 가능")
        }
        do {
            return .preview(try now.changing(splitEntry.part, to: asked))
        } catch {
            return .refused((error as! SplitAbility.Refusal).text)
        }
    }

    // MARK: Undoing

    /// Why the job cannot be undone now.
    func obstacle(_ job: EditJob) -> String? {
        guard !job.isUndone else { return "복구함" }
        guard let subject = subjects.first(where: { $0.id == job.subject }) else {
            return "선수 없음"
        }
        if let later = jobs.last(where: {
            $0.id > job.id && $0.subject == job.subject && !$0.isUndone &&
                !job.fields.isDisjoint(with: $0.fields)
        }) {
            return "\(later.id)번 먼저 복구"
        }
        guard subject.with(job.content, undo: true) != nil else {
            return "그 뒤에 값이 바뀜"
        }
        return nil
    }

    var undoingJob: EditJob? { jobs.first { $0.id == undoing } }

    func previewUndo(_ job: EditJob) {
        guard obstacle(job) == nil else { return }
        selection = job.subject
        undoing = job.id
    }

    func cancelUndo() { undoing = nil }

    /// The recorded values go back as they were, also those that may not be entered.
    func undoInMock() {
        guard let job = undoingJob, obstacle(job) == nil,
              let place = subjects.firstIndex(where: { $0.id == job.subject }),
              let number = jobs.firstIndex(of: job),
              let old = subjects[place].with(job.content, undo: true) else { return }
        subjects[place] = old
        clearSplit() // it was typed for the values that are gone
        jobs[number].isUndone = true
        undoing = nil
    }
}
