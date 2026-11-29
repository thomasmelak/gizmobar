import Foundation

/// Puts `gizmo` on the PATH for installs that don't (the DMG, the install
/// script) and repairs a link left pointing at a removed app. Homebrew's own
/// link is left alone. A new link goes into the first of Homebrew's bin
/// folders that exists and is writable (on the PATH of every Homebrew user),
/// else ~/.local/bin.
enum CLILink {
    static func ensure() {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return }
        let fm = FileManager.default
        let target = bundle.appendingPathComponent("Contents/MacOS/gizmo")
        guard fm.isExecutableFile(atPath: target.path) else { return }
        let local = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/gizmo").path
        let candidates = ["/opt/homebrew/bin/gizmo", "/usr/local/bin/gizmo", local]

        // A working gizmo is already there: done. A dangling link (the app
        // moved or was reinstalled elsewhere) is removed and made again.
        var dangling: [String] = []
        for path in candidates {
            let isLink = (try? fm.destinationOfSymbolicLink(atPath: path)) != nil
            if fm.isExecutableFile(atPath: path) {
                if path != local || onPath(local) { return }
            } else if isLink {
                dangling.append(path)
            }
        }
        for path in dangling { try? fm.removeItem(atPath: path) }

        let dirs = ["/opt/homebrew/bin", "/usr/local/bin"].filter { fm.isWritableFile(atPath: $0) }
        let link = dirs.first.map { $0 + "/gizmo" } ?? local
        if link == local, fm.isExecutableFile(atPath: local) { return }
        do {
            try fm.createDirectory(atPath: (link as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: link, withDestinationPath: target.path)
        } catch {
            NSLog("gizmobar: linking gizmo: \(error)")
        }
    }

    /// Whether `path`'s folder is on the PATH this app was started with.
    private static func onPath(_ path: String) -> Bool {
        let dir = (path as NSString).deletingLastPathComponent
        return (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").contains { String($0) == dir }
    }
}
