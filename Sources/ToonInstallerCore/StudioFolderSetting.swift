#if os(macOS)
import Foundation

/// Where the user keeps their Toon Studio work. The installer stores the
/// choice in the app's own settings; the app reads it at launch.
public enum StudioFolderSetting {
    public static let key = "toon.studioFolder"

    /// The chosen folder, or nil when none was chosen or its disk is not
    /// connected (the app then uses its usual folder).
    public static func folder(in defaults: UserDefaults) -> URL? {
        guard let path = defaults.string(forKey: key), path.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            return isDirectory.boolValue ? url : nil
        }
        return FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) ? url : nil
    }

    public static func save(_ url: URL, in defaults: UserDefaults) {
        defaults.set(url.standardizedFileURL.path, forKey: key)
    }
}
#endif
