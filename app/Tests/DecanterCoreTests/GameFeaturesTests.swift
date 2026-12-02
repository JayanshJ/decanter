import Foundation
import XCTest
@testable import DecanterCore

final class SteamLibraryTests: XCTestCase {
    let manifest = """
    "AppState"
    {
    \t"appid"\t\t"271590"
    \t"Universe"\t\t"1"
    \t"name"\t\t"Grand Theft Auto V Legacy"
    \t"StateFlags"\t\t"4"
    \t"installdir"\t\t"Grand Theft Auto V"
    \t"InstalledDepots"
    \t{
    \t\t"271591"
    \t\t{
    \t\t\t"manifest"\t\t"123"
    \t\t}
    \t}
    }
    """

    func testAnInstalledGameIsReadFromItsManifest() throws {
        let found = try XCTUnwrap(SteamLibrary.parseManifest(manifest))
        XCTAssertEqual(found.appID, "271590")
        XCTAssertEqual(found.name, "Grand Theft Auto V Legacy")
    }

    func testAGameStillDownloadingIsLeftOut() {
        let downloading = manifest.replacingOccurrences(of: "\"StateFlags\"\t\t\"4\"", with: "\"StateFlags\"\t\t\"1026\"")
        XCTAssertNil(SteamLibrary.parseManifest(downloading))
        // 1030 has the "fully installed" bit as well as "update running".
        let updating = manifest.replacingOccurrences(of: "\"StateFlags\"\t\t\"4\"", with: "\"StateFlags\"\t\t\"1030\"")
        XCTAssertNotNil(SteamLibrary.parseManifest(updating))
    }

    func testLibraryFoldersBecomeMacFolders() {
        let vdf = """
        "libraryfolders"
        {
        \t"0"
        \t{
        \t\t"path"\t\t"C:\\\\Program Files (x86)\\\\Steam"
        \t\t"label"\t\t""
        \t}
        \t"1"
        \t{
        \t\t"path"\t\t"D:\\\\SteamLibrary"
        \t}
        }
        """
        let prefix = URL(fileURLWithPath: "/tmp/bottle")
        let folders = SteamLibrary.libraryFolders(vdf: vdf, prefix: prefix)
        XCTAssertEqual(folders.first?.path, "/tmp/bottle/drive_c/Program Files (x86)/Steam")
        // D: means nothing until the bottle maps it to a folder; then it is followed.
        XCTAssertEqual(folders.count, 1)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vdf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = root.appendingPathComponent("Disk", isDirectory: true)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: disk.appendingPathComponent("SteamLibrary"), withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("dosdevices/d:").path,
                                                    withDestinationPath: disk.path)
        let mapped = SteamLibrary.libraryFolders(vdf: vdf, prefix: root)
        XCTAssertEqual(mapped.count, 2)
        XCTAssertEqual(mapped.last?.lastPathComponent, "SteamLibrary")
    }

    func testGamesAreFoundInABottleAndSteamsOwnPartsAreNot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("steam-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bottle = Bottle(url: root, settings: BottleSettings(name: "S"))
        let apps = bottle.url.appendingPathComponent(SteamLibrary.folder).appendingPathComponent("steamapps")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try manifest.write(to: apps.appendingPathComponent("appmanifest_271590.acf"), atomically: true, encoding: .utf8)
        let redist = manifest.replacingOccurrences(of: "271590", with: "228980")
        try redist.write(to: apps.appendingPathComponent("appmanifest_228980.acf"), atomically: true, encoding: .utf8)

        let games = SteamLibrary.games(in: bottle)
        XCTAssertEqual(games.map(\.key), ["271590"])
        XCTAssertEqual(games.first?.store, .steam)
        XCTAssertEqual(games.first?.cover?.host, "cdn.cloudflare.steamstatic.com")
        XCTAssertEqual(games.first?.fallbackCover?.lastPathComponent, "header.jpg")
    }
}

final class EpicLibraryTests: XCTestCase {
    func testCoversComeFromTheCatalogTallFirst() throws {
        let json = """
        [{"app_name":"abc","app_title":"Some Game","metadata":{"developer":"Maker","keyImages":[
          {"type":"DieselGameBox","url":"https://cdn1.epicgames.com/wide.jpg"},
          {"type":"DieselGameBoxTall","url":"https://cdn1.epicgames.com/tall.jpg"}]}},
         {"app_name":"def","app_title":"No Art","metadata":{"developer":"Maker"}},
         {"app_name":"ghi","app_title":"Plain Web","metadata":{"keyImages":[{"type":"Thumbnail","url":"http://insecure/x.jpg"}]}}]
        """
        let games = EpicClient.parseLibrary(Data(json.utf8))
        XCTAssertEqual(games.first { $0.appName == "abc" }?.cover?.lastPathComponent, "tall.jpg")
        XCTAssertNil(games.first { $0.appName == "def" }?.cover)
        XCTAssertNil(games.first { $0.appName == "ghi" }?.cover, "only https pictures are fetched")
    }

    func testTheCatalogIsRememberedAndOnlyThisBottlesGamesAreShown() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("epic-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let client = EpicClient(dataRoot: root)
        let cache = EpicCatalogCache(client: client)
        XCTAssertTrue(cache.load().isEmpty)
        try cache.save([EpicGame(appName: "abc", title: "Some Game", developer: "Rockstar Games",
                                 cover: URL(string: "https://cdn1.epicgames.com/tall.jpg"))])
        let catalog = cache.load()
        XCTAssertEqual(catalog["abc"]?.developer, "Rockstar Games")

        let bottle = Bottle(url: URL(fileURLWithPath: "/tmp/Bottles/Games"), settings: BottleSettings(name: "Games"))
        let installed = [
            EpicInstalledGame(appName: "abc", title: "abc", installPath: "/tmp/Bottles/Games/drive_c/Games/Some",
                              executable: "a.exe", version: "1", installSize: 1),
            EpicInstalledGame(appName: "xyz", title: "Elsewhere", installPath: "/tmp/Bottles/Games 2/drive_c/Games/X",
                              executable: "x.exe", version: "1", installSize: 1),
        ]
        let games = EpicCatalogCache.games(installed: installed, catalog: catalog, in: bottle)
        XCTAssertEqual(games.map(\.title), ["Some Game"])
        XCTAssertEqual(games.first?.cover?.lastPathComponent, "tall.jpg")
    }
}

final class GameAddOnTests: XCTestCase {
    func testEveryAddOnIsPinnedToAnHTTPSFileAndChecksum() {
        for addOn in GameAddOn.all {
            XCTAssertFalse(addOn.files.isEmpty)
            XCTAssertFalse(addOn.proof.isEmpty)
            for file in addOn.files {
                XCTAssertEqual(file.url.scheme, "https", file.fileName)
                XCTAssertNotEqual(file.url.host, "aka.ms", "a moving link cannot be pinned")
                XCTAssertEqual(file.sha256.count, 64, file.fileName)
                XCTAssertTrue(file.sha256.allSatisfy { "0123456789abcdef".contains($0) }, file.fileName)
                XCTAssertGreaterThan(file.size, 1_000_000)
            }
        }
        XCTAssertTrue(GameAddOn.successCodes.isSuperset(of: [0, 3010, 1638]))
        XCTAssertNotNil(GameAddOn.named("VCREDIST"))
    }

    func testWinesPlaceholdersDoNotCountAsInstalled() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("addon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var bottle = Bottle(url: root, settings: BottleSettings(name: "A"))
        let addOn = GameAddOn.visualCpp
        for path in addOn.proof {
            let file = bottle.url.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var placeholder = Data([0x4D, 0x5A] + Array(repeating: 0, count: 62))
            placeholder.append(Data("Wine builtin DLL".utf8))
            try placeholder.write(to: file)
        }
        XCTAssertEqual(AddOnInstaller.missing(addOn, in: bottle).count, addOn.proof.count)

        for path in addOn.proof {
            try Data([0x4D, 0x5A] + Array(repeating: 0x90, count: 300)).write(to: bottle.url.appendingPathComponent(path))
        }
        XCTAssertTrue(AddOnInstaller.missing(addOn, in: bottle).isEmpty)
        // Microsoft's files alone are not used until Wine is told to prefer them.
        XCTAssertFalse(AddOnInstaller.isInstalled(addOn, in: bottle))
        bottle.settings.dllOverrides = AddOnInstaller.preferNative(addOn.nativeDLLs, in: bottle.settings.dllOverrides)
        XCTAssertTrue(AddOnInstaller.isInstalled(addOn, in: bottle))
    }

    func testThePersonsOwnDLLChoicesAreKept() {
        let own = [DLLOverride(dll: "MSVCP140", mode: .builtin)]
        let merged = AddOnInstaller.preferNative(["msvcp140", "vcruntime140"], in: own)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?.mode, .builtin)
        XCTAssertEqual(merged.last?.dll, "vcruntime140")
        XCTAssertEqual(AddOnInstaller.record(.dotnet, in: ["dotnet-desktop"]), ["dotnet-desktop"])
    }
}

final class D3DMetalTests: XCTestCase {
    var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("d3dm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    /// A stand-in for the toolkit's layout: no Apple files, only empty ones with the same names.
    func makeToolkit(at volume: URL) throws -> URL {
        let fm = FileManager.default
        let lib = volume.appendingPathComponent("redist/lib", isDirectory: true)
        let framework = lib.appendingPathComponent("external/D3DMetal.framework/Versions/A/Resources", isDirectory: true)
        try fm.createDirectory(at: framework, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: lib.appendingPathComponent("external/D3DMetal.framework/Versions/Current").path, withDestinationPath: "A")
        let plist: NSDictionary = ["CFBundleShortVersionString": "9.9"]
        plist.write(to: framework.appendingPathComponent("Info.plist"), atomically: true)
        try Data("bridge".utf8).write(to: lib.appendingPathComponent("external/libd3dshared.dylib"))
        let windows = lib.appendingPathComponent("wine/x86_64-windows", isDirectory: true)
        let unix = lib.appendingPathComponent("wine/x86_64-unix", isDirectory: true)
        try fm.createDirectory(at: windows, withIntermediateDirectories: true)
        try fm.createDirectory(at: unix, withIntermediateDirectories: true)
        for dll in ["d3d12.dll", "d3d11.dll", "dxgi.dll"] { try Data().write(to: windows.appendingPathComponent(dll)) }
        try fm.createSymbolicLink(atPath: unix.appendingPathComponent("d3d12.so").path,
                                  withDestinationPath: "../../external/libd3dshared.dylib")
        try Data().write(to: volume.appendingPathComponent("License.pdf"))
        return lib
    }

    func testFindsAndChecksTheToolkit() throws {
        let volume = temp.appendingPathComponent("Volume", isDirectory: true)
        let lib = try makeToolkit(at: volume)
        XCTAssertEqual(D3DMetalStore.findLib(in: volume)?.standardizedFileURL.path, lib.standardizedFileURL.path)
        XCTAssertEqual(D3DMetalCopy.problems(inLib: lib), [])
        try FileManager.default.removeItem(at: lib.appendingPathComponent("wine/x86_64-windows/d3d12.dll"))
        XCTAssertEqual(D3DMetalCopy.problems(inLib: lib), ["wine/x86_64-windows/d3d12.dll"])
        XCTAssertNil(D3DMetalStore.findLib(in: temp.appendingPathComponent("nothing")))
    }

    func testTheGraphicsTestNeedsProofOfD3DMetal() {
        let output = "adapter = AMD Compatibility Mode\nmodule d3d11.dll = C:\\windows\\system32\\d3d11.dll\nmodule wined3d.dll = (not loaded)\nRESULT pixels correct\n"
        XCTAssertEqual(GraphicsProbe.parse(output).layer, .other, "asking for D3DMetal is not proof")
        let dyld = "dyld[1]: <UUID> /Users/x/Decanter/D3DMetal/lib/external/D3DMetal.framework/Versions/A/D3DMetal\n"
        XCTAssertEqual(GraphicsProbe.parse(output, libraries: dyld).layer, .d3dmetal)
        let fellBack = output.replacingOccurrences(of: "wined3d.dll = (not loaded)", with: "wined3d.dll = C:\\windows\\system32\\wined3d.dll")
        XCTAssertEqual(GraphicsProbe.parse(fellBack, libraries: dyld).layer, .wine)
    }

    func testInnerDiskImagesAreFound() throws {
        let outer = temp.appendingPathComponent("Outer", isDirectory: true)
        try FileManager.default.createDirectory(at: outer, withIntermediateDirectories: true)
        for name in ["Evaluation environment for Windows games 3.0.dmg", "Read Me.pdf", ".hidden.dmg"] {
            try Data().write(to: outer.appendingPathComponent(name))
        }
        XCTAssertEqual(D3DMetalStore.innerImages(in: outer).map(\.lastPathComponent),
                       ["Evaluation environment for Windows games 3.0.dmg"])
    }

    func testAddingKeepsLinksAndReplacesOnlyWhenComplete() async throws {
        let volume = temp.appendingPathComponent("Volume", isDirectory: true)
        _ = try makeToolkit(at: volume)
        let store = D3DMetalStore(dataRoot: temp.appendingPathComponent("Data"))
        XCTAssertNil(store.current)

        let copy = try await store.add(from: volume)
        XCTAssertEqual(store.current, copy)
        XCTAssertEqual(copy.version, "9.9")
        let link = copy.wineFolder.appendingPathComponent("x86_64-unix/d3d12.so").path
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link), "../../external/libd3dshared.dylib")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.root.appendingPathComponent("License.pdf").path))

        // A broken toolkit is refused and the working copy stays.
        let broken = temp.appendingPathComponent("Broken", isDirectory: true)
        let brokenLib = try makeToolkit(at: broken)
        try FileManager.default.removeItem(at: brokenLib.appendingPathComponent("external/libd3dshared.dylib"))
        do { _ = try await store.add(from: broken); XCTFail("an incomplete toolkit was accepted") } catch {}
        XCTAssertNotNil(store.current)

        try store.remove()
        XCTAssertNil(store.current)
    }

    func testD3DMetalEnvironmentAndRefusal() async throws {
        let volume = temp.appendingPathComponent("Volume", isDirectory: true)
        _ = try makeToolkit(at: volume)
        let copy = try await D3DMetalStore(dataRoot: temp.appendingPathComponent("Data")).add(from: volume)

        let engine = Engine(id: "e", name: "E", root: temp.appendingPathComponent("engine"))
        XCTAssertFalse(engine.supports(.d3dmetal, d3dmetal: nil))
        XCTAssertTrue(engine.supports(.d3dmetal, d3dmetal: copy))

        let settings = BottleSettings(name: "G", engineID: "e", graphics: .d3dmetal)
        let env = WineEnvironment.forBottle(prefix: temp, settings: settings, runtime: engine.runtime, engine: engine,
                                            inherited: [:], d3dmetal: copy)
        XCTAssertEqual(env["WINEDLLPATH_PREPEND"], copy.wineFolder.path, "no DXMT in this engine, so D3DMetal alone")
        XCTAssertEqual(env["CX_APPLEGPTK_LIBD3DSHARED_PATH"], copy.sharedLibrary.path)
        XCTAssertTrue(env["DYLD_FALLBACK_FRAMEWORK_PATH"]?.hasPrefix(copy.external.path + ":") ?? false)

        // With DXMT in the engine it is searched second, for 32-bit programs.
        let dxmt = engine.root.appendingPathComponent("renderers/dxmt/wine", isDirectory: true)
        try FileManager.default.createDirectory(at: dxmt, withIntermediateDirectories: true)
        let both = WineEnvironment.forBottle(prefix: temp, settings: settings, runtime: engine.runtime, engine: engine,
                                             inherited: [:], d3dmetal: copy)
        XCTAssertEqual(both["WINEDLLPATH_PREPEND"], copy.wineFolder.path + ":" + dxmt.path)

        // Another layer chosen for one program: nothing of D3DMetal is set.
        let other = WineEnvironment.forBottle(prefix: temp, settings: settings, runtime: engine.runtime, engine: engine,
                                              graphics: .dxmt, inherited: [:], d3dmetal: copy)
        XCTAssertNil(other["CX_APPLEGPTK_LIBD3DSHARED_PATH"])

        // A bottle set to D3DMetal without a copy is refused rather than quietly drawn another way.
        let engines = EngineStore(enginesFolder: temp.appendingPathComponent("Engines"))
        let bottle = Bottle(url: temp.appendingPathComponent("b"), settings: BottleSettings(name: "B", graphics: .d3dmetal))
        let controller = WineController(runtime: WineRuntime(root: URL(fileURLWithPath: "/opt/wine"), source: .environment),
                                        engines: engines, d3dmetal: nil)
        XCTAssertThrowsError(try controller.environment(for: bottle))
    }
}

final class EverydayOnEngineTests: XCTestCase {
    func testEverydayFlagIsKeptAndOptional() throws {
        var s = BottleSettings(name: "Office", engineID: "e", graphics: .dxmt)
        s.everyday = true
        let data = try JSONEncoder.decanter.encode(s)
        XCTAssertTrue(try JSONDecoder.decanter.decode(BottleSettings.self, from: data).everyday)
        let old = #"{"name":"Old","engineID":"e"}"#
        XCTAssertFalse(try JSONDecoder.decanter.decode(BottleSettings.self, from: Data(old.utf8)).everyday)
    }
}
