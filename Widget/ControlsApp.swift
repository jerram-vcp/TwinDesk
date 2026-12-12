import AppKit
import Foundation

@MainActor
final class TwinDeskLauncher: NSObject, NSApplicationDelegate {
    static let connectURL = URL(string: "twindesk-host://connect")!
    private static var opening = false
    private static var helpShowing = false

    // A matching bundle identifier alone can select an old running build.
    // Require the declared route, then prefer the newest eligible version.
    static func chooseHost(from candidates: [URL]) -> URL? {
        let hosts: [(URL, String)] = candidates.compactMap { url in
            guard let info = Bundle(url: url)?.infoDictionary,
                  info["CFBundleIdentifier"] as? String == "local.twindesk.host",
                  let types = info["CFBundleURLTypes"] as? [[String: Any]],
                  types.contains(where: { item in
                      (item["CFBundleURLSchemes"] as? [String] ?? [])
                          .contains(where: { $0.lowercased() == "twindesk-host" })
                  }),
                  let version = info["CFBundleShortVersionString"] as? String,
                  version.components(separatedBy: ".").count == 3,
                  version.components(separatedBy: ".").allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) })
            else { return nil }
            return (url.standardizedFileURL, version)
        }
        return hosts.sorted { lhs, rhs in
            let order = lhs.1.compare(rhs.1, options: .numeric)
            if order != .orderedSame { return order == .orderedDescending }
            return lhs.0.path < rhs.0.path
        }.first?.0
    }
    private static func installedHost() -> URL? {
        let folders = [Bundle.main.bundleURL.deletingLastPathComponent(),
                       URL(fileURLWithPath: "/Applications", isDirectory: true),
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
        var candidates = folders.flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                          options: .skipsHiddenFiles)) ?? []
        }.filter { $0.pathExtension == "app" && $0.lastPathComponent.hasPrefix("TwinDesk Host") }
        if let registered = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.twindesk.host") {
            candidates.append(registered)
        }
        return chooseHost(from: candidates)
    }
    private static func configuration(for host: URL) -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.allowsRunningApplicationSubstitution = false
        let current = host.resolvingSymlinksInPath().standardizedFileURL
        config.createsNewApplicationInstance = !NSRunningApplication.runningApplications(withBundleIdentifier: "local.twindesk.host")
            .contains(where: { $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == current })
        return config
    }
    private static func launch(_ host: URL) {
        opening = true
        NSWorkspace.shared.open([connectURL], withApplicationAt: host, configuration: configuration(for: host)) { _, error in
            DispatchQueue.main.async {
                opening = false
                if error != nil { showHelp() }
                else { NSApp.terminate(nil) }
            }
        }
    }
    static func openHost() {
        guard !opening else { return }
        guard let host = installedHost() else { showHelp(); return }
        launch(host)
    }
    private static func showHelp() {
        guard !helpShowing else { return }
        helpShowing = true
        defer { helpShowing = false }
        let alert = NSAlert()
        alert.messageText = "TwinDesk Controls"
        alert.informativeText = "Keep this app beside the current TwinDesk Host, or put both in Applications. Open Host once, then add the TwinDesk desktop widget. On macOS 26 or later, you can also add its Control Center control.\n\nConnect opens Host’s Connect screen. It never starts a display or includes a pairing code."
        alert.addButton(withTitle: "Choose TwinDesk Host…")
        alert.addButton(withTitle: "Done")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let picker = NSOpenPanel()
            picker.title = "Choose the Current TwinDesk Host"
            picker.allowedContentTypes = [.applicationBundle]
            picker.canChooseDirectories = false
            picker.allowsMultipleSelection = false
            if picker.runModal() == .OK, let selected = picker.url,
               let host = chooseHost(from: [selected]) {
                launch(host)
                return
            }
        }
        NSApp.terminate(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) { Self.openHost() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.openHost()
        return false
    }
}
@main
struct TwinDeskControlsMain {
    @MainActor
    static func main() {
        if let index = CommandLine.arguments.firstIndex(of: "--self-test") {
            precondition(TwinDeskLauncher.connectURL.absoluteString == "twindesk-host://connect")
            precondition(TwinDeskLauncher.connectURL.query == nil)
            precondition(TwinDeskLauncher.connectURL.user == nil)
            precondition(TwinDeskLauncher.connectURL.password == nil)
            if CommandLine.arguments.count > index + 1 {
                let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1])
                let candidates = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                precondition(TwinDeskLauncher.chooseHost(from: candidates)?.lastPathComponent == "TwinDesk Host 0.10.0.app")
                precondition(TwinDeskLauncher.chooseHost(from: candidates.filter { $0.lastPathComponent.contains("older") }) == nil)
            }
            print("TwinDesk Controls route and newest compatible Host selection passed.")
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = TwinDeskLauncher()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
