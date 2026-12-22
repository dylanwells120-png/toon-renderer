import AppKit
import ToonInstallerCore

@MainActor
final class InstallerModel: ObservableObject {
    enum Step: Int, CaseIterable {
        case welcome, location, options, install, done
        var title: String {
            switch self {
            case .welcome: "Welcome"
            case .location: "Location"
            case .options: "Options"
            case .install: "Install"
            case .done: "Finished"
            }
        }
    }

    enum Place: Hashable { case everyone, justMe, custom }

    @Published var step = Step.welcome
    @Published var place: Place { didSet { refresh() } }
    @Published private(set) var customFolder: URL?
    @Published var workFolder: URL { didSet { refresh() } }
    @Published var desktopShortcut = false
    @Published var openWhenDone = true
    @Published private(set) var problem: String?
    @Published private(set) var progress = 0.0
    @Published private(set) var status = ""
    @Published private(set) var failure: String?

    let version: String
    let requiredBytes: Int64
    let previousWorkFolder: URL
    private let installer = AppInstaller(payload: InstallerCommand.payload)
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)

    init() {
        version = AppInstaller.version(ofAppAt: InstallerCommand.payload) ?? "?"
        requiredBytes = installer.requiredBytes()
        let existing = AppInstaller.existingApp(home: home, applications: applications)
        let work = AppInstaller.suggestedWorkFolder(
            home: home, existingApp: existing, defaults: InstallerCommand.settings)
        workFolder = work
        previousWorkFolder = work
        // Start from the installed copy, so updating does not make a second one.
        let start = InstallerCommand.option("--app-folder").map { URL(fileURLWithPath: $0) }
            ?? existing?.deletingLastPathComponent()
        switch start?.path {
        case nil, applications.path: place = .everyone
        case home.appendingPathComponent("Applications").path: place = .justMe
        default:
            place = .custom
            customFolder = start
        }
        refresh()
    }

    var appFolder: URL {
        switch place {
        case .everyone: applications
        case .justMe: home.appendingPathComponent("Applications", isDirectory: true)
        case .custom: customFolder ?? applications
        }
    }

    var plan: InstallPlan {
        InstallPlan(appFolder: appFolder, workFolder: workFolder, desktopShortcut: desktopShortcut)
    }

    var installedVersion: String? { AppInstaller.version(ofAppAt: plan.appURL) }
    var availableBytes: Int64? { AppInstaller.availableBytes(at: appFolder) }

    var workMoved: Bool {
        workFolder.path != previousWorkFolder.path
            && FileManager.default.fileExists(atPath: previousWorkFolder.path)
    }

    private func refresh() { problem = installer.problem(with: plan) }

    func chooseAppFolder() {
        guard let url = chooseFolder("Choose where to put Toon Studio", start: appFolder) else { return }
        customFolder = url
        place = .custom
    }

    func chooseWorkFolder() {
        guard let url = chooseFolder("Choose where your projects are saved", start: workFolder) else { return }
        workFolder = url
    }

    private func chooseFolder(_ message: String, start: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = start
        return panel.runModal() == .OK ? panel.url?.standardizedFileURL : nil
    }

    func next() {
        switch step {
        case .welcome: step = .location
        case .location: step = .options
        case .options: startInstall()
        case .install: break
        case .done: finish()
        }
    }

    func back() {
        failure = nil
        step = step == .install ? .options : Step(rawValue: step.rawValue - 1) ?? .welcome
    }

    private func startInstall() {
        let running = NSRunningApplication
            .runningApplications(withBundleIdentifier: AppInstaller.bundleIdentifier)
        if !running.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Toon Studio is open"
            alert.informativeText = "Save your work and quit Toon Studio, then press Install again."
            alert.runModal()
            return
        }
        failure = nil
        progress = 0
        step = .install
        InstallerDelegate.isInstalling = true
        let plan = plan, installer = installer
        Task {
            do {
                try await Task.detached {
                    try installer.install(
                        plan, desktop: InstallerCommand.desktop, defaults: InstallerCommand.settings
                    ) { value, text in
                        Task { @MainActor in
                            self.progress = max(self.progress, value)
                            self.status = text
                        }
                    }
                }.value
                InstallerDelegate.isInstalling = false
                step = .done
            } catch {
                InstallerDelegate.isInstalling = false
                failure = error.localizedDescription
            }
        }
    }

    private func finish() {
        guard openWhenDone else { NSApp.terminate(nil); return }
        NSWorkspace.shared.openApplication(at: plan.appURL, configuration: .init()) { _, error in
            Task { @MainActor in
                if let error {
                    let alert = NSAlert(error: error)
                    alert.runModal()
                }
                NSApp.terminate(nil)
            }
        }
    }

    func showInFinder() { NSWorkspace.shared.activateFileViewerSelecting([plan.appURL]) }
}
