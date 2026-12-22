import XCTest
@testable import ToonInstallerCore

final class AppInstallerTests: XCTestCase {
    private var root: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private let files = FileManager.default

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent("ToonInstaller-\(UUID().uuidString)")
            .standardizedFileURL
        try files.createDirectory(at: root.appendingPathComponent("Desktop"), withIntermediateDirectories: true)
        suite = "toon-installer-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try files.removeItem(at: root)
    }

    private func makeApp(
        at url: URL, version: String, id: String = AppInstaller.bundleIdentifier, sign: Bool = true
    ) throws {
        let binary = url.appendingPathComponent("Contents/MacOS/ToonRenderer")
        try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version,
                    "CFBundleExecutable": "ToonRenderer", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        guard sign else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", url.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func installer(version: String = "2.0", sign: Bool = true) throws -> AppInstaller {
        let payload = root.appendingPathComponent("Payload/Toon Studio.app")
        try makeApp(at: payload, version: version, sign: sign)
        return AppInstaller(payload: payload)
    }

    private func plan(_ app: String = "My Apps", shortcut: Bool = false) -> InstallPlan {
        InstallPlan(appFolder: root.appendingPathComponent(app),
                    workFolder: root.appendingPathComponent("Films/Toons"), desktopShortcut: shortcut)
    }

    private func install(_ installer: AppInstaller, _ plan: InstallPlan) throws {
        try installer.install(plan, desktop: root.appendingPathComponent("Desktop"), defaults: defaults)
    }

    func testInstallsIntoChosenFolders() throws {
        let plan = plan(shortcut: true)
        try install(installer(), plan)
        XCTAssertEqual(AppInstaller.version(ofAppAt: plan.appURL), "2.0")
        for name in AppInstaller.workSubfolders {
            XCTAssertTrue(files.fileExists(atPath: plan.workFolder.appendingPathComponent(name).path))
        }
        XCTAssertEqual(StudioFolderSetting.folder(in: defaults)?.path, plan.workFolder.path)
        XCTAssertEqual(try files.destinationOfSymbolicLink(
            atPath: root.appendingPathComponent("Desktop/Toon Studio").path), plan.appURL.path)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: plan.appFolder.path), ["Toon Studio.app"])
    }

    func testReplacesOlderAppAndKeepsWork() throws {
        let plan = plan()
        try makeApp(at: plan.appURL, version: "1.0")
        let film = plan.workFolder.appendingPathComponent("Projects/film.toonproj")
        try files.createDirectory(at: film.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("film".utf8).write(to: film)
        try install(installer(), plan)
        XCTAssertEqual(AppInstaller.version(ofAppAt: plan.appURL), "2.0")
        XCTAssertEqual(try String(contentsOf: film, encoding: .utf8), "film")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: plan.appFolder.path), ["Toon Studio.app"])
    }

    func testNeverReplacesSomethingElse() throws {
        let plan = plan()
        try makeApp(at: plan.appURL, version: "1.0", id: "com.example.other")
        XCTAssertThrowsError(try install(installer(), plan))
        XCTAssertTrue(files.fileExists(atPath: plan.appURL.appendingPathComponent("Contents/Info.plist").path))
    }

    func testDamagedCopyLeavesTheOldApp() throws {
        let plan = plan()
        try makeApp(at: plan.appURL, version: "1.0")
        let installer = try installer()
        try Data("changed".utf8).write(to: installer.payload.appendingPathComponent("Contents/extra"))
        XCTAssertThrowsError(try install(installer, plan))
        XCTAssertEqual(AppInstaller.version(ofAppAt: plan.appURL), "1.0")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: plan.appFolder.path), ["Toon Studio.app"])
    }

    func testRejectsFoldersThatCannotBeUsed() throws {
        let installer = try installer()
        XCTAssertNil(installer.problem(with: plan()))
        XCTAssertNotNil(installer.problem(with: InstallPlan(
            appFolder: URL(fileURLWithPath: "/System"), workFolder: root, desktopShortcut: false)))
        XCTAssertNotNil(installer.problem(with: InstallPlan(
            appFolder: root, workFolder: URL(fileURLWithPath: "/Volumes/Not Connected/Toons"),
            desktopShortcut: false)))
        XCTAssertNotNil(installer.problem(with: plan("Other.app/Contents")))
    }

    func testShortcutNeverReplacesARealFolder() throws {
        let folder = root.appendingPathComponent("Desktop/Toon Studio")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try install(installer(), plan(shortcut: true))
        XCTAssertNil(try? files.destinationOfSymbolicLink(atPath: folder.path))
        XCTAssertTrue(files.fileExists(atPath: folder.path))
    }

    func testSuggestsTheFolderAlreadyInUse() throws {
        let app = root.appendingPathComponent("Applications/Toon Studio/Toon Studio.app")
        try makeApp(at: app, version: "1.0")
        XCTAssertEqual(AppInstaller.existingApp(
            home: root.appendingPathComponent("Home"),
            applications: root.appendingPathComponent("Applications"))?.path, app.path)
        XCTAssertEqual(AppInstaller.suggestedWorkFolder(
            home: root, existingApp: app, defaults: defaults).lastPathComponent, "Toon Studio")
        try files.createDirectory(
            at: app.deletingLastPathComponent().appendingPathComponent("Scenes"), withIntermediateDirectories: true)
        XCTAssertEqual(AppInstaller.suggestedWorkFolder(
            home: root, existingApp: app, defaults: defaults).path, app.deletingLastPathComponent().path)
        StudioFolderSetting.save(root, in: defaults)
        XCTAssertEqual(AppInstaller.suggestedWorkFolder(
            home: root, existingApp: app, defaults: defaults).path, root.path)
    }

    func testMissingDiskFallsBackToTheUsualFolder() {
        StudioFolderSetting.save(URL(fileURLWithPath: "/Volumes/Not Connected/Toons"), in: defaults)
        XCTAssertNil(StudioFolderSetting.folder(in: defaults))
    }
}
