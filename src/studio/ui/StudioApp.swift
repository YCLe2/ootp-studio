import SwiftUI

@main
struct StudioApp: App {
    private static let catalogURL = Bundle.main.url(forResource: "fields", withExtension: "csv")
    @StateObject private var model = CompareModel(
        reader: GameReader(ask: studio_client_ask, user: strdup(socketPath)))
    @StateObject private var fields = FieldModel(
        reader: FieldReader(ask: studio_client_ask, fields: studio_client_fields, user: strdup(socketPath)),
        catalog: FieldCatalog(at: catalogURL))
    @StateObject private var editor = MockPlayers.model(catalog: catalogURL)
    @StateObject private var navigation = Navigation()

    var body: some Scene {
        Window("OOTP Studio", id: "main") {
            StudioWindow(model: model, fields: fields, editor: editor, navigation: navigation)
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
