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

/// One unit that is applied and undone as a whole. Values that only make sense together,
/// such as an ability and its two sides, will be several changes in one job.
struct EditJob: Equatable, Identifiable {
    let id: Int
    let subject: Int
    let changes: [FieldChange]
    let date: UInt32
    var isUndone = false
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
        guard canApply, let selected,
              let place = subjects.firstIndex(where: { $0.id == selected.id }) else { return }
        for change in changes(selected) {
            subjects[place].values[change.field] = change.after
            jobs.append(EditJob(id: (jobs.last?.id ?? 0) + 1, subject: selected.id,
                                changes: [change], date: date))
        }
        typed[selected.id] = nil
        undoing = nil
    }

    // MARK: Previewing both sides of an ability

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

    /// Nothing of this is ever put into the values, also not the made-up ones.
    var splitState: SplitState {
        guard let selected else { return .unavailable("선수를 선택하세요") }
        guard let now = selected.splits[splitName] else {
            return .unavailable(selected.position.hasSuffix("투수")
                ? "투수는 좌우 가중치가 달라 계산하지 않습니다" : "이 선수의 좌우 값이 없습니다")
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
        let fields = Set(job.changes.map(\.field))
        if let later = jobs.last(where: {
            $0.id > job.id && $0.subject == job.subject && !$0.isUndone &&
                !fields.isDisjoint(with: $0.changes.map(\.field))
        }) {
            return "\(later.id)번 먼저 복구"
        }
        guard job.changes.allSatisfy({ subject.values[$0.field] == $0.after }) else {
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
              let number = jobs.firstIndex(of: job) else { return }
        for change in job.changes { subjects[place].values[change.field] = change.before }
        jobs[number].isUndone = true
        undoing = nil
    }
}
