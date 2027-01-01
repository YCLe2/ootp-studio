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
               now: CGFloat = 74, new: CGFloat = 76, difference: CGFloat = 62
}

struct FieldTable: View {
    @ObservedObject var model: EditModel
    let subject: EditSubject

    var body: some View {
        let fields = model.shownFields
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("항목").frame(minWidth: Column.name, maxWidth: Column.widestName, alignment: .leading)
                Text("구분").frame(width: Column.kind, alignment: .leading)
                Text("현재 내부값").frame(width: Column.now, alignment: .trailing)
                Text("변경 예정").frame(width: Column.new, alignment: .trailing)
                    .help("변경 예정 내부값. 화면 표시값이나 스카우트 평가가 아닙니다.")
                Text("차이").frame(width: Column.difference, alignment: .trailing)
                Text("입력 범위와 상태").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 16).padding(.vertical, 5)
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
                            SplitSection(model: model, subject: subject)
                        }
                        ForEach(Array(fields.enumerated()), id: \.element.id) { place, field in
                            if place == 0 || fields[place - 1].id.group != field.id.group {
                                GroupHeader(name: field.id.group, block: model.commonBlock(field.id.group))
                            }
                            FieldRow(model: model, field: field, value: subject.values[field.id],
                                     converted: model.converted(field.id, subject),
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
    let converted: LeagueReading.Converted?
    let showsBlock: Bool

    var body: some View {
        let entry = model.entry(field.id)
        HStack(spacing: 8) {
            Text(field.id.name).lineLimit(1).help(field.id.name)
                .foregroundStyle(field.rule == nil ? .secondary : .primary)
                .frame(minWidth: Column.name, maxWidth: Column.widestName, alignment: .leading)
            Text(field.isHidden ? "숨김" : "공개")
                .foregroundStyle(field.isHidden ? AnyShapeStyle(.purple) : AnyShapeStyle(.secondary))
                .frame(width: Column.kind, alignment: .leading)
            Text(value.map { "\($0)" } ?? "–")
                .foregroundStyle(field.rule == nil ? .secondary : .primary)
                .frame(width: Column.now, alignment: .trailing)
            input(entry).frame(width: Column.new, alignment: .trailing)
            Text(difference(entry)).fontWeight(.semibold)
                .frame(width: Column.difference, alignment: .trailing)
            note(entry).font(.callout).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
        }
        .monospacedDigit()
        .padding(.horizontal, 16)
        .frame(height: 26)
        .background(isChanged(entry) ? Color.accentColor.opacity(0.1) : .clear)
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
        } else {
            Image(systemName: "lock").foregroundStyle(.tertiary)
                .help(field.block?.long ?? "")
                .accessibilityLabel("잠김. \(field.block?.long ?? "")")
        }
    }

    @ViewBuilder private func note(_ entry: Entry) -> some View {
        switch converted {
        case .shown(let shown)?:
            Text("환산 \(shown)").help("지어낸 기준 리그로 계산한 값입니다. \(LeagueStrip.meaning)")
        case .missing(let missing)?:
            Text("환산 –").foregroundStyle(.secondary).help(missing.text)
        case nil: status(entry)
        }
    }

    @ViewBuilder private func status(_ entry: Entry) -> some View {
        switch (field.support, entry) {
        case (.blocked(let block), _):
            Text(showsBlock ? block.short : "").foregroundStyle(.secondary).help(block.long)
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

    private func isChanged(_ entry: Entry) -> Bool { if case .change = entry { true } else { false } }
    private func difference(_ entry: Entry) -> String {
        if case .change(let change) = entry { EditText.signed(change.difference) } else { "" }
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
