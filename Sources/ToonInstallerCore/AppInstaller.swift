#if os(macOS)
import Foundation

public struct InstallerError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct InstallPlan: Equatable, Sendable {
    /// Folder that will hold Toon Studio.app.
    public var appFolder: URL
    /// Folder for Projects, Scenes, Assets and Renders.
    public var workFolder: URL
    public var desktopShortcut: Bool

    public init(appFolder: URL, workFolder: URL, desktopShortcut: Bool) {
        self.appFolder = appFolder.standardizedFileURL
        self.workFolder = workFolder.standardizedFileURL
        self.desktopShortcut = desktopShortcut
    }

    public var appURL: URL {
        appFolder.appendingPathComponent(AppInstaller.appName, isDirectory: true)
    }
}

/// Copies Toon Studio.app into place. The old app is moved aside first and
/// put back if anything fails, so a failed install never leaves no app.
public struct AppInstaller: Sendable {
    public static let appName = "Toon Studio.app"
    public static let bundleIdentifier = "com.dylanwells.toonstudio"
    public static let workSubfolders = ["Projects", "Scenes", "Assets", "Renders"]

    public let payload: URL

    public init(payload: URL) { self.payload = payload }

    // MARK: What is there now

    /// Version of a Toon Studio app at `url`; nil when it is not one.
    public static func version(ofAppAt url: URL) -> String? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let info = plist as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleIdentifier else { return nil }
        return info["CFBundleShortVersionString"] as? String ?? "unknown"
    }

    public static func existingApp(home: URL, applications: URL) -> URL? {
        [applications.appendingPathComponent("Toon Studio"), applications,
         home.appendingPathComponent("Applications")]
            .map { $0.appendingPathComponent(appName, isDirectory: true) }
            .first { version(ofAppAt: $0) != nil }
    }

    /// The work folder to suggest: the saved one, else the folder around an
    /// app installed from the older disk image, else ~/Toon Studio.
    public static func suggestedWorkFolder(
        home: URL, existingApp: URL?, defaults: UserDefaults?
    ) -> URL {
        if let defaults, let saved = StudioFolderSetting.folder(in: defaults) { return saved }
        if let folder = existingApp?.deletingLastPathComponent(),
           workSubfolders.contains(where: {
               FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
           }) {
            return folder
        }
        return home.appendingPathComponent("Toon Studio", isDirectory: true)
    }

    public func requiredBytes() -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(
            at: payload, includingPropertiesForKeys: Array(keys)) else { return 0 }
        return files.reduce(into: Int64(0)) { total, item in
            total += Int64((item as? URL).flatMap {
                try? $0.resourceValues(forKeys: keys).totalFileAllocatedSize
            } ?? 0)
        }
    }

    public static func availableBytes(at folder: URL) -> Int64? {
        try? nearestExistingFolder(folder)
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    private static func nearestExistingFolder(_ folder: URL) -> URL {
        var url = folder.standardizedFileURL
        while url.path != "/", !FileManager.default.fileExists(atPath: url.path) {
            url.deleteLastPathComponent()
        }
        return url
    }

    // MARK: Checks

    /// Why this plan cannot be installed, or nil when it can.
    public func problem(with plan: InstallPlan) -> String? {
        guard let version = Self.version(ofAppAt: payload), !version.isEmpty else {
            return "This installer is damaged: the Toon Studio app is missing from it."
        }
        for (folder, use) in [(plan.appFolder, "the app"), (plan.workFolder, "your projects")] {
            if folder.pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) {
                return "Choose a folder that is not inside another app for \(use)."
            }
            let existing = Self.nearestExistingFolder(folder)
            var isDirectory: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: existing.path, isDirectory: &isDirectory)
            guard isDirectory.boolValue else {
                return "\(existing.path) is a file, not a folder. Choose another place for \(use)."
            }
            // /Volumes is not writable, so a disconnected disk ends here too.
            guard FileManager.default.isWritableFile(atPath: existing.path) else {
                return "You do not have permission to write to \(existing.path). Choose another folder for \(use)."
            }
        }
        if FileManager.default.fileExists(atPath: plan.appURL.path),
           Self.version(ofAppAt: plan.appURL) == nil {
            return "\(plan.appURL.path) is something else, so it will not be replaced. Choose another folder."
        }
        if let available = Self.availableBytes(at: plan.appFolder), available < requiredBytes() {
            return "There is not enough free space in \(plan.appFolder.path)."
        }
        return nil
    }

    // MARK: Install

    /// - Parameter defaults: the app's settings, where the work folder is saved.
    public func install(
        _ plan: InstallPlan, desktop: URL, defaults: UserDefaults,
        progress: @Sendable (Double, String) -> Void = { _, _ in }
    ) throws {
        let files = FileManager.default
        progress(0.05, "Checking your Mac")
        if let problem = problem(with: plan) { throw InstallerError(problem) }

        progress(0.15, "Creating folders")
        try files.createDirectory(at: plan.appFolder, withIntermediateDirectories: true)
        for name in Self.workSubfolders {
            try files.createDirectory(
                at: plan.workFolder.appendingPathComponent(name), withIntermediateDirectories: true)
        }

        progress(0.3, "Copying Toon Studio")
        let id = UUID().uuidString
        let staged = plan.appFolder.appendingPathComponent(".Toon Studio-\(id).new")
        let backup = plan.appFolder.appendingPathComponent(".Toon Studio-\(id).old")
        defer { try? files.removeItem(at: staged) }
        try files.copyItem(at: payload, to: staged)

        progress(0.75, "Checking the copy")
        try Self.verifySignature(of: staged)

        progress(0.9, "Putting the app in place")
        let replacing = files.fileExists(atPath: plan.appURL.path)
        if replacing { try files.moveItem(at: plan.appURL, to: backup) }
        do {
            try files.moveItem(at: staged, to: plan.appURL)
        } catch {
            if replacing { try? files.moveItem(at: backup, to: plan.appURL) }
            throw error
        }
        if replacing { try? files.removeItem(at: backup) }

        StudioFolderSetting.save(plan.workFolder, in: defaults)
        if plan.desktopShortcut {
            // The app is installed by now: a shortcut is not worth failing for.
            try? Self.makeShortcut(to: plan.appURL, in: desktop)
        }
        progress(1, "Done")
    }

    private static func verifySignature(of app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--verify", "--deep", app.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw InstallerError("The copied app is damaged, so nothing was changed. Try again.")
        }
    }

    private static func makeShortcut(to app: URL, in desktop: URL) throws {
        let link = desktop.appendingPathComponent("Toon Studio")
        let files = FileManager.default
        // Replace only an earlier shortcut, never a real file or folder.
        if (try? files.destinationOfSymbolicLink(atPath: link.path)) != nil {
            try files.removeItem(at: link)
        }
        try files.createSymbolicLink(at: link, withDestinationURL: app)
    }
}
#endif
