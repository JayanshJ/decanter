import Foundation

/// Checks that work without the window.
public enum Diagnostics {
    /// `--check`: prints where Wine is and its version. Returns the exit code.
    public static func check(print say: (String) -> Void = { print($0) }) -> Int32 {
        let dataRoot = AppInfo.defaultDataRoot()
        let prefs = Preferences.load(dataRoot: dataRoot)
        let locator = RuntimeLocator(chosenFolder: prefs.wineRoot.map { URL(fileURLWithPath: $0) })
        say("\(AppInfo.name) \(AppInfo.version)")
        let engines = EngineStore().installed()
        for e in engines {
            say("Engine: \(e.name) at \(e.root.path) (graphics: \(e.supportedGraphics.map(\.rawValue).joined(separator: ", ")))")
        }
        guard let runtime = locator.locate() else {
            say("Wine runtime: not found")
            if !engines.isEmpty {
                say("Bottles made with an installed engine still work; standard bottles need a Wine runtime.")
                say("Bottles folder: \(BottleStore(dataRoot: dataRoot).bottlesFolder.path)")
                return 0
            }
            say("Looked in:")
            for (source, url) in locator.candidates() { say("  - \(url.path) (\(source.displayName))") }
            if locator.candidates().isEmpty { say("  (no places to look)") }
            say("Set \(AppInfo.runtimeEnvironmentKey) to a Wine folder, or choose one in \(AppInfo.name) › Settings.")
            say("For games, no Wine folder is needed: run --install-engine, or choose Download Gaming Engine in the app.")
            return 1
        }
        say("Wine runtime: \(runtime.root.path)")
        say("Found by: \(runtime.source.displayName)")
        if let arch = runtime.architecture() { say("Architecture: \(arch)") }
        if Rosetta.isAppleSilicon {
            say("Rosetta 2: \(Rosetta.isInstalled ? "installed" : "not installed")")
        }
        guard let version = runtime.version() else {
            say("Wine version: could not be read (bin/wine did not run)")
            return 2
        }
        say("Wine version: \(version)")
        say("Bottles folder: \(BottleStore(dataRoot: dataRoot).bottlesFolder.path)")
        return 0
    }

    /// `--self-test`: makes a temporary bottle, runs `cmd /c echo` in it, checks the output, deletes it.
    public static func selfTest(print say: @escaping @Sendable (String) -> Void = { print($0) }) async -> Int32 {
        let started = Date()
        let prefs = Preferences.load(dataRoot: AppInfo.defaultDataRoot())
        guard let runtime = RuntimeLocator(chosenFolder: prefs.wineRoot.map { URL(fileURLWithPath: $0) }).locate()
        else {
            say("FAIL: no Wine runtime found (run --check for details)")
            return 1
        }
        say("Runtime: \(runtime.root.path) (\(runtime.version() ?? "unknown version"))")

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(AppInfo.name)-SelfTest-\(UUID().uuidString)", isDirectory: true)
        let store = BottleStore(dataRoot: tempRoot)
        let controller = WineController(runtime: runtime)
        var bottle: Bottle?
        var failures: [String] = []

        func cleanUp() async {
            if let bottle {
                await controller.stopAll(bottle)
                try? store.delete(bottle)
                say(FileManager.default.fileExists(atPath: bottle.url.path)
                    ? "Bottle could not be deleted: \(bottle.url.path)" : "Deleted the test bottle")
            }
            try? FileManager.default.removeItem(at: tempRoot)
        }

        do {
            let version = WindowsVersion.windows7
            var b = try store.create(name: "Self Test", windowsVersion: version)
            bottle = b
            say("Created bottle at \(b.url.path)")
            b = try await controller.initialise(b, progress: { fraction, message in
                say(String(format: "  [%3.0f%%] %@", fraction * 100, message))
            })
            try store.save(b)
            bottle = b

            let reloaded = try store.load(at: b.url)
            if reloaded.settings.applied.windowsVersion != version { failures.append("settings were not saved") }

            let build = await controller.registryValue(
                b, key: #"HKLM\Software\Microsoft\Windows NT\CurrentVersion"#, value: "CurrentBuildNumber")
            if let build, build.hasPrefix(version.expectedBuildPrefix) {
                say("Windows version check passed (\(version.displayName), build \(build))")
            } else {
                failures.append("Windows version not applied (build \(build ?? "unknown"))")
            }

            let marker = "\(AppInfo.name.uppercased())_SELF_TEST_\(Int.random(in: 1000...9999))"
            let r = try await controller.run(b, ["cmd", "/c", "echo", marker], timeout: 120)
            let lines = r.stdout.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if r.succeeded, lines.contains(marker) {
                say("cmd /c echo check passed (got \(marker))")
            } else {
                failures.append("cmd /c echo returned status \(r.status), output: \(r.stdout.debugDescription)")
            }

            // A long-running program shows up as running, and stopping it (as the Stop button
            // does) really ends the Windows program, not only the wine process.
            for args in [["ping", "-n", "60", "127.0.0.1"], ["cmd", "/c", "ping", "-n", "60", "127.0.0.1"]] {
                let long = try controller.start(b, arguments: args)
                try await Task.sleep(for: .seconds(3))
                let running = await controller.windowsProcesses(b).map { $0.name.lowercased() }
                if running.contains("ping.exe") {
                    say("Running-programs check passed (\(args.joined(separator: " ")) listed)")
                } else {
                    failures.append("running program not listed (saw \(running.joined(separator: ", ")))")
                }
                await controller.stop(long, in: b)
                let ended = long.wait(timeout: 15)
                try await Task.sleep(for: .seconds(1))
                let after = await controller.windowsProcesses(b).map { $0.name.lowercased() }
                if ended && !after.contains("ping.exe") {
                    say("Stop check passed (\(args.first!))")
                } else {
                    failures.append("stopping \(args.first!) left it running (still: \(after.joined(separator: ", ")))")
                }
            }

            // The high-resolution switch is written to the registry.
            var retina = b
            retina.settings.retinaMode = true
            retina = try await controller.applyRegistrySettings(retina)
            let value = await controller.registryValue(retina, key: #"HKCU\Software\Wine\Mac Driver"#, value: "RetinaMode")
            if value == "y" { say("High-resolution setting check passed") }
            else { failures.append("RetinaMode not written (got \(value ?? "nothing"))") }
        } catch {
            failures.append(error.localizedDescription)
        }

        await cleanUp()
        let seconds = Int(Date().timeIntervalSince(started))
        if failures.isEmpty {
            say("PASS (\(seconds)s)")
            return 0
        }
        failures.forEach { say("FAIL: \($0)") }
        return 1
    }

    /// `--create-bottle <name>`: makes and initialises a bottle in the normal Bottles folder.
    public static func createBottle(
        name: String, version: WindowsVersion, engineID: String? = nil, graphics: GraphicsMode? = nil,
        print say: @escaping @Sendable (String) -> Void = { print($0) }
    ) async -> Int32 {
        let dataRoot = AppInfo.defaultDataRoot()
        let prefs = Preferences.load(dataRoot: dataRoot)
        let runtime = RuntimeLocator(chosenFolder: prefs.wineRoot.map { URL(fileURLWithPath: $0) }).locate()
        let engines = EngineStore()
        var engine: Engine?
        var everyday = false
        if let engineID {
            guard let found = engines.engine(id: engineID) else {
                say("The engine “\(engineID)” is not installed (run --install-engine)")
                return 1
            }
            engine = found
        } else if runtime == nil {
            // Like the app: without a separate Wine, an everyday bottle runs on the engine.
            guard let found = engines.engine(id: EngineCatalog.gaming.id) else {
                say("No Wine found. Run --install-engine to download it (run --check for details).")
                return 1
            }
            engine = found
            everyday = true
        }
        if let graphics, graphics != .wineDefault, engine?.supports(graphics) != true {
            say("\(graphics.displayName) needs a bottle made with the gaming engine (add --gaming)")
            return 64
        }
        let store = BottleStore(dataRoot: dataRoot)
        let controller = WineController(runtime: runtime, engines: engines)
        var made: Bottle?
        do {
            var b = try store.create(name: name, windowsVersion: version)
            if let engine {
                b.settings.engineID = engine.id
                b.settings.graphics = graphics ?? (engine.supports(.dxmt) ? .dxmt : .wineDefault)
                b.settings.everyday = everyday
                try store.save(b)
            }
            made = b
            b = try await controller.initialise(b, progress: { f, m in
                say(String(format: "[%3.0f%%] %@", f * 100, m))
            })
            try store.save(b)
            say("Created “\(b.name)” at \(b.url.path)")
            return 0
        } catch {
            if let made {
                await controller.stopAll(made)
                try? store.delete(made)
            }
            say("Could not create the bottle: \(error.localizedDescription)")
            return 1
        }
    }
}
