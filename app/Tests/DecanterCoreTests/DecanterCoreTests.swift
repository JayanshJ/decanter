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
        XCTAssertEqual(engine.supportedGraphics, [.wineDefault, .dxmt])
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

        // A whole-second date, because the file stores dates to the second.
        var new = BottleSettings(name: "New", created: Date(timeIntervalSince1970: 1_800_000_000),
                                 engineID: "e", graphics: .dxmt)
        new.programOptions["drive_c/game/game.exe"] = ProgramOptions(arguments: "-nobattleye", graphics: .dxvk)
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
