import Foundation
import ServiceManagement

/// Starts the bar at login. `SMAppService` is tried first; release builds
/// that aren't notarized get "Operation not permitted" from it, so a user
/// LaunchAgent that runs `open -g` on the app takes over in that case.
enum LoginItem {
    static let label = "io.thomasmelak.gizmobar"

    static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static func update(enabled: Bool, bundle: URL = Bundle.main.bundleURL) {
        guard bundle.pathExtension == "app" else { return }
        let service = SMAppService.mainApp
        guard enabled else {
            if service.status == .enabled { try? service.unregister() }
            removeAgent()
            return
        }
        do {
            try service.register()
            if service.status == .enabled {
                removeAgent()
                return
            }
        } catch {
            NSLog("gizmobar: login item: \(error); using a LaunchAgent")
        }
        writeAgent(bundle: bundle)
    }

    static func agentPlist(bundle: URL) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", "-g", bundle.path],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
        ]
    }

    private static func writeAgent(bundle: URL) {
        let url = agentURL
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: agentPlist(bundle: bundle), format: .xml, options: 0)
            if (try? Data(contentsOf: url)) == data { return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("gizmobar: writing \(url.path): \(error)")
        }
    }

    private static func removeAgent() {
        try? FileManager.default.removeItem(at: agentURL)
    }
}
