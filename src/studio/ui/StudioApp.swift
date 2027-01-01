import SwiftUI

@main
struct StudioApp: App {
    @StateObject private var model = CompareModel(
        reader: GameReader(ask: studio_client_ask, user: strdup(socketPath)))
    @StateObject private var editor = MockPlayers.model(
        catalog: Bundle.main.url(forResource: "fields", withExtension: "csv"))
    @StateObject private var navigation = Navigation()

    var body: some Scene {
        Window("OOTP Studio", id: "main") {
            StudioWindow(model: model, editor: editor, navigation: navigation)
                .onAppear { model.start() }
                .onDisappear { model.stop() }
        }
        .defaultSize(width: 1180, height: 780)
        .windowResizability(.contentMinSize)
    }

    /// Where the host in the game listens (listener.h). At most 103 bytes.
    private static var socketPath: String {
        ProcessInfo.processInfo.environment["OOTP_STUDIO_SOCKET"] ??
            NSHomeDirectory() + "/Library/Application Support/OOTP Studio/host.socket"
    }
}
