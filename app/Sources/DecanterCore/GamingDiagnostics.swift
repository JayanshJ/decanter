import Foundation

/// Command-line checks and actions for engines, graphics and recipes.
extension Diagnostics {
    public typealias Say = @Sendable (String) -> Void

    static func megabytes(_ bytes: Int64) -> String { "\(bytes / 1_048_576) MB" }

    static func defaultController() -> WineController {
        let prefs = Preferences.load(dataRoot: AppInfo.defaultDataRoot())
        let runtime = RuntimeLocator(chosenFolder: prefs.wineRoot.map { URL(fileURLWithPath: $0) }).locate()
        return WineController(runtime: runtime)
    }

    /// `--engines`: what can be installed and what is.
    public static func engines(print say: Say = { print($0) }) -> Int32 {
        let store = EngineStore()
        say("Engines folder: \(store.enginesFolder.path)")
        for d in EngineCatalog.all {
            let installed = store.engine(id: d.id)
            say("\(d.id)\t\(installed == nil ? "not installed" : "installed")\t\(d.name) (download \(megabytes(d.downloadSize)))")
            if let installed {
                say("    Wine: \(installed.runtime.version() ?? "did not run")")
                say("    Graphics: \(installed.supportedGraphics.map(\.rawValue).joined(separator: ", "))")
            }
            for p in d.parts { say("    part: \(p.name), \(megabytes(p.size)), \(p.license), from \(p.madeBy)") }
        }
        return 0
    }

    /// `--install-engine [id]`: downloads, verifies and installs an engine.
    public static func installEngine(id: String?, print say: @escaping Say = { print($0) }) async -> Int32 {
        guard let descriptor = id.map({ EngineCatalog.descriptor(id: $0) }) ?? EngineCatalog.gaming else {
            say("Unknown engine. Known engines: \(EngineCatalog.all.map(\.id).joined(separator: ", "))")
            return 64
        }
        let store = EngineStore()
        if let existing = store.engine(id: descriptor.id) {
            say("Already installed at \(existing.root.path)")
            return 0
        }
        let last = LastMessage()
        do {
            let engine = try await EngineInstaller().install(descriptor, into: store) { fraction, message in
                if last.changed(message) { say(String(format: "[%3.0f%%] %@", fraction * 100, message)) }
            }
            say("Installed \(engine.name) at \(engine.root.path) (\(engine.runtime.version() ?? "version unknown"))")
            return 0
        } catch {
            say("Could not install the engine: \(error.localizedDescription)")
            return 1
        }
    }

    /// `--graphics-test --bottle <name>`: the Direct3D 11 test in an existing bottle, with its own graphics setting.
    public static func graphicsTest(bottleName: String, print say: @escaping Say = { print($0) }) async -> Int32 {
        guard let (_, bottle) = findBottle(bottleName, say: say) else { return 1 }
        do {
            let report = try await GraphicsProbe.run(controller: defaultController(), bottle: bottle)
            say("\(bottle.name): \(report.summary)")
            say(report.passed ? "PASS" : "FAIL")
            return report.passed ? 0 : 1
        } catch {
            say("FAIL: \(error.localizedDescription)")
            return 1
        }
    }

    /// `--graphics-test`: a temporary gaming bottle, the Direct3D 11 test in each graphics mode.
    public static func graphicsTest(print say: @escaping Say = { print($0) }) async -> Int32 {
        let started = Date()
        let engines = EngineStore()
        guard let engine = engines.engine(id: EngineCatalog.gaming.id) else {
            say("FAIL: the gaming engine is not installed (run --install-engine)")
            return 1
        }
        say("Engine: \(engine.name) (\(engine.runtime.version() ?? "unknown version"))")
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(AppInfo.name)-GraphicsTest-\(UUID().uuidString)", isDirectory: true)
        let store = BottleStore(dataRoot: tempRoot)
        let controller = WineController(runtime: nil, engines: engines)
        var bottle: Bottle?
        var failures: [String] = []
        do {
            var b = try store.create(name: "Graphics Test", windowsVersion: .windows10)
            b.settings.engineID = engine.id
            b.settings.graphics = .dxmt
            try store.save(b)
            bottle = b
            b = try await controller.initialise(b, progress: { fraction, message in
                say(String(format: "  [%3.0f%%] %@", fraction * 100, message))
            })
            try store.save(b)
            bottle = b

            let dxmt = try await GraphicsProbe.run(controller: controller, bottle: b, graphics: .dxmt)
            say("DXMT: \(dxmt.summary)")
            if !dxmt.passed { failures.append("DXMT did not draw correctly") }
            if dxmt.layer != .dxmt { failures.append("DXMT was selected but the program ran on \(dxmt.layer.rawValue)") }

            // For comparison only: these show what the same program gets without DXMT.
            let plain = try await GraphicsProbe.run(controller: controller, bottle: b, graphics: .wineDefault)
            say("Wine’s own (for comparison): \(plain.summary)")
            if engine.supports(.dxvk) {
                let dxvk = try await GraphicsProbe.run(controller: controller, bottle: b, graphics: .dxvk)
                say("DXVK (for comparison): \(dxvk.summary)")
                if dxvk.layer == .dxvk && !dxvk.passed {
                    say("  DXVK started but did not draw this test correctly; keep it as a fallback for launcher windows only.")
                }
            }
            if controller.d3dmetal != nil {
                let apple = try await GraphicsProbe.run(controller: controller, bottle: b, graphics: .d3dmetal)
                say("D3DMetal (your copy): \(apple.summary)")
                if !apple.passed { failures.append("D3DMetal did not draw correctly") }
                if apple.layer != .d3dmetal { failures.append("D3DMetal was selected but the program ran on \(apple.layer.rawValue)") }
            }
        } catch {
            failures.append(error.localizedDescription)
        }
        if let bottle {
            await controller.stopAll(bottle)
            try? store.delete(bottle)
        }
        try? FileManager.default.removeItem(at: tempRoot)
        let seconds = Int(Date().timeIntervalSince(started))
        if failures.isEmpty {
            say("PASS (\(seconds)s)")
            return 0
        }
        failures.forEach { say("FAIL: \($0)") }
        return 1
    }

    static func findBottle(_ name: String, say: Say) -> (BottleStore, Bottle)? {
        let store = BottleStore(dataRoot: AppInfo.defaultDataRoot())
        guard let bottle = store.list().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            say("No bottle called “\(name)” in \(store.bottlesFolder.path)")
            return nil
        }
        return (store, bottle)
    }

    /// `--setup <recipe> --bottle <name>`: applies a recipe and runs the vendor's installer.
    public static func setUp(
        recipeID: String, bottleName: String, runInstaller: Bool = true, print say: @escaping Say = { print($0) }
    ) async -> Int32 {
        guard let recipe = Recipe.named(recipeID) else {
            say("Unknown recipe. Known recipes: \(Recipe.all.map(\.id).joined(separator: ", "))")
            return 64
        }
        guard let (store, bottle) = findBottle(bottleName, say: say) else { return 1 }
        let controller = defaultController()
        let runner = RecipeRunner(
            controller: controller, downloads: store.dataRoot.appendingPathComponent("Downloads", isDirectory: true))
        do {
            let prepared = try await runner.prepare(recipe, bottle: bottle)
            try store.save(prepared)
            say("Applied the \(recipe.title) settings to “\(prepared.name)” (graphics: \(prepared.settings.graphics.displayName))")
            for note in recipe.notes { say("  Note: \(note)") }
            guard runInstaller else { return 0 }
            guard let installer = try await runner.downloadInstaller(recipe) else { return 0 }
            say("Downloaded \(installer.lastPathComponent) from \(recipe.installerURL?.host ?? "the vendor"); starting it")
            let process = try controller.start(prepared, file: installer, arguments: recipe.installerArguments) { _, line in
                say("  \(line)")
            }
            let code = await process.waitAsync()
            say("The installer finished with exit code \(code)")
            return code == 0 ? 0 : 1
        } catch {
            say("Could not set up \(recipe.title): \(error.localizedDescription)")
            return 1
        }
    }

    /// `--start <bottle> <program name>`: starts an installed program from its Start Menu shortcut,
    /// the same way the Programs list does, and waits for it.
    public static func start(
        bottleName: String, programName: String, print say: @escaping Say = { print($0) }
    ) async -> Int32 {
        guard let (_, bottle) = findBottle(bottleName, say: say) else { return 1 }
        let programs = ShortcutScanner.scan(prefix: bottle.prefix)
        guard let program = programs.first(where: { $0.name.caseInsensitiveCompare(programName) == .orderedSame }) else {
            say("No program called “\(programName)” in “\(bottle.name)”. It has: \(programs.map(\.name).joined(separator: ", "))")
            return 1
        }
        do {
            let process = try defaultController().start(bottle, program: program) { _, line in say(line) }
            say("Started \(program.name)")
            return await process.waitAsync()
        } catch {
            say("Could not start \(program.name): \(error.localizedDescription)")
            return 1
        }
    }

    /// `--run <bottle> <file> [arguments…]`: starts a program in a bottle and waits for it.
    public static func run(
        bottleName: String, file: String, arguments: [String], print say: @escaping Say = { print($0) }
    ) async -> Int32 {
        guard let (_, bottle) = findBottle(bottleName, say: say) else { return 1 }
        let controller = defaultController()
        // A path inside the bottle may be given relative to the bottle folder.
        let direct = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
        let inside = bottle.url.appendingPathComponent(file)
        let target = FileManager.default.fileExists(atPath: inside.path) && !file.hasPrefix("/") ? inside : direct
        guard FileManager.default.fileExists(atPath: target.path) else {
            say("No such file: \(target.path)")
            return 1
        }
        do {
            let process = try controller.start(bottle, file: target, arguments: arguments) { _, line in say(line) }
            return await process.waitAsync()
        } catch {
            say(error.localizedDescription)
            return 1
        }
    }
}

/// Remembers the last progress message so repeated ones are printed once.
final class LastMessage: @unchecked Sendable {
    private var value = ""
    private let lock = NSLock()
    func changed(_ new: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if new == value { return false }
        value = new
        return true
    }
}
