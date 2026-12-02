import Foundation
import XCTest
@testable import DecanterCore

/// These tests never start Wine; they use temporary folders only.
final class BottleStoreTests: XCTestCase {
    var root: URL!
    var store: BottleStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DecanterTests-\(UUID().uuidString)")
        store = BottleStore(dataRoot: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testCreateWritesSettingsFile() throws {
        let b = try store.create(name: "Games", windowsVersion: .windows81)
        XCTAssertEqual(b.url.deletingLastPathComponent().path, store.bottlesFolder.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.settingsFile.path))
        let loaded = try store.load(at: b.url)
        XCTAssertEqual(loaded.settings.name, "Games")
        XCTAssertEqual(loaded.settings.windowsVersion, .windows81)
        XCTAssertEqual(loaded.id, b.id)
        XCTAssertEqual(store.list().map(\.name), ["Games"])
    }

    func testNamesMustBeUniqueAndNonEmpty() throws {
        _ = try store.create(name: "Office", windowsVersion: .windows10)
        XCTAssertThrowsError(try store.create(name: "  office ", windowsVersion: .windows10)) {
            XCTAssertEqual($0 as? BottleError, .nameTaken("office"))
        }
        XCTAssertThrowsError(try store.create(name: "   ", windowsVersion: .windows10)) {
            XCTAssertEqual($0 as? BottleError, .emptyName)
        }
    }

    func testRenameMovesFolder() throws {
        let b = try store.create(name: "Old", windowsVersion: .windows10)
        try "x".write(to: b.url.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
        let r = try store.rename(b, to: "New Name")
        XCTAssertEqual(r.name, "New Name")
        XCTAssertEqual(r.url.lastPathComponent, "New Name")
        XCTAssertFalse(FileManager.default.fileExists(atPath: b.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: r.url.appendingPathComponent("marker.txt").path))
        XCTAssertEqual(r.id, b.id)
    }

    func testRenameCaseOnly() throws {
        let b = try store.create(name: "tools", windowsVersion: .windows10)
        let r = try store.rename(b, to: "Tools")
        XCTAssertEqual(r.url.lastPathComponent, "Tools")
        XCTAssertEqual(store.list().count, 1)
    }

    func testDuplicateCopiesFilesAndLinks() throws {
        let b = try store.create(name: "Base", windowsVersion: .windows7)
        let dos = b.url.appendingPathComponent("dosdevices")
        try FileManager.default.createDirectory(at: b.driveC, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dos, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dos.appendingPathComponent("c:").path, withDestinationPath: "../drive_c")
        let copy = try store.duplicate(b)
        XCTAssertEqual(copy.name, "Base Copy")
        XCTAssertNotEqual(copy.id, b.id)
        XCTAssertEqual(copy.settings.windowsVersion, .windows7)
        let link = try FileManager.default.destinationOfSymbolicLink(
            atPath: copy.url.appendingPathComponent("dosdevices/c:").path)
        XCTAssertEqual(link, "../drive_c")
        XCTAssertEqual(store.suggestedCopyName(for: "Base"), "Base Copy 2")
    }

    func testDelete() throws {
        let b = try store.create(name: "Temp", windowsVersion: .windows10)
        try store.delete(b)
        XCTAssertTrue(store.list().isEmpty)
    }

    func testFolderNameIsSafe() {
        XCTAssertEqual(BottleStore.folderName(for: "a/b:c"), "a-b-c")
        XCTAssertEqual(BottleStore.folderName(for: "..hidden"), "hidden")
        XCTAssertEqual(BottleStore.folderName(for: "   "), "Bottle")
    }

    func testSettingsDecodeLeniently() throws {
        let json = #"{"name":"Hand made","windowsVersion":"win7"}"#
        let s = try JSONDecoder.decanter.decode(BottleSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.name, "Hand made")
        XCTAssertEqual(s.windowsVersion, .windows7)
        XCTAssertFalse(s.retinaMode)
        XCTAssertTrue(s.needsRegistryUpdate)
    }
}

final class EnvironmentTests: XCTestCase {
    let runtime = WineRuntime(root: URL(fileURLWithPath: "/opt/wine"), source: .environment)

    func testBottleEnvironment() {
        var s = BottleSettings(name: "E")
        s.esync = true
        s.msync = false
        s.dllOverrides = [DLLOverride(dll: "d3d9", mode: .nativeThenBuiltin), DLLOverride(dll: "dxgi", mode: .disabled)]
        s.environment = [EnvironmentEntry(key: "MY_VAR", value: "1"), EnvironmentEntry(key: "bad key", value: "x")]
        let env = WineEnvironment.forBottle(
            prefix: URL(fileURLWithPath: "/tmp/b"), settings: s, runtime: runtime,
            inherited: ["PATH": "/usr/bin", "WINEPREFIX": "/elsewhere", "WINEMSYNC": "1"])
        XCTAssertEqual(env["WINEPREFIX"], "/tmp/b")
        XCTAssertEqual(env["WINESERVER"], "/opt/wine/bin/wineserver")
        XCTAssertEqual(env["WINEESYNC"], "1")
        XCTAssertNil(env["WINEMSYNC"])
        XCTAssertEqual(env["WINEDLLOVERRIDES"], "winemenubuilder.exe=;d3d9=n,b;dxgi=")
        XCTAssertEqual(env["MY_VAR"], "1")
        XCTAssertNil(env["bad key"])
        XCTAssertEqual(env["WINEDEBUG"], "-all")
        XCTAssertEqual(env["PATH"], "/usr/bin")
        XCTAssertNil(env["MTL_HUD_ENABLED"])
    }

    func testFPSCounterTurnsOnMetalsOverlayUnlessThePersonSaysOtherwise() {
        var s = BottleSettings(name: "F")
        s.showFPS = true
        let prefix = URL(fileURLWithPath: "/tmp/b")
        var env = WineEnvironment.forBottle(prefix: prefix, settings: s, runtime: runtime, inherited: [:])
        XCTAssertEqual(env["MTL_HUD_ENABLED"], "1")
        // The person's own variable still wins.
        s.environment = [EnvironmentEntry(key: "MTL_HUD_ENABLED", value: "0")]
        env = WineEnvironment.forBottle(prefix: prefix, settings: s, runtime: runtime, inherited: [:])
        XCTAssertEqual(env["MTL_HUD_ENABLED"], "0")
    }

    func testWindowsPaths() throws {
        XCTAssertEqual(WinePath.windowsPath(forUnix: "/Users/me/setup.msi"), #"Z:\Users\me\setup.msi"#)
        let prefix = FileManager.default.temporaryDirectory.appendingPathComponent("wp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let dir = prefix.appendingPathComponent("drive_c/Program Files/App")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: dir.appendingPathComponent("App.exe").path, contents: Data())
        let url = WinePath.unixURL(forWindows: #"C:\program files\app\APP.EXE"#, prefix: prefix)
        // Windows paths ignore case; the file must be found whatever the spelling.
        XCTAssertEqual(url?.lastPathComponent.lowercased(), "app.exe")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url?.path ?? "/nonexistent"))
        XCTAssertNil(WinePath.unixURL(forWindows: "not a path", prefix: prefix))
    }

    func testArgumentsSplitting() {
        XCTAssertEqual(WineController.splitWindowsArguments(#"-a "two words" -b"#), ["-a", "two words", "-b"])
        XCTAssertEqual(WineController.splitWindowsArguments(""), [])
    }

    func testLaunchArguments() {
        let c = WineController(runtime: runtime)
        XCTAssertEqual(c.launchArguments(for: URL(fileURLWithPath: "/x/setup.msi")), ["msiexec", "/i", #"Z:\x\setup.msi"#])
        XCTAssertEqual(c.launchArguments(for: URL(fileURLWithPath: "/x/app.exe")), ["/x/app.exe"])
        XCTAssertEqual(c.launchArguments(for: URL(fileURLWithPath: "/x/a.lnk")), ["start", "/wait", "/unix", "/x/a.lnk"])
    }

    func testTasklistParsing() {
        let csv = "\"services.exe\",\"52\",\"Console\",\"1\",\"0 K\"\r\n\"game.exe\",\"300\",\"Console\",\"1\",\"0 K\"\r\n"
        let list = WindowsProcess.parseTasklistCSV(csv)
        XCTAssertEqual(list.map(\.pid), [52, 300])
        XCTAssertTrue(list[0].isSystem)
        XCTAssertFalse(list[1].isSystem)
    }
}

final class RuntimeLocatorTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rt-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func makeRuntime(_ url: URL) throws {
        let bin = url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["wine", "wineserver"] {
            let f = bin.appendingPathComponent(name)
            FileManager.default.createFile(atPath: f.path, contents: Data("#!/bin/sh\n".utf8))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        }
    }

    func testOrder() throws {
        let envRT = root.appendingPathComponent("env")
        let chosen = root.appendingPathComponent("chosen")
        let resources = root.appendingPathComponent("Bundle/Contents/Resources")
        let project = root.appendingPathComponent("project")
        let app = project.appendingPathComponent("app")
        try makeRuntime(envRT)
        try makeRuntime(chosen)
        try makeRuntime(resources.appendingPathComponent("wine"))
        try makeRuntime(project.appendingPathComponent("runtime/wine"))
        try FileManager.default.createDirectory(at: app.appendingPathComponent(".build/release"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: app.appendingPathComponent("Package.swift").path, contents: Data())
        let exe = app.appendingPathComponent(".build/release/Decanter")

        var l = RuntimeLocator(environment: ["DECANTER_WINE_ROOT": envRT.path], chosenFolder: chosen,
                               bundleResources: resources, executable: exe)
        XCTAssertEqual(l.locate()?.source, .environment)
        l.environment = [:]
        XCTAssertEqual(l.locate()?.source, .chosenFolder)
        l.chosenFolder = root.appendingPathComponent("missing")
        XCTAssertEqual(l.locate()?.source, .appBundle)
        l.bundleResources = nil
        let dev = l.locate()
        XCTAssertEqual(dev?.source, .development)
        XCTAssertEqual(dev?.root.resolvingSymlinksInPath().path,
                       project.appendingPathComponent("runtime/wine").resolvingSymlinksInPath().path)
    }

    func testPreferencesRoundTrip() throws {
        try Preferences(wineRoot: "/opt/w").save(dataRoot: root)
        XCTAssertEqual(Preferences.load(dataRoot: root).wineRoot, "/opt/w")
    }

    func testShortVersion() {
        XCTAssertEqual(WineRuntime.shortVersion("wine-11.21"), "11.21")
    }
}

final class ShortcutTests: XCTestCase {
    func testShellLinkRoundTrip() throws {
        let link = ShellLink(
            targetPath: #"C:\Program Files\Paint\paint.exe"#, workingDirectory: #"C:\Program Files\Paint"#,
            arguments: "--fresh", description: "Paint things")
        let parsed = try ShellLink.parse(link.encoded())
        XCTAssertEqual(parsed, link)
    }

    func testShortcutWithANullForArgumentsHasNoArguments() throws {
        // What the Rockstar Games Launcher installer writes: an "empty" argument string of one null.
        let written = ShellLink(
            targetPath: #"C:\Program Files\Rockstar Games\Launcher\LauncherPatcher.exe"#,
            workingDirectory: "C:\\Program Files\\Rockstar Games\\Launcher\\\u{0}junk", arguments: "\u{0}")
        let parsed = try ShellLink.parse(written.encoded())
        XCTAssertEqual(parsed.arguments, "")
        XCTAssertEqual(parsed.workingDirectory, #"C:\Program Files\Rockstar Games\Launcher\"#)
        XCTAssertEqual(WineController.splitWindowsArguments("\u{0}"), [])
        XCTAssertEqual(WineController.splitWindowsArguments("-a\u{0} \"b c\""), ["-a", "b c"])
    }

    func testAWebPageNamedLikeAnInstallerIsRefusedWithAReason() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func file(_ name: String, _ bytes: [UInt8]) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try Data(bytes).write(to: url)
            return url
        }
        let page = try file("Setup.msi", Array("<!DOCTYPE html><html><head><title>Just a moment</title>".utf8))
        XCTAssertTrue(WineController.problem(withFile: page)?.contains("web page") == true)
        let realMSI = try file("Real.msi", [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0])
        XCTAssertNil(WineController.problem(withFile: realMSI))
        let realEXE = try file("Real.exe", [0x4D, 0x5A, 0x90, 0])
        XCTAssertNil(WineController.problem(withFile: realEXE))
        let cut = try file("Cut.exe", [0x00, 0x01, 0x02])
        XCTAssertTrue(WineController.problem(withFile: cut)?.contains("not a Windows program") == true)
        XCTAssertTrue(WineController.problem(withFile: try file("Empty.exe", []))?.contains("empty") == true)
        // Scripts and shortcuts are not judged.
        XCTAssertNil(WineController.problem(withFile: try file("run.bat", Array("echo hi".utf8))))
    }

    func testRejectsOtherFiles() {
        XCTAssertThrowsError(try ShellLink.parse(Data("hello world, not a shortcut at all......".utf8)))
        XCTAssertThrowsError(try ShellLink.parse(Data()))
    }

    func testScannerFindsStartMenuPrograms() throws {
        let prefix = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: prefix) }
        let fm = FileManager.default
        let exeDir = prefix.appendingPathComponent("drive_c/Program Files/Paint")
        try fm.createDirectory(at: exeDir, withIntermediateDirectories: true)
        fm.createFile(atPath: exeDir.appendingPathComponent("paint.exe").path, contents: Data())

        let shared = prefix.appendingPathComponent("drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Paint")
        let user = prefix.appendingPathComponent("drive_c/users/me/AppData/Roaming/Microsoft/Windows/Start Menu/Programs")
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        try ShellLink(targetPath: #"C:\Program Files\Paint\paint.exe"#).encoded()
            .write(to: shared.appendingPathComponent("Paint.lnk"))
        try ShellLink(targetPath: #"C:\Program Files\Paint\uninst.exe"#).encoded()
            .write(to: shared.appendingPathComponent("Uninstall Paint.lnk"))
        try ShellLink(targetPath: #"C:\Program Files\Paint\paint.exe"#).encoded()
            .write(to: user.appendingPathComponent("Paint.lnk"))
        try Data("junk".utf8).write(to: user.appendingPathComponent("Broken.lnk"))
        try Data().write(to: user.appendingPathComponent("notes.txt"))

        let programs = ShortcutScanner.scan(prefix: prefix)
        XCTAssertEqual(programs.map(\.name), ["Broken", "Paint", "Uninstall Paint"])
        let paint = try XCTUnwrap(programs.first { $0.name == "Paint" })
        XCTAssertEqual(paint.group, "Paint")
        XCTAssertEqual(paint.target?.lastPathComponent, "paint.exe")
        XCTAssertTrue(paint.id.hasPrefix("drive_c/ProgramData/"))
        XCTAssertTrue(programs.last!.isSecondary)
    }
}

final class ProcessRunnerTests: XCTestCase {
    func testCapturesOutputAndStatus() throws {
        let r = try ProcessRunner.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "echo hello; echo oops >&2; exit 3"])
        XCTAssertEqual(r.status, 3)
        XCTAssertEqual(r.stdout, "hello\n")
        XCTAssertEqual(r.stderr, "oops\n")
    }

    /// A background child keeping the pipe open must not make the run hang.
    func testDoesNotWaitForInheritedPipes() throws {
        let start = Date()
        let r = try ProcessRunner.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "echo done; (sleep 20) &"], timeout: 10)
        XCTAssertTrue(r.succeeded)
        XCTAssertEqual(r.stdout, "done\n")
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testWaitCanBeRepeated() throws {
        let p = RunningProcess(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "sleep 0.2"],
                               environment: ProcessInfo.processInfo.environment)
        try p.start()
        XCTAssertTrue(p.wait(timeout: 5))
        XCTAssertTrue(p.wait(timeout: 1))
        XCTAssertTrue(p.wait(timeout: 1))
        XCTAssertEqual(p.exitStatus, 0)
    }

    func testTimeoutKills() throws {
        let r = try ProcessRunner.run(URL(fileURLWithPath: "/bin/sleep"), ["30"], timeout: 0.5)
        XCTAssertTrue(r.timedOut)
        XCTAssertFalse(r.succeeded)
    }

    func testLiveLines() throws {
        final class Box: @unchecked Sendable { var lines: [String] = []; let lock = NSLock() }
        let box = Box()
        _ = try ProcessRunner.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "printf 'a\\r\\nb\\nc'"]) { _, line in
            box.lock.lock(); box.lines.append(line); box.lock.unlock()
        }
        XCTAssertEqual(box.lines, ["a", "b", "c"])
    }
}

/// Engines, graphics modes and recipes. Nothing here downloads anything or starts Wine.
final class EngineTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DecanterEngines-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Makes a folder that looks like an installed engine, with the given graphics layers.
    func makeEngine(id: String = "test-engine", layers: [String] = ["renderers/dxmt/wine"]) throws -> EngineStore {
        let fm = FileManager.default
        let folder = root.appendingPathComponent(id)
        let bin = folder.appendingPathComponent("engine/bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        for tool in ["wine", "wineserver"] {
            let file = bin.appendingPathComponent(tool)
            fm.createFile(atPath: file.path, contents: Data("#!/bin/sh\n".utf8))
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        for layer in layers {
            try fm.createDirectory(at: folder.appendingPathComponent(layer), withIntermediateDirectories: true)
        }
        return EngineStore(enginesFolder: root)
    }

    func testStoreFindsOnlyRealEngines() throws {
        let store = try makeEngine()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("not-an-engine"), withIntermediateDirectories: true)
        XCTAssertEqual(store.installed().map(\.id), ["test-engine"])
        XCTAssertNotNil(store.engine(id: "test-engine"))
        XCTAssertNil(store.engine(id: "not-an-engine"))
        XCTAssertNil(store.engine(id: "../test-engine"), "an id must never walk out of the engines folder")
        XCTAssertNil(store.engine(id: nil))
    }

    func testGraphicsLayersFollowWhatIsInstalled() throws {
        let engine = try XCTUnwrap(makeEngine().engine(id: "test-engine"))
        XCTAssertTrue(engine.supports(.dxmt))
        XCTAssertFalse(engine.supports(.dxvk), "DXVK is not offered when its files are missing")
        XCTAssertEqual(GraphicsMode.allCases.filter { engine.supports($0, d3dmetal: nil) }, [.wineDefault, .dxmt])
    }

    func testEnvironmentSelectsTheGraphicsLayer() throws {
        let engine = try XCTUnwrap(makeEngine().engine(id: "test-engine"))
        var s = BottleSettings(name: "G", engineID: engine.id, graphics: .dxmt)
        let prefix = URL(fileURLWithPath: "/tmp/g")
        var env = WineEnvironment.forBottle(prefix: prefix, settings: s, runtime: engine.runtime, engine: engine, inherited: [:])
        XCTAssertEqual(env["WINEDLLPATH_PREPEND"], engine.overlay(for: .dxmt)?.path)
        XCTAssertEqual(env["WINESERVER"], engine.runtime.wineserver.path)
        XCTAssertTrue(env["DYLD_FALLBACK_LIBRARY_PATH"]?.hasPrefix(engine.frameworks.path) ?? false)
        XCTAssertEqual(env["DXMT_ALLOW_CROSS_PROCESS_SWAPCHAIN"], "1")

        // One program can ask for a different layer than its bottle, and set its own variables.
        env = WineEnvironment.forBottle(
            prefix: prefix, settings: s, runtime: engine.runtime, engine: engine, graphics: .wineDefault,
            extra: ["WINEMSYNC": "0", "bad key": "x"], inherited: ["WINEDLLPATH_PREPEND": "/somewhere/else"])
        XCTAssertNil(env["WINEDLLPATH_PREPEND"], "an inherited overlay must not leak in")
        XCTAssertEqual(env["WINEMSYNC"], "0")
        XCTAssertNil(env["bad key"])

        // A bottle without an engine gets no engine variables at all.
        s.engineID = nil
        env = WineEnvironment.forBottle(
            prefix: prefix, settings: s, runtime: WineRuntime(root: URL(fileURLWithPath: "/opt/wine"), source: .environment),
            inherited: [:])
        XCTAssertNil(env["WINEDLLPATH_PREPEND"])
        XCTAssertNil(env["DYLD_FALLBACK_LIBRARY_PATH"])
    }

    func testBottleKeepsItsEngine() throws {
        let store = try makeEngine()
        let classic = WineRuntime(root: URL(fileURLWithPath: "/opt/wine"), source: .environment)
        let controller = WineController(runtime: classic, engines: store)
        let plain = Bottle(url: URL(fileURLWithPath: "/tmp/plain"), settings: BottleSettings(name: "Plain"))
        XCTAssertEqual(try controller.context(for: plain).runtime.root.path, "/opt/wine")

        let gaming = Bottle(url: URL(fileURLWithPath: "/tmp/gaming"),
                            settings: BottleSettings(name: "Gaming", engineID: "test-engine", graphics: .dxmt))
        XCTAssertEqual(try controller.context(for: gaming).engine?.id, "test-engine")

        // A bottle whose engine is gone is refused, not started on a different Wine.
        let orphan = Bottle(url: URL(fileURLWithPath: "/tmp/orphan"),
                            settings: BottleSettings(name: "Orphan", engineID: "removed-engine"))
        XCTAssertThrowsError(try controller.context(for: orphan))
        XCTAssertThrowsError(try WineController(runtime: nil, engines: store).context(for: plain))
    }

    func testOlderSettingsFilesStillOpen() throws {
        let old = #"{"name":"Old","windowsVersion":"win7"}"#
        let s = try JSONDecoder.decanter.decode(BottleSettings.self, from: Data(old.utf8))
        XCTAssertNil(s.engineID)
        XCTAssertEqual(s.graphics, .wineDefault)
        XCTAssertTrue(s.programOptions.isEmpty)
        XCTAssertFalse(s.showFPS)
        XCTAssertTrue(s.addOns.isEmpty)
        XCTAssertTrue(s.libraryPrograms.isEmpty)

        // A whole-second date, because the file stores dates to the second.
        var new = BottleSettings(name: "New", created: Date(timeIntervalSince1970: 1_800_000_000),
                                 engineID: "e", graphics: .dxmt)
        new.programOptions["drive_c/game/game.exe"] = ProgramOptions(arguments: "-nobattleye", graphics: .dxvk)
        new.showFPS = true
        new.addOns = ["vcredist"]
        new.libraryPrograms = ["drive_c/Program Files/Rockstar Games/GTAV/PlayGTAV.exe"]
        let back = try JSONDecoder.decanter.decode(BottleSettings.self, from: JSONEncoder.decanter.encode(new))
        XCTAssertEqual(back, new)
    }

    func testProgramOptionsAreFoundWhateverTheSpelling() {
        let prefix = URL(fileURLWithPath: "/tmp/b")
        let a = ProgramOptions.key(forFile: prefix.appendingPathComponent("drive_c/Games/GTA5.exe"), in: prefix)
        let b = ProgramOptions.key(forFile: prefix.appendingPathComponent("drive_c/games/gta5.EXE"), in: prefix)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, "drive_c/games/gta5.exe")
    }

    func testCatalogPartsAreVerifiable() {
        for descriptor in EngineCatalog.all {
            XCTAssertFalse(descriptor.parts.isEmpty)
            for part in descriptor.parts {
                XCTAssertEqual(part.url.scheme, "https", "\(part.name) must be downloaded securely")
                XCTAssertEqual(part.sha256.count, 64, "\(part.name) needs a full SHA-256")
                XCTAssertTrue(part.sha256.allSatisfy { $0.isHexDigit })
                XCTAssertGreaterThan(part.size, 0)
            }
            XCTAssertTrue(descriptor.remove.contains("frameworks/renderer/apple_gptk"),
                          "Apple's D3DMetal is not ours to keep")
        }
    }

    func testChecksumOfAFile() throws {
        let file = root.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: file)
        XCTAssertEqual(try EngineInstaller.sha256(of: file),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testGraphicsReportParsing() {
        let good = """
        feature_level = 0xb000
        adapter = Apple M4 (vendor 0x106b, device 0x0000, vram 9093 MB)
        module d3d11.dll = C:\\windows\\system32\\d3d11.dll
        module winemetal.dll = C:\\windows\\system32\\winemetal.dll
        module wined3d.dll = (not loaded)
        module vulkan-1.dll = (not loaded)
        left pixel  = 255,0,0,255 (want 255,0,0,255)
        RESULT pixels correct
        """
        let r = GraphicsProbe.parse(good)
        XCTAssertTrue(r.passed)
        XCTAssertEqual(r.layer, .dxmt)
        XCTAssertEqual(r.adapter, "Apple M4")

        let fallback = """
        adapter = NVIDIA GeForce 8800 GTX (vendor 0x10de, device 0x0191, vram 18186 MB)
        module d3d11.dll = C:\\windows\\system32\\d3d11.dll
        module winemetal.dll = (not loaded)
        module wined3d.dll = C:\\windows\\system32\\wined3d.dll
        module vulkan-1.dll = (not loaded)
        FAIL CreateVertexShader hr=0x80070057
        """
        let f = GraphicsProbe.parse(fallback)
        XCTAssertFalse(f.passed)
        XCTAssertEqual(f.layer, .wine)
        XCTAssertEqual(f.failure, "CreateVertexShader hr=0x80070057")

        // Starting is not the same as drawing: wrong pixels must not pass.
        let wrong = GraphicsProbe.parse("module vulkan-1.dll = C:\\\\x\\nmodule d3d11.dll = C:\\\\x\\nRESULT pixels WRONG\n")
        XCTAssertFalse(wrong.passed)
    }

    func testEmbeddedTestProgramIsIntact() throws {
        let file = try GraphicsProbe.writeProgram(to: root.appendingPathComponent("probe"))
        XCTAssertEqual(try EngineInstaller.sha256(of: file), GraphicsProbeData.sha256)
        let head = try Data(contentsOf: file).prefix(2)
        XCTAssertEqual(Array(head), [0x4D, 0x5A], "a Windows program starts with MZ")
    }

    func testRecipes() {
        for recipe in Recipe.all {
            XCTAssertEqual(recipe.installerURL?.scheme, "https")
            XCTAssertFalse(recipe.notes.isEmpty)
        }
        XCTAssertEqual(Recipe.named("ROCKSTAR")?.id, "rockstar")
        XCTAssertNil(Recipe.named("nothing"))
        XCTAssertTrue(Recipe.rockstar.notes.contains { $0.contains("-nobattleye") })
        XCTAssertEqual(Recipe.rockstar.program?.options.environment["WINEMSYNC"], "0")
        XCTAssertEqual(Recipe.rockstar.program?.otherPaths.count, 1)
    }

    func testAppleGraphicsPartsAreFoundForRemoval() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DecanterTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let apple = root.appendingPathComponent("frameworks/renderer/d3dmetal/external/D3DMetal.framework")
        try fm.createDirectory(at: apple, withIntermediateDirectories: true)
        try Data().write(to: apple.deletingLastPathComponent().appendingPathComponent("libd3dshared.dylib"))
        let kept = root.appendingPathComponent("frameworks/renderer/dxvk/wine")
        try fm.createDirectory(at: kept, withIntermediateDirectories: true)

        let names = EngineCatalog.gaming.forbiddenNames
        XCTAssertFalse(names.isEmpty)
        let found = EngineInstaller.forbiddenItems(in: root, names: names)
        // The outer folder is reported once; what is inside it goes with it.
        XCTAssertEqual(found.map(\.lastPathComponent), ["d3dmetal"])
        found.forEach { try? fm.removeItem(at: $0) }
        XCTAssertTrue(EngineInstaller.forbiddenItems(in: root, names: names).isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: kept.path))
    }
}

final class EpicTests: XCTestCase {
    func testProgressLine() {
        let p = EpicClient.parseProgress("[DLManager] INFO: = Progress: 0.81% (1012/125700), Running for 00:00:35, ETA: 01:12:14")
        XCTAssertEqual(p?.fraction ?? 0, 0.0081, accuracy: 0.00001)
        XCTAssertEqual(p?.timeLeft, "01:12:14")
        XCTAssertNil(EpicClient.parseProgress("[DLManager] INFO:  - Downloaded: 649.44 MiB, Written: 723.78 MiB"))
    }

    func testDownloadStateFromTheLog() {
        let running = """
            [DLManager] INFO: = Progress: 50.00% (10/20), Running for 00:10:00, ETA: 00:10:00
            [DLManager] INFO:  - Downloaded: 649.44 MiB, Written: 723.78 MiB
            [DLManager] INFO:  + Download\t- 18.84 MiB/s (raw) / 18.98 MiB/s (decompressed)
            """
        guard case .running(let p) = EpicClient.downloadState(logTail: running, running: true) else { return XCTFail() }
        XCTAssertEqual(p.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(p.speed, "18.84 MiB/s")

        // Resumed with half the game already on disk: half of the rest done is three quarters overall.
        let head = "[cli] INFO: Install size: 1000.00 MiB\n[cli] INFO: Download size: 500.00 MiB (Compression savings: 2.1%)\n"
        guard case .running(let resumed) = EpicClient.downloadState(logTail: running, running: true, logHead: head)
        else { return XCTFail() }
        XCTAssertEqual(resumed.fraction, 0.75, accuracy: 0.0001)

        // Cut off by a restart: the runtime's own warning is not the reason shown.
        let cut = running + "\nmultiprocessing/resource_tracker.py:475: UserWarning: resource_tracker: leaked"
        XCTAssertEqual(EpicClient.downloadState(logTail: cut, running: false, logHead: head), .stopped("at 75.0%"))
        // Being asked to stop is not a complaint.
        XCTAssertEqual(EpicClient.downloadState(
            logTail: cut + "\n[DLWorker 6] WARNING: Immediate exit requested, quitting...", running: false, logHead: head),
            .stopped("at 75.0%"))
        XCTAssertEqual(EpicClient.downloadState(logTail: cut + "\n[cli] ERROR: Not enough disk space", running: false),
                       .stopped("Not enough disk space"))

        // Just resumed, before the first progress line: what is already on disk still counts.
        guard case .running(let fresh) = EpicClient.downloadState(logTail: head, running: true, logHead: head)
        else { return XCTFail() }
        XCTAssertEqual(fresh.fraction, 0.5, accuracy: 0.0001)

        XCTAssertEqual(EpicClient.downloadState(
            logTail: "[cli] INFO: Finished installation process in 3600.00 seconds.", running: false), .finished)
    }

    func testRockstarGamesAreStartedThroughAStandInForEpicsLauncher() throws {
        let prefix = FileManager.default.temporaryDirectory.appendingPathComponent("decanter-standin-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: prefix) }
        let system = prefix.appendingPathComponent("drive_c/windows/system32")
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        XCTAssertThrowsError(try WineController.prepareEpicStandIn(in: prefix), "no start program to copy")

        try Data("first".utf8).write(to: system.appendingPathComponent("start.exe"))
        let standIn = try WineController.prepareEpicStandIn(in: prefix)
        XCTAssertEqual(standIn.lastPathComponent, "EpicGamesLauncher.exe")
        XCTAssertEqual(try Data(contentsOf: standIn), Data("first".utf8))
        // Wine's program changed, as after an engine update: the copy follows.
        try Data("second".utf8).write(to: system.appendingPathComponent("start.exe"))
        XCTAssertEqual(try Data(contentsOf: try WineController.prepareEpicStandIn(in: prefix)), Data("second".utf8))

        let game = prefix.appendingPathComponent("drive_c/Games/Red Dead Redemption 2/PlayRDR2.exe")
        XCTAssertEqual(WineController.epicStandInCommand(standIn: standIn, game: game, prefix: prefix),
                       [standIn.path, "/wait", #"C:\Games\Red Dead Redemption 2\PlayRDR2.exe"#])
        XCTAssertEqual(WinePath.windowsPath(for: URL(fileURLWithPath: "/Volumes/Disk/Game/a.exe"), prefix: prefix),
                       #"Z:\Volumes\Disk\Game\a.exe"#)

        XCTAssertNotNil(EpicGame(appName: "x", title: "Grand Theft Auto V", developer: "Rockstar Games").companion)
        XCTAssertNil(EpicGame(appName: "y", title: "Another Game", developer: "Someone Else").companion)
        XCTAssertEqual(EpicGame(appName: "x", title: "Grand Theft Auto V Enhanced", developer: "Rockstar Games").neededArguments,
                       ["-nobattleye"])
        XCTAssertEqual(EpicGame(appName: "y", title: "Another Game", developer: "Someone Else").neededArguments, [])
    }

    func testProcessFamilyIsFoundToTheLastGeneration() {
        let table = EpicClient.parseProcessTable("  10     1\n  11    10\n  12    11\n  13    11\n  20     1\n  21    20\n")
        XCTAssertEqual(Set(EpicClient.descendants(of: 10, in: table)), [11, 12, 13])
        XCTAssertEqual(EpicClient.descendants(of: 13, in: table), [])
    }

    /// A stand-in client: a parent and two workers that ignore the polite signal, as the real one's did.
    private func standInClient() throws -> EpicClient {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("decanter-epic-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let client = EpicClient(dataRoot: root)
        try FileManager.default.createDirectory(at: client.folder, withIntermediateDirectories: true)
        let script = """
            #!/bin/sh
            if [ "$1" = worker ]; then trap "" INT; while :; do sleep 1; done; fi
            "$0" worker & "$0" worker &
            wait
            """
        try Data((script + "\n").utf8).write(to: client.binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: client.binary.path)
        return client
    }

    /// The two workers of a started stand-in download.
    private func workers(of pid: Int32, _ client: EpicClient) async throws -> [Int32] {
        var found: [Int32] = []
        for _ in 0..<50 where found.count < 2 {
            try await Task.sleep(for: .milliseconds(100))
            found = EpicClient.parseProcessTable(
                try await ProcessRunner.runAsync(URL(fileURLWithPath: "/bin/ps"), ["-axo", "pid=,ppid="]).stdout
            ).filter { $0.parent == pid && client.isClient($0.pid) }.map(\.pid)
        }
        return found
    }

    private func gone(_ pids: [Int32]) async throws -> Bool {
        for _ in 0..<20 where pids.contains(where: { kill($0, 0) == 0 }) { try await Task.sleep(for: .milliseconds(100)) }
        return pids.allSatisfy { kill($0, 0) != 0 }
    }

    func testStopEndsEveryPartOfADownload() async throws {
        let client = try standInClient()
        try client.startInstall(appName: "game", basePath: client.folder.appendingPathComponent("games"))
        let pid = try XCTUnwrap(client.downloadPID("game"))
        XCTAssertEqual(getpgid(pid), pid, "the download has its own process group")
        let family = [pid] + (try await workers(of: pid, client))
        XCTAssertEqual(family.count, 3, "a parent and two workers")
        guard case .running = client.downloadState("game") else { return XCTFail("should be running") }

        await client.stopInstall("game", patience: [(SIGINT, 2), (SIGTERM, 4)])
        XCTAssertTrue(family.allSatisfy { kill($0, 0) != 0 }, "nothing is left running")
        XCTAssertNotEqual(kill(-pid, 0), 0, "the group is empty")
        XCTAssertNil(client.downloadPID("game"))
        if case .running = client.downloadState("game") { XCTFail("should be stopped") }
    }

    /// The parent is killed from outside and its workers live on. Starting again ends them first.
    func testWorkersLeftBehindAreEndedBeforeTheNextStart() async throws {
        let client = try standInClient()
        let games = client.folder.appendingPathComponent("games")
        try client.startInstall(appName: "game", basePath: games)
        let first = try XCTUnwrap(client.downloadPID("game"))
        let orphans = try await workers(of: first, client)
        XCTAssertEqual(orphans.count, 2)
        kill(first, SIGKILL)
        _ = try await gone([first])
        XCTAssertTrue(orphans.allSatisfy { kill($0, 0) == 0 }, "the workers outlive their parent")

        try client.startInstall(appName: "game", basePath: games)
        let orphansGone = try await gone(orphans)
        XCTAssertTrue(orphansGone)
        XCTAssertNotNil(client.downloadPID("game"))
        await client.stopInstall("game", patience: [(SIGTERM, 4)])
    }

    /// After a restart the recorded process number can belong to any other program.
    func testAnotherProgramWithTheRecordedNumberIsNotADownload() throws {
        let client = try standInClient()
        try FileManager.default.createDirectory(at: client.downloads, withIntermediateDirectories: true)
        try Data("[DLManager] INFO: = Progress: 50.00% (10/20), Running for 00:10:00, ETA: 00:10:00\n".utf8)
            .write(to: client.logFile("game"))
        try Data("\(getpid())\n".utf8).write(to: client.pidFile("game"))
        XCTAssertNil(client.downloadPID("game"))
        XCTAssertEqual(client.downloadState("game"), .stopped("at 50.0%"))
        XCTAssertTrue(EpicClient.commandLine(of: getpid())?.contains("xctest") ?? false)
    }

    func testAuthorizationCodeIsFoundInWhateverWasPasted() {
        let code = "0123456789abcdef0123456789ABCDEF"
        XCTAssertEqual(EpicClient.authorizationCode(in: code), code)
        XCTAssertEqual(EpicClient.authorizationCode(in: " \(code)\n"), code)
        XCTAssertEqual(EpicClient.authorizationCode(
            in: #"{"redirectUrl":"https://localhost/launcher/authorized?code=x","authorizationCode":"\#(code)","sid":null}"#), code)
        XCTAssertNil(EpicClient.authorizationCode(in: "hello"))
        XCTAssertNil(EpicClient.authorizationCode(in: code + "ff"))
    }

    func testReadsTheClientsAnswers() throws {
        let status = EpicClient.parseStatus(Data(#"{"account": "<not logged in>", "games_available": 0}"#.utf8))
        XCTAssertFalse(status.signedIn)
        XCTAssertEqual(EpicClient.parseStatus(Data(#"warning line\n{"account": "Sam", "games_available": 3}"#.utf8)).account, "Sam")

        let games = EpicClient.parseLibrary(Data(#"""
            [{"app_name": "b1", "app_title": "Zebra Game", "metadata": {"developer": "Studio"}},
             {"app_name": "a1", "app_title": "Apple Game", "metadata": {}}]
            """#.utf8))
        XCTAssertEqual(games.map(\.title), ["Apple Game", "Zebra Game"])
        XCTAssertEqual(EpicClient.find("a1", in: games)?.title, "Apple Game")
        XCTAssertEqual(EpicClient.find("zebra", in: games)?.appName, "b1")
        XCTAssertNil(EpicClient.find("game", in: games), "two games match, so neither is picked")

        let installed = EpicClient.parseInstalled(Data(#"""
            [{"app_name": "a1", "title": "Apple Game", "install_path": "/x/Games/Apple", "executable": "Play.exe",
              "version": "1.0", "install_size": 2000000000}]
            """#.utf8))
        XCTAssertEqual(installed.first?.installSize, 2_000_000_000)

        let size = EpicClient.parseSize(Data(#"{"game": {}, "manifest": {"download_size": 10, "disk_size": 12, "build_version": "1"}}"#.utf8))
        XCTAssertEqual(size, EpicSize(download: 10, disk: 12, version: "1"))

        let launch = try XCTUnwrap(EpicClient.parseLaunch(Data(#"""
            {"game_parameters": ["-a"], "game_executable": "bin\\Play.exe", "game_directory": "/x/Games/Apple",
             "egl_parameters": ["-AUTH_PASSWORD=secret"], "launch_command": [], "working_directory": "/x/Games/Apple",
             "user_parameters": ["-b"], "environment": {"K": "V"}}
            """#.utf8)))
        XCTAssertEqual(launch.executable.path, "/x/Games/Apple/bin/Play.exe")
        XCTAssertEqual(launch.arguments, ["-a", "-b", "-AUTH_PASSWORD=secret"])
        XCTAssertEqual(launch.environment, ["K": "V"])
        XCTAssertNil(EpicClient.parseLaunch(Data("{}".utf8)))
    }

    func testDownloadFilesKeepToSafeNames() {
        let client = EpicClient(dataRoot: URL(fileURLWithPath: "/tmp/x"))
        XCTAssertEqual(client.logFile("../../etc/passwd").lastPathComponent, "etcpasswd.log")
        XCTAssertEqual(client.logFile("9d2d0eb64d5c").lastPathComponent, "9d2d0eb64d5c.log")
    }
}
