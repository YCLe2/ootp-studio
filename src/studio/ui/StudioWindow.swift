import SwiftUI

/// A screen of the app. New ones of the Assistant and the Editor are added here.
enum Screen: String, CaseIterable, Identifiable {
    case comparePlayers, lineup, readFields, editPlayer
    var id: String { rawValue }

    var title: String {
        switch self {
        case .comparePlayers: return "선수 비교"
        case .lineup: return "선발 라인업 (모의)"
        case .readFields: return "선수 내부값 (실제)"
        case .editPlayer: return "선수 편집 (모의)"
        }
    }

    var symbol: String {
        switch self {
        case .comparePlayers: return "person.2"
        case .lineup: return "baseball.diamond.bases"
        case .readFields: return "eye"
        case .editPlayer: return "slider.horizontal.3"
        }
    }
}

/// Which screen is open. An object, as @State needs Xcode's macros to build.
final class Navigation: ObservableObject {
    @Published var screen: Screen? = .comparePlayers
}

struct StudioWindow: View {
    @ObservedObject var model: CompareModel
    @ObservedObject var fields: FieldModel
    @ObservedObject var editor: EditModel
    @ObservedObject var navigation: Navigation

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.screen) {
                Section("Assistant") {
                    link(.comparePlayers)
                    link(.lineup)
                }
                Section("Editor") {
                    link(.readFields)
                    link(.editPlayer)
                }
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
        } detail: {
            VStack(spacing: 0) {
                switch navigation.screen {
                case .lineup: LineupScreen()
                case .editPlayer:
                    // Not the status bar: nothing here belongs to the game it speaks of.
                    EditScreen(model: editor)
                case .readFields: GameScreen(model: fields) { FieldScreen(model: fields) }
                default: GameScreen(model: model) { CompareScreen(model: model) }
                }
            }
            .navigationTitle(navigation.screen?.title ?? "OOTP Studio")
        }
        .frame(minWidth: 960, minHeight: 600)
    }

    private func link(_ screen: Screen) -> some View {
        Label(screen.title, systemImage: screen.symbol).tag(screen)
    }
}

/// A screen that needs the game, which is asked only while it is open.
struct GameScreen<Content: View>: View {
    let model: GameModel
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            StatusBar(model: model)
            Divider()
            content
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}

/// Connection, club and day: the same above every screen.
struct StatusBar: View {
    @ObservedObject var model: GameModel

    var body: some View {
        HStack(spacing: 12) {
            Label(text, systemImage: symbol)
                .foregroundStyle(color)
                .fixedSize()
            if let save = model.save {
                Text(save.teamName.isEmpty ? "팀 번호 \(save.identity.teamID)" : save.teamName)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .help(save.teamName)
                Text(save.leagueName).foregroundStyle(.secondary).lineLimit(1)
                Text(Messages.date(save.identity.date)).monospacedDigit().fixedSize()
            }
            Spacer(minLength: 8)
            if let lastRead = model.lastRead {
                Text("마지막 확인 \(lastRead, format: .dateTime.hour().minute().second())")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Button("새로고침", systemImage: "arrow.clockwise") { model.refresh() }
                .labelStyle(.iconOnly)
                .keyboardShortcut("r")
                .help("게임의 자료를 다시 읽습니다")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var text: String {
        switch model.link {
        case .connecting: return "연결 중"
        case .connected: return "연결됨"
        case .waiting: return "응답 대기 중"
        case .disconnected: return "연결 안 됨"
        case .refused, .unreliable: return "읽을 수 없음"
        }
    }

    private var symbol: String {
        switch model.link {
        case .connected: return "checkmark.circle.fill"
        case .connecting, .waiting: return "clock"
        case .disconnected: return "xmark.circle"
        case .refused, .unreliable: return "exclamationmark.triangle"
        }
    }

    private var color: Color {
        switch model.link {
        case .connected: return .green
        case .refused, .unreliable: return .orange
        default: return .secondary
        }
    }
}
