import AppKit
import SwiftUI
import ToonInstallerCore

/// Install Toon Studio.app. Opens the installer window, or installs from
/// Terminal with:
///   ToonInstaller --silent --app-folder <dir> --work-folder <dir>
///                 [--desktop-shortcut] [--payload <app>]
/// Without --silent, --app-folder only preselects that folder in the window.
@main
enum InstallerCommand {
    static func option(_ name: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static var payload: URL {
        if let path = option("--payload") { return URL(fileURLWithPath: path) }
        return (Bundle.main.resourceURL ?? Bundle.main.bundleURL)
            .appendingPathComponent("Payload/\(AppInstaller.appName)", isDirectory: true)
    }

    /// The installed app's settings. TOON_INSTALLER_SETTINGS keeps test
    /// installs away from the real ones.
    static var settings: UserDefaults {
        let domain = ProcessInfo.processInfo.environment["TOON_INSTALLER_SETTINGS"]
            ?? AppInstaller.bundleIdentifier
        return UserDefaults(suiteName: domain) ?? .standard
    }

    static var desktop: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    }

    @MainActor
    static func main() {
        guard CommandLine.arguments.contains("--silent") else {
            InstallerApp.main()
            return
        }
        guard let appFolder = option("--app-folder"), let workFolder = option("--work-folder") else {
            FileHandle.standardError.write(Data("Pass --app-folder and --work-folder.\n".utf8))
            exit(2)
        }
        let plan = InstallPlan(
            appFolder: URL(fileURLWithPath: appFolder), workFolder: URL(fileURLWithPath: workFolder),
            desktopShortcut: CommandLine.arguments.contains("--desktop-shortcut"))
        do {
            try AppInstaller(payload: payload).install(plan, desktop: desktop, defaults: settings) {
                print("\(Int($0 * 100))% \($1)")
            }
            print("Installed \(plan.appURL.path)")
        } catch {
            FileHandle.standardError.write(Data("ERROR: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}

struct InstallerApp: App {
    @NSApplicationDelegateAdaptor(InstallerDelegate.self) private var delegate
    @StateObject private var model = InstallerModel()

    var body: some Scene {
        Window("Install Toon Studio", id: "installer") {
            InstallerView(model: model)
                .frame(width: 760, height: 500)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

final class InstallerDelegate: NSObject, NSApplicationDelegate {
    /// True while files are being swapped; quitting then is refused.
    @MainActor static var isInstalling = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Self.isInstalling ? .terminateCancel : .terminateNow
    }
}
