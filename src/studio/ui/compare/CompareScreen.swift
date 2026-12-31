import SwiftUI

/// The two places are told apart by letter first and by colour second.
enum Place {
    static let letters = ["A", "B"]
    static let colors: [Color] = [.blue, .orange]
}

struct CompareScreen: View {
    @ObservedObject var model: CompareModel

    var body: some View {
        if model.roster != nil {
            HStack(spacing: 0) {
                PlayerList(model: model).frame(width: 230)
                Divider()
                CompareDetail(model: model)
            }
        } else {
            unavailable.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var unavailable: some View {
        switch model.link {
        case .refused(let code):
            ContentUnavailableView("선수를 표시할 수 없습니다", systemImage: "exclamationmark.triangle",
                                   description: Text(Messages.refusal(code)))
        case .unreliable:
            ContentUnavailableView("선수 명단을 믿을 수 없습니다", systemImage: "exclamationmark.triangle",
                                   description: Text(Messages.unreliable))
        case .disconnected:
            ContentUnavailableView(
                "게임에 연결되지 않았습니다", systemImage: "cable.connector.slash",
                description: Text("Studio 연결부와 함께 실행한 게임에서 구단을 맡은 세이브를 열어 주세요. 연결되면 자동으로 표시합니다."))
        default:
            ProgressView("게임의 응답을 기다리고 있습니다")
        }
    }
}

struct PlayerList: View {
    @ObservedObject var model: CompareModel

    var body: some View {
        let found = model.found
        VStack(alignment: .leading, spacing: 0) {
            TextField("이름 또는 선수 번호", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            Text("\(Place.letters[model.activeSlot]) 자리에 넣을 선수를 고르세요")
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.bottom, 6)
            Divider()
            if found.isEmpty {
                Text(model.search.isEmpty ? "담당 구단에 선수가 없습니다." : "찾는 선수가 담당 구단에 없습니다.")
                    .foregroundStyle(.secondary).padding(12)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { player in
                            PlayerRow(player: player, slot: model.slot(of: player)) {
                                model.choose(player)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            if model.roster?.isTruncated == true {
                Text("선수가 많아 일부만 표시합니다.")
                    .font(.callout).foregroundStyle(.secondary).padding(10)
            }
        }
    }
}

struct PlayerRow: View {
    let player: Player
    let slot: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.name).lineLimit(1)
                    if player.originalName != player.name, !player.originalName.isEmpty {
                        Text(player.originalName).font(.caption)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let slot { PlaceBadge(slot: slot) }
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(slot.map { Place.colors[$0].opacity(0.12) } ?? .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(player.name) · 선수 번호 \(player.id)")
        .accessibilityAddTraits(slot == nil ? [] : .isSelected)
    }
}

struct PlaceBadge: View {
    let slot: Int

    var body: some View {
        Text(Place.letters[slot])
            .font(.caption.bold())
            .foregroundStyle(Place.colors[slot])
            .frame(width: 20, height: 20)
            .background(Place.colors[slot].opacity(0.15), in: Circle())
    }
}

struct CompareDetail: View {
    @ObservedObject var model: CompareModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let notice = model.notice { Note(notice, symbol: "arrow.triangle.2.circlepath") }
                HStack(spacing: 10) {
                    PlayerCard(model: model, slot: 0)
                    Button("자리 바꾸기", systemImage: "arrow.left.arrow.right") { model.swapPlayers() }
                        .labelStyle(.iconOnly).disabled(!model.hasBoth)
                        .help("A와 B를 서로 바꿉니다")
                    PlayerCard(model: model, slot: 1)
                }
                .fixedSize(horizontal: false, vertical: true)
                Conditions(model: model)
                result
                Limits()
            }
            .padding(16)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var result: some View {
        if !model.hasBoth {
            ContentUnavailableView("선수 두 명을 선택하세요", systemImage: "person.2",
                                   description: Text("왼쪽 목록에서 담당 구단의 선수를 고르면 바로 비교합니다."))
        } else if let refusal = model.statsRefusal {
            if case .refused(let code) = refusal {
                Note(Messages.refusal(code), symbol: "exclamationmark.triangle")
            } else {
                Note("성적을 읽는 중에 연결이 끊겼습니다.", symbol: "exclamationmark.triangle")
            }
        } else if let comparison = model.comparison {
            CompareResult(comparison: comparison)
        } else {
            ProgressView("성적을 읽고 있습니다").frame(maxWidth: .infinity).padding(40)
        }
    }
}

struct PlayerCard: View {
    @ObservedObject var model: CompareModel
    let slot: Int

    var body: some View {
        let isActive = model.activeSlot == slot
        HStack(spacing: 10) {
            PlaceBadge(slot: slot)
            if let player = model.query.players[slot] {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top) {
                        Text(player.name).font(.headline).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("빼기", systemImage: "xmark") { model.remove(slot) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .help("\(Place.letters[slot]) 선수를 뺍니다")
                    }
                    HStack {
                        Text("\(Messages.date(player.birthDate))생").font(.callout)
                            .foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Button("교체") { model.activate(slot) }.controlSize(.small)
                            .disabled(isActive).fixedSize()
                            .help("목록에서 고른 선수로 바꿉니다")
                    }
                }
                .help(player.name)
            } else {
                Button("선수 선택") { model.activate(slot) }.buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(isActive ? Place.colors[slot] : .clear, lineWidth: 1.5))
    }
}

/// Season, league, kind and playing time.
struct Conditions: View {
    @ObservedObject var model: CompareModel

    var body: some View {
        let kind = model.kind
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Picker("기록", selection: Binding { kind } set: { model.setKind($0) }) {
                    ForEach(StatKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).fixedSize()
                Picker("시즌", selection: Binding { model.query.seasonsBack } set: { model.setSeasonsBack($0) }) {
                    Text("현재 시즌").tag(UInt32(0))
                    Text("직전 시즌").tag(UInt32(1))
                }
                .fixedSize()
                Picker("리그", selection: Binding { model.query.leagueID } set: { model.setLeague($0) }) {
                    Text(clubLeague).tag(Int32(0))
                    ForEach(otherLeagues) { Text($0.name).tag($0.id) }
                }
                .frame(maxWidth: 260)
            }
            HStack(spacing: 8) {
                Picker("출전량", selection: Binding { model.target(kind) } set: { model.setTarget($0, kind) }) {
                    Text("적은 쪽에 맞춤").tag(Int32(0))
                    ForEach(Playing.presets(kind), id: \.self) { Text(Playing.text($0, kind)).tag($0) }
                    if model.target(kind) != 0, !Playing.presets(kind).contains(model.target(kind)) {
                        Text(Playing.text(model.target(kind), kind)).tag(model.target(kind))
                    }
                }
                .fixedSize()
                TextField("직접 입력", text: $model.targetText, prompt: Text(kind == .batting ? "예: 450" : "예: 33.1"))
                    .textFieldStyle(.roundedBorder).frame(width: 90)
                    .onSubmit(model.applyTargetText)
                Text(kind == .batting ? "타석" : "이닝").foregroundStyle(.secondary)
                Button("적용", action: model.applyTargetText).disabled(model.targetText.isEmpty)
            }
            if model.isTargetWrong {
                Text(kind == .batting
                    ? "1~\(Int(STUDIO_COMPARE_MAX_PA))의 타석 수를 입력하세요."
                    : "0.1~\(Int(STUDIO_COMPARE_MAX_OUTS) / 3)이닝을 입력하세요. 소수점 아래는 아웃 수이므로 0, 1, 2만 쓸 수 있습니다.")
                    .font(.callout).foregroundStyle(.red)
            }
        }
    }

    private var clubLeague: String {
        let name = model.save?.leagueName ?? ""
        return name.isEmpty ? "담당 구단의 리그" : "\(name) (담당 구단)"
    }

    /// Keeps the chosen one while the next answer is on its way.
    private var otherLeagues: [League] {
        guard let comparison = model.comparison else {
            return model.query.leagueID == 0 ? [] : [League(id: model.query.leagueID, name: "선택한 리그")]
        }
        var leagues = comparison.leagues.filter { $0.id != comparison.clubLeagueID }
        if model.query.leagueID != 0, !leagues.contains(where: { $0.id == model.query.leagueID }) {
            leagues.append(League(id: model.query.leagueID, name: comparison.leagueName))
        }
        return leagues
    }
}

struct Note: View {
    let text: String
    let symbol: String
    init(_ text: String, symbol: String) { self.text = text; self.symbol = symbol }

    var body: some View {
        Label(text, systemImage: symbol)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct Limits: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("환산 성적은 실제 성적을 같은 출전량으로 늘리거나 줄인 값이며 예측이 아닙니다. 우위는 이 기록에서 값이 더 나은 쪽이라는 뜻입니다.")
            Text("게임이 진행 중이면 값이 서로 다른 시점의 것일 수 있습니다. 날짜 진행이 끝난 뒤 확인하세요. 구장과 리그 수준은 보정하지 않습니다.")
        }
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
