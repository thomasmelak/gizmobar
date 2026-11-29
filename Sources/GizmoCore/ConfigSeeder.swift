import Foundation

/// Copies the example config that ships in Gizmobar.app (config.toml, the
/// bundled plugins such as the USB status pet) into the config dir. Never
/// overwrites a file that is already there.
public enum ConfigSeeder {
    public struct Result: Sendable, Equatable {
        public var copied = 0
        public var kept = 0
    }

    /// `Gizmobar.app/Contents/Resources/examples/gizmobar` for the app whose
    /// `Contents` folder is `contents`.
    public static func bundledExamples(in contents: URL) -> URL {
        contents.appendingPathComponent("Resources/examples/gizmobar", isDirectory: true)
    }

    @discardableResult
    public static func seed(from source: URL, to dest: URL = GizmoPaths.configDir) throws -> Result {
        let fm = FileManager.default
        var result = Result()
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        for rel in try fm.subpathsOfDirectory(atPath: source.path).sorted() {
            let item = source.appendingPathComponent(rel)
            let target = dest.appendingPathComponent(rel)
            var isDir: ObjCBool = false
            _ = fm.fileExists(atPath: item.path, isDirectory: &isDir)
            if isDir.boolValue {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else if fm.fileExists(atPath: target.path) || (try? fm.destinationOfSymbolicLink(atPath: target.path)) != nil {
                result.kept += 1
            } else {
                try fm.copyItem(at: item, to: target)
                result.copied += 1
            }
        }
        return result
    }

    /// First launch: when there is no config.toml yet, set up the default
    /// config so a fresh install starts with the shipped layout and plugins.
    /// Returns nil when a config already exists or nothing is bundled.
    @discardableResult
    public static func seedIfNeeded(from source: URL, configFile: URL = GizmoPaths.configFile) -> Result? {
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: configFile.path) || (try? fm.destinationOfSymbolicLink(atPath: configFile.path)) != nil
        guard !exists, fm.fileExists(atPath: source.path) else { return nil }
        return try? seed(from: source, to: configFile.deletingLastPathComponent())
    }
}
