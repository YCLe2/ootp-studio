import SwiftUI

/// Raw values of the managed club's real players, to look at only.
struct FieldScreen: View {
    @ObservedObject var model: FieldModel

    var body: some View {
        VStack(spacing: 0) {
            ReadOnlyBar()
            Divider()
            if model.catalog == nil {
                NoCatalog()
            } else if model.roster == nil {
                NoRoster(link: model.link).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    FieldPlayerList(model: model).frame(width: 230)
                    Divider()
                    if let player = model.query.player {
                        FieldDetail(model: model, player: player)
                    } else {
                        VStack(spacing: 0) {
                            if let notice = model.notice { Note(notice, symbol: "arrow.triangle.2.circlepath").padding(16) }
                            ContentUnavailableView("선수를 선택하세요", systemImage: "person")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
    }
}

/// In another colour and with other words than the made-up players' bar.
struct ReadOnlyBar: View {
    var body: some View {
        HStack(spacing: 10) {
            Text("실제 세이브 · 읽기 전용").font(.callout.bold())
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(.blue.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
            Text("열린 게임의 내부 원값입니다. 여기서 값을 바꿀 수 없습니다.").lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.blue.opacity(0.06))
    }
}

struct FieldPlayerList: View {
    @ObservedObject var model: FieldModel
    @FocusState private var isSearching: Bool

    var body: some View {
        let found = model.found
        VStack(alignment: .leading, spacing: 0) {
            TextField("이름 또는 선수 번호", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .focused($isSearching)
                .onSubmit { model.chooseFirst() }
                .onKeyPress(.downArrow) { model.step(1); return .handled }
                .onKeyPress(.upArrow) { model.step(-1); return .handled }
                .help("⌘F로 검색, ↑↓로 이동, ⏎로 첫 번째 선수 선택")
                .padding(10)
            Divider()
            if found.isEmpty {
                Text(model.search.isEmpty ? "담당 구단에 선수가 없습니다." : "찾는 선수가 담당 구단에 없습니다.")
                    .foregroundStyle(.secondary).padding(12)
                Spacer()
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 0) { ForEach(found) { row($0) } }.padding(.vertical, 4)
                    }
                    .onChange(of: model.query.player?.id) { _, new in
                        if let new { scroll.scrollTo(new) }
                    }
                }
            }
            Divider()
            HStack {
                Text(model.roster?.isTruncated == true ? "일부만 표시 · \(found.count)명" : "담당 구단 \(found.count)명")
                    .monospacedDigit().foregroundStyle(.secondary)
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

    private func row(_ player: Player) -> some View {
        let isSelected = player.id == model.query.player?.id
        return Button { model.choose(player) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(player.name).lineLimit(1)
                Text(player.originalName != player.name && !player.originalName.isEmpty
                    ? player.originalName : "번호 \(String(player.id))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.accentColor.opacity(0.18) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(player.name) · 선수 번호 \(String(player.id))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct FieldDetail: View {
    @ObservedObject var model: FieldModel
    let player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(player.name).font(.title3.bold()).lineLimit(1).help(player.name)
                Text(facts).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
            }
            .padding(.horizontal, 16).padding(.top, 10)
            HStack(spacing: 12) {
                Picker("분류", selection: Binding { model.query.tab } set: { model.setTab($0) }) {
                    ForEach(FieldTab.readable) { Text($0.rawValue).tag($0) }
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
            if let notice = model.notice {
                Note(notice, symbol: "arrow.triangle.2.circlepath").padding(.horizontal, 16).padding(.bottom, 8)
            }
            table.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            limits
        }
    }

    private var facts: String {
        var parts = ["\(Messages.date(player.birthDate))생\(model.age.map { "(\($0)세)" } ?? "")",
                     "번호 \(String(player.id))"]
        if let position = model.values.flatMap({ Messages.position($0.position) }) { parts.insert(position, at: 0) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var table: some View {
        let rows = model.rows
        if let refusal = model.refusal {
            ContentUnavailableView("값을 읽지 못했습니다", systemImage: "exclamationmark.triangle",
                                   description: Text(Messages.fields(refusal)))
        } else if model.values == nil {
            ProgressView("게임의 응답을 기다리고 있습니다").frame(maxHeight: .infinity)
        } else if rows.isEmpty {
            Text("이 조건에 맞는 항목이 없습니다.").foregroundStyle(.secondary).frame(maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                line("항목", "구분", "내부 원값", "환산(참고)", isHidden: false)
                    .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.vertical, 5)
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { place, row in
                            if place == 0 || rows[place - 1].id.group != row.id.group {
                                GroupHeader(name: row.id.group, block: nil)
                            }
                            line(row.id.name, row.field.isHidden ? "숨김" : "공개", "\(row.raw)",
                                 row.shownText, isHidden: row.field.isHidden)
                                .frame(height: 26)
                                .overlay(alignment: .bottom) { Divider().opacity(0.5) }
                                .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .id("\(player.id) \(model.query.tab.rawValue)") // starts at the top again
            }
        }
    }

    private func line(_ name: String, _ kind: String, _ raw: String, _ shown: String,
                      isHidden: Bool) -> some View {
        HStack(spacing: 8) {
            Text(name).frame(minWidth: Column.name, maxWidth: Column.widestName, alignment: .leading)
            Text(kind).foregroundStyle(isHidden ? AnyShapeStyle(.purple) : AnyShapeStyle(.secondary))
                .frame(width: Column.kind, alignment: .leading)
            Text(raw).frame(width: 80, alignment: .trailing)
            Text(shown).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                .help("내부 원값을 20~80 척도로 바꾼 참고값입니다. 타격과 투구 능력치는 기준 리그의 평균을 알아야 바꿀 수 있어 미확인으로 둡니다.")
            Spacer(minLength: 0)
        }
        .lineLimit(1).monospacedDigit()
        .padding(.horizontal, 16)
    }

    private var limits: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !model.calculated.isEmpty {
                Text("\(model.calculated.joined(separator: ", ")) 값은 게임이 다른 능력치로 만드는 계산값이라 원본 능력치와 섞지 않고 뺐습니다.")
            }
            if model.uncertainCount > 0 {
                Text("이 분류의 \(model.uncertainCount)개 항목은 뜻을 확정하지 못해 읽지 않습니다.\(model.leavesOutPotential ? " 잠재 능력치도 여기에 들어갑니다." : "")")
            }
            Text("환산값은 참고용입니다. 기준 리그의 평균이 있어야 하거나 식을 확인하지 못한 항목은 미확인으로 적습니다. 게임 화면은 리그 상대평가, 스카우팅과 척도 설정에 따라 다르게 나올 수 있습니다.")
            Text("게임이 진행 중이면 서로 다른 시점의 값이 섞일 수 있습니다. 날짜 진행이 끝난 뒤 확인하세요.")
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
