import SwiftUI

/// The editor on made-up players. A list, one dense table and a strip with what changes.
struct EditScreen: View {
    @ObservedObject var model: EditModel

    var body: some View {
        VStack(spacing: 0) {
            MockBar()
            Divider()
            if model.catalog == nil {
                NoCatalog()
            } else {
                HStack(spacing: 0) {
                    SubjectList(model: model).frame(width: 230)
                    Divider()
                    if let subject = model.selected {
                        EditDetail(model: model, subject: subject)
                    } else {
                        ContentUnavailableView("선수를 선택하세요", systemImage: "person")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
    }
}

struct NoCatalog: View {
    var body: some View {
        ContentUnavailableView("필드 목록을 읽을 수 없습니다", systemImage: "exclamationmark.triangle",
                               description: Text("앱에 든 목록이 없거나 이 버전과 맞지 않아 아무 항목도 보여 줄 수 없습니다."))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Above everything on this screen, and never scrolled away.
struct MockBar: View {
    var body: some View {
        HStack(spacing: 10) {
            Text("모의 데이터").font(.callout.bold())
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(.orange.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
            Text("지어낸 선수입니다. 게임과 연결하지 않으며 바꾼 값은 앱을 끄면 사라집니다.")
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("게임에 적용") {}.disabled(true)
                .help("아직 제공하지 않습니다. 안전하게 쓸 방법이 확인되지 않았습니다.")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.orange.opacity(0.08))
    }
}

struct SubjectList: View {
    @ObservedObject var model: EditModel
    @FocusState private var isSearching: Bool

    var body: some View {
        let found = model.found
        VStack(alignment: .leading, spacing: 0) {
            TextField("이름, 구단, 포지션, 번호", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .focused($isSearching)
                .onSubmit { model.chooseFirst() }
                .onKeyPress(.downArrow) { model.step(1); return .handled }
                .onKeyPress(.upArrow) { model.step(-1); return .handled }
                .help("⌘F로 검색, ↑↓로 이동, ⏎로 첫 번째 선수 선택")
                .padding(10)
            Divider()
            if found.isEmpty {
                Text("찾는 선수가 없습니다.").foregroundStyle(.secondary).padding(12)
                Spacer()
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(found) { subject in
                                SubjectRow(subject: subject, age: model.age(subject),
                                           isSelected: subject.id == model.selection,
                                           hasEntries: model.hasEntries(subject)) {
                                    model.selection = subject.id
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onChange(of: model.selection) { _, new in
                        if let new { scroll.scrollTo(new) }
                    }
                }
            }
            Divider()
            HStack {
                Text("모의 선수 \(found.count)명").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("이전 선수", systemImage: "chevron.up") { model.step(-1) }
                    .keyboardShortcut("[").help("이전 선수 (⌘[)")
                Button("다음 선수", systemImage: "chevron.down") { model.step(1) }
                    .keyboardShortcut("]").help("다음 선수 (⌘])")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background {
            Button("선수 검색") { isSearching = true }.keyboardShortcut("f")
                .opacity(0).accessibilityHidden(true)
        }
    }
}

struct SubjectRow: View {
    let subject: EditSubject
    let age: Int
    let isSelected: Bool
    let hasEntries: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(subject.name).lineLimit(1)
                    Text("\(subject.position) · \(age)세 · \(subject.club)").font(.caption)
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if hasEntries {
                    Image(systemName: "pencil").foregroundStyle(.tint)
                        .accessibilityLabel("입력 중인 변경 있음")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.accentColor.opacity(0.18) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(subject.name) · 선수 번호 \(subject.id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct EditDetail: View {
    @ObservedObject var model: EditModel
    let subject: EditSubject

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(subject.name).font(.title3.bold()).lineLimit(1).help(subject.name)
                Text("\(subject.position) · \(subject.club) · \(Messages.date(subject.birthDate))생(\(model.age(subject))세) · \(subject.hands) · 번호 \(String(subject.id))")
                    .foregroundStyle(.secondary).lineLimit(1)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 16).padding(.top, 10)
            HStack(spacing: 12) {
                Picker("분류", selection: $model.tab) {
                    ForEach(FieldTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).fixedSize()
                Spacer(minLength: 0)
                Picker("공개 구분", selection: $model.visibility) {
                    ForEach(EditModel.Visibility.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
            }
            .labelsHidden()
            .padding(.horizontal, 16).padding(.vertical, 8)
            FieldTable(model: model, subject: subject)
            Divider()
            ChangeStrip(model: model, subject: subject).frame(height: 176)
        }
    }
}

/// The widths of the table's columns. The last takes what is left, so that in a wide
/// window the names stay next to their values.
enum Column {
    static let name: CGFloat = 136, widestName: CGFloat = 220, kind: CGFloat = 32,
               now: CGFloat = 66, shown: CGFloat = 32, new: CGFloat = 76, newShown: CGFloat = 54,
               difference: CGFloat = 62, shownDifference: CGFloat = 54
    /// Below this the expected converted value goes under a row that changes.
    static let wide: CGFloat = 700
}

/// A value now and as it would be, converted. It is hidden when the league cannot be used, and
/// the stored value stays.
struct Shown: Equatable {
    var now: LeagueReading.Converted?
    var planned: LeagueReading.Converted?
    /// Nothing is entered that changes the stored value.
    var isSame = true

    static func text(_ value: LeagueReading.Converted?) -> String {
        if case .shown(let shown)? = value { "\(shown)" } else { "–" }
    }

    var difference: String {
        guard !isSame, case .shown(let now)? = now, case .shown(let new)? = planned else { return "" }
        return now == new ? "0" : EditText.signed(new - now)
    }

    /// Of a field that is not converted there is nothing to say.
    var detail: String? {
        guard !isSame, planned != nil else { return nil }
        guard case .shown(let new)? = planned else { return "예상 환산 –" }
        return "예상 환산 \(Self.text(now)) → \(new)\(difference == "0" ? " (그대로)" : " (\(difference))")"
    }

    var help: String {
        if case .missing(let missing)? = now { return missing.text }
        return now == nil ? "20~80 환산이 없거나 확인되지 않은 항목입니다" : LeagueStrip.meaning
    }
}

/// One line of the table, its head included, so that all stand in the same columns.
struct EditLine<Name: View, Input: View, Note: View>: View {
    let isWide: Bool
    let kind: Text
    let now: Text
    let shown: Shown
    let difference: String
    var head = false
    @ViewBuilder let name: Name
    @ViewBuilder let input: Input
    @ViewBuilder let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                name.lineLimit(1).frame(minWidth: Column.name, maxWidth: Column.widestName, alignment: .leading)
                kind.frame(width: Column.kind, alignment: .leading)
                now.frame(width: Column.now, alignment: .trailing)
                Text(head ? "환산" : Shown.text(shown.now)).foregroundStyle(.secondary)
                    .frame(width: Column.shown, alignment: .trailing).help(shown.help)
                    .accessibilityLabel(head ? "환산" : "환산 \(Shown.text(shown.now))")
                input.frame(width: Column.new, alignment: .trailing)
                if isWide {
                    Text(head ? "예상 환산" : shown.isSame || shown.planned == nil ? "" : Shown.text(shown.planned))
                        .frame(width: Column.newShown, alignment: .trailing).help(shown.help)
                }
                Text(difference).fontWeight(.semibold).minimumScaleFactor(0.7)
                    .frame(width: isWide ? Column.difference : 46, alignment: .trailing)
                if isWide {
                    Text(head ? "환산 차이" : shown.difference).fontWeight(.semibold)
                        .frame(width: Column.shownDifference, alignment: .trailing)
                }
                note.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
            }
            .lineLimit(1)
            .frame(height: head ? nil : 26)
            if !isWide, !head, let detail = shown.detail {
                Text(detail).font(.caption).foregroundStyle(.tint).padding(.bottom, 4)
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 16)
    }
}

struct FieldTable: View {
    @ObservedObject var model: EditModel
    let subject: EditSubject

    var body: some View { GeometryReader { table(isWide: $0.size.width >= Column.wide) } }

    private func table(isWide: Bool) -> some View {
        let fields = model.shownFields
        let planned = model.planned(subject)
        return VStack(spacing: 0) {
            EditLine(isWide: isWide, kind: Text("구분"), now: Text("내부값"), shown: Shown(),
                     difference: isWide ? "내부 차이" : "차이", head: true) {
                Text("항목")
            } input: {
                Text("변경 예정").help("변경 예정 내부값. 화면 표시값이나 스카우트 평가가 아닙니다.")
            } note: {
                Text("입력")
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.vertical, 5)
            Divider()
            if fields.isEmpty {
                Text("이 조건에 맞는 항목이 없습니다.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    // Not lazy, so that the tab key reaches the fields out of sight.
                    VStack(spacing: 0) {
                        if fields.contains(where: { LeagueScale.ability(of: $0.id) != nil }) {
                            LeagueStrip(model: model)
                            Divider()
                        }
                        if model.tab == .batting, model.visibility != .hidden {
                            SplitSection(model: model, subject: subject, planned: planned, isWide: isWide)
                        }
                        ForEach(Array(fields.enumerated()), id: \.element.id) { place, field in
                            if place == 0 || fields[place - 1].id.group != field.id.group {
                                GroupHeader(name: field.id.group, block: model.commonBlock(field.id.group))
                            }
                            FieldRow(model: model, field: field, value: subject.values[field.id],
                                     shown: model.shown(field, subject, planned),
                                     planned: planned[field.id], isWide: isWide,
                                     showsBlock: field.block != model.commonBlock(field.id.group))
                        }
                    }
                    .padding(.bottom, 8)
                }
                .id("\(subject.id) \(model.tab.rawValue)") // starts at the top again
            }
        }
    }
}

struct GroupHeader: View {
    let name: String
    let block: EditField.Block?

    var body: some View {
        HStack(spacing: 10) {
            Text(name).font(.callout.bold())
            if let block {
                Label("잠긴 항목: \(block.long)", systemImage: "lock").font(.caption)
                    .foregroundStyle(.secondary).lineLimit(1).help(block.long)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 3)
    }
}

struct FieldRow: View {
    @ObservedObject var model: EditModel
    let field: EditField
    let value: Int?
    let shown: Shown
    let planned: Int?
    let isWide: Bool
    let showsBlock: Bool

    var body: some View {
        let entry = model.entry(field.id)
        EditLine(isWide: isWide,
                 kind: Text(field.isHidden ? "숨김" : "공개")
                     .foregroundStyle(field.isHidden ? AnyShapeStyle(.purple) : AnyShapeStyle(.secondary)),
                 now: Text(value.map { "\($0)" } ?? "–")
                     .foregroundStyle(field.rule == nil ? .secondary : .primary),
                 shown: shown, difference: difference) {
            Text(field.id.name).help(field.id.name)
                .foregroundStyle(field.rule == nil ? .secondary : .primary)
        } input: {
            input(entry)
        } note: {
            note(entry)
        }
        .background(shown.isSame ? .clear : Color.accentColor.opacity(0.1))
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func input(_ entry: Entry) -> some View {
        if field.rule != nil {
            TextField(field.id.name, text: Binding { model.text(field.id) } set: { model.setText($0, field.id) },
                      prompt: Text(value.map { "\($0)" } ?? ""))
                .labelsHidden()
                .textFieldStyle(.roundedBorder).controlSize(.small)
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
                .accessibilityLabel("\(field.id.name) 변경 예정 내부값")
        } else if let planned, !shown.isSame { // from both sides of an ability
            Text("\(planned)").foregroundStyle(.tint).padding(.trailing, 7)
                .help("위의 좌우 능력치에 입력한 값으로 계산했습니다")
        } else {
            Image(systemName: "lock").foregroundStyle(.tertiary)
                .help(field.block?.long ?? "")
                .accessibilityLabel("잠김. \(field.block?.long ?? "")")
        }
    }

    @ViewBuilder private func note(_ entry: Entry) -> some View {
        switch (field.support, entry) {
        case (.blocked(let block), _):
            Text(showsBlock ? block.short : "잠김").foregroundStyle(.secondary).help(block.long)
        case (.editable, .wrong(let reason)):
            Label(reason, systemImage: "exclamationmark.circle").foregroundStyle(.red).help(reason)
        case (.editable, .same):
            Text("현재 값과 같습니다").foregroundStyle(.secondary)
        case (.editable(let rule), _):
            let range = "\(rule.range.lowerBound)~\(rule.range.upperBound)"
            if let value, !rule.range.contains(value) {
                Text("\(range) · 현재 범위 밖").foregroundStyle(.orange)
                    .help("지금 값은 그대로 둘 수 있고, 바꾼 뒤에도 복구하면 원래 값으로 돌아옵니다.")
            } else {
                Text(range).foregroundStyle(.secondary)
            }
        }
    }

    private var difference: String {
        guard !shown.isSame, let value, let planned else { return "" }
        return EditText.signed(planned - value)
    }
}

enum EditText {
    static func signed(_ value: Int) -> String { value < 0 ? "−\(-value)" : "+\(value)" }

    static func line(_ change: FieldChange, undo: Bool = false) -> String {
        let (from, to) = undo ? (change.after, change.before) : (change.before, change.after)
        return "\(change.field.name) \(from) → \(to) (\(signed(to - from)))"
    }

    /// The name alone, and then each of the four values, also those that stay.
    static func lines(_ job: EditJob, undo: Bool = false) -> [String] {
        switch job.content {
        case .field(let change): return [line(change, undo: undo)]
        case .split(let change):
            let (from, to) = undo ? (change.after, change.before) : (change.before, change.after)
            let count = RatioText.decimals([from.ratio, to.ratio])
            return ["\(change.name) 좌우 한 묶음"] + SplitAbility.Part.allCases.map { part in
                let text = { (ability: SplitAbility) in
                    part == .ratio ? RatioText.text(ability.ratio, decimals: count) : "\(Int(ability[part]))"
                }
                return from[part] == to[part] ? "\(part.rawValue) \(text(from)) 유지"
                    : "\(part.rawValue) \(text(from)) → \(text(to))"
            }
        }
    }
}

/// What will change on the left, what was changed on the right.
struct ChangeStrip: View {
    @ObservedObject var model: EditModel
    let subject: EditSubject

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if let job = model.undoingJob { UndoPreview(model: model, job: job) } else { pending }
            }
            .frame(width: 262).frame(maxHeight: .infinity, alignment: .topLeading)
            Divider()
            History(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var pending: some View {
        let changes = model.changes(subject)
        return VStack(alignment: .leading, spacing: 6) {
            Text("변경 예정").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if changes.isEmpty {
                        Text(model.hasWrong(subject) ? "잘못된 입력을 고치세요." : "변경 예정 칸에 새 내부값을 입력하세요.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(changes) { change in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(EditText.line(change)).monospacedDigit()
                            if let effect = model.effect(change.field) {
                                Text(effect).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("초기화") { model.reset() }.disabled(!model.hasEntries(subject))
                    .keyboardShortcut(.delete).help("이 선수에게 입력한 값을 모두 지웁니다 (⌘⌫)")
                Button("모의 적용") { model.applyToMock() }.disabled(!model.canApply)
                    .keyboardShortcut(.return).help("지어낸 선수의 값만 바꿉니다 (⌘⏎)")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

struct UndoPreview: View {
    @ObservedObject var model: EditModel
    let job: EditJob

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("복구 미리보기 · \(job.id)번").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView {
                let lines = EditText.lines(job, undo: true)
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(lines, id: \.self) {
                        Text($0).font(lines.count > 1 && $0 != lines[0] ? .caption : .body).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("기록한 원래 값으로 되돌립니다. 다른 항목은 바꾸지 않습니다.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("취소") { model.cancelUndo() }.keyboardShortcut(.cancelAction)
                Button("모의 복구") { model.undoInMock() }.keyboardShortcut(.return)
                    .help("지어낸 선수의 값만 되돌립니다 (⌘⏎)")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

struct History: View {
    @ObservedObject var model: EditModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("변경 내역 (모의)").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 12)
            if model.jobs.isEmpty {
                Text("아직 없습니다.").foregroundStyle(.secondary).padding(.horizontal, 12)
            } else {
                ScrollView {
                    VStack(spacing: 0) { // newest first
                        ForEach(model.jobs.reversed()) { row($0) }
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func row(_ job: EditJob) -> some View {
        let obstacle = model.obstacle(job)
        return HStack(spacing: 8) {
            Text("\(job.id)").foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                let lines = EditText.lines(job)
                Text(lines[0]).lineLimit(1)
                if lines.count > 1 {
                    Text(lines.dropFirst().joined(separator: " · ")).font(.caption).lineLimit(3)
                        .help(lines.dropFirst().joined(separator: "\n"))
                }
                Text(model.name(job.subject)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .foregroundStyle(job.isUndone ? .secondary : .primary)
            Spacer(minLength: 4)
            // In the place of the button, so that it is clear why there is none.
            if let obstacle {
                Text(obstacle).font(.caption).foregroundStyle(.secondary).fixedSize()
            } else {
                Button("복구…") { model.previewUndo(job) }.controlSize(.small)
                    .disabled(model.undoing == job.id).fixedSize()
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 12).padding(.vertical, 3)
        .background(model.undoing == job.id ? Color.accentColor.opacity(0.1) : .clear)
    }
}
