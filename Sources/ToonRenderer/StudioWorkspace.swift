import AppKit
import Foundation
import ToonInstallerCore

/// One organized folder for saved work.
///
/// The projects folder chosen in the installer comes first. Otherwise, when
/// the app runs from the studio folder that the DMG installs
/// (`Toon Studio/Toon Studio.app` with `Projects/`, `Scenes/`, `Assets/`,
/// `Renders/` or `Read Me.txt` beside it), that folder is the workspace.
/// Otherwise the app uses `~/Toon Studio`. The `TOON_STUDIO_FOLDER`
/// environment variable overrides all of these for testing.
enum StudioWorkspace {
    static let folderName = "Toon Studio"
    static let projectsFolder = "Projects"
    static let scenesFolder = "Scenes"
    static let assetsFolder = "Assets"
    static let rendersFolder = "Renders"

    static var rootURL: URL {
        if let override = ProcessInfo.processInfo.environment["TOON_STUDIO_FOLDER"],
           !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
        }
        // The folder chosen in the installer.
        if let chosen = StudioFolderSetting.folder(in: .standard) { return chosen }
        let fileManager = FileManager.default
        let appFolder = Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL
        // Skip a mounted disk image (read-only) and the debug build folder.
        let markers = [projectsFolder, scenesFolder, assetsFolder, rendersFolder, "Read Me.txt"]
        if !appFolder.path.hasPrefix("/Volumes/"),
           markers.contains(where: {
               fileManager.fileExists(atPath: appFolder.appendingPathComponent($0).path)
           }) {
            return appFolder
        }
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static var projectsURL: URL { subfolder(projectsFolder) }
    static var scenesURL: URL { subfolder(scenesFolder) }
    static var assetsURL: URL { subfolder(assetsFolder) }
    static var rendersURL: URL { subfolder(rendersFolder) }

    private static func subfolder(_ name: String) -> URL {
        rootURL.appendingPathComponent(name, isDirectory: true)
    }

    /// Creates the workspace folder and its standard subfolders if needed.
    static func ensureFolders() {
        let fileManager = FileManager.default
        for url in [rootURL, projectsURL, scenesURL, assetsURL, rendersURL] {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let readme = rootURL.appendingPathComponent("Read Me.txt")
        if !fileManager.fileExists(atPath: readme.path) {
            let text = """
            Toon Studio folder

              Projects/   saved episode projects (.toonproj)
              Scenes/     saved 2D animations (.toon2d) and 3D scenes (.toonscene)
              Assets/     imported images, clips, audio and models
              Renders/    rendered PNG frames, movies and exports

            Save, Open, Import and Export dialogs start in these folders.
            Use File > Reveal Studio Folder to open this folder in Finder.
            """
            try? text.write(to: readme, atomically: true, encoding: .utf8)
        }
    }

    /// Points a save/open panel at a workspace folder.
    static func prepare(_ panel: NSSavePanel, folder: URL) {
        ensureFolders()
        panel.canCreateDirectories = true
        panel.directoryURL = folder
    }

    /// Copies an imported file into Assets (unless it already lives there)
    /// and returns the path to use. Falls back to the original file on error.
    static func importAsset(_ url: URL) -> URL {
        ensureFolders()
        let fileManager = FileManager.default
        let source = url.standardizedFileURL
        let assets = assetsURL.standardizedFileURL
        if source.path.hasPrefix(assets.path + "/") { return source }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return source }

        var destination = assets.appendingPathComponent(source.lastPathComponent)
        if fileManager.fileExists(atPath: destination.path) {
            if fileManager.contentsEqual(atPath: source.path, andPath: destination.path) {
                return destination
            }
            let base = source.deletingPathExtension().lastPathComponent
            let ext = source.pathExtension
            var index = 2
            repeat {
                let name = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
                destination = assets.appendingPathComponent(name)
                index += 1
            } while fileManager.fileExists(atPath: destination.path)
        }
        do {
            try fileManager.copyItem(at: source, to: destination)
            return destination
        } catch {
            return source
        }
    }

}
