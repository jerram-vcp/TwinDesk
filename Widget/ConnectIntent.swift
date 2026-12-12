import AppIntents
import Foundation

// Shared by the container and extension so Control Center foregrounds the
// container, which opens only Host's non-sensitive Connect screen.
struct TwinDeskConnectIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect to TwinDesk"
    static let description = IntentDescription("Open the TwinDesk Host Connect screen.")
    static let openAppWhenRun = true
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if TWINDESK_CONTAINER
        TwinDeskLauncher.openHost()
        #endif
        return .result()
    }
}
