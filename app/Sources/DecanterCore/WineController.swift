import Foundation

/// The built-in Wine tools a bottle offers.
public enum BottleTool: String, CaseIterable, Identifiable, Sendable {
    case configuration, registry, taskManager, controlPanel, commandPrompt

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .configuration: "Wine Configuration"
        case .registry: "Registry Editor"
        case .taskManager: "Task Manager"
        case .controlPanel: "Control Panel"
        case .commandPrompt: "Command Prompt"
        }
    }

    public var summary: String {
        switch self {
        case .configuration: "Drives, graphics, audio and libraries"
        case .registry: "View and edit the bottle’s registry"
        case .taskManager: "See Windows processes in this bottle"
        case .controlPanel: "Windows control panel items"
        case .commandPrompt: "A Windows command line in this bottle"
        }
    }

    /// Arguments after `wine`.
    public var wineArguments: [String] {
        switch self {
        case .configuration: ["winecfg"]
        case .registry: ["regedit"]
        case .taskManager: ["taskmgr"]
        case .controlPanel: ["control"]
        case .commandPrompt: ["wineconsole", "cmd"]
        }
    }
}

/// What kind of file is being started.
public enum LaunchKind: Sendable, Equatable {
    case executable, installerPackage, batch, shortcut

    public init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "exe", "com", "scr": self = .executable
        case "msi", "msp": self = .installerPackage
        case "bat", "cmd": self = .batch
        case "lnk": self = .shortcut
        default: return nil
        }
    }

    public static let pickableExtensions = ["exe", "msi", "msp", "bat", "cmd", "lnk", "com"]
}

/// A Windows process as reported by `tasklist` inside a bottle.
public struct WindowsProcess: Identifiable, Hashable, Sendable {
    public var id: Int { pid }
    public var name: String
    public var pid: Int

    /// Wine's own background services, hidden from the "running" list.
    public var isSystem: Bool {
        ["services.exe", "winedevice.exe", "svchost.exe", "plugplay.exe", "explorer.exe", "rpcss.exe",
         "tasklist.exe", "start.exe", "conhost.exe", "wineboot.exe", "winemenubuilder.exe", "rundll32.exe",
         "mscorsvw.exe", "cmd.exe", "taskkill.exe", "reg.exe"]
            .contains(name.lowercased())
    }

    /// Parses `tasklist /fo csv /nh` output.
    public static func parseTasklistCSV(_ text: String) -> [WindowsProcess] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" \r"))
            }
            guard fields.count >= 2, let pid = Int(fields[1]) else { return nil }
            return WindowsProcess(name: fields[0], pid: pid)
        }
    }
}

/// Runs Wine for a bottle: creating the prefix, applying settings, starting programs and tools.
public struct WineController: Sendable {
    /// The Wine chosen in Settings, used by bottles that have no engine of their own.
    public var runtime: WineRuntime?
    public var engines: EngineStore
    public var inheritedEnvironment: [String: String]
    /// The person's own copy of Apple's D3DMetal, if they added one.
    public var d3dmetal: D3DMetalCopy?

    public init(
        runtime: WineRuntime?, engines: EngineStore = EngineStore(),
        inheritedEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        d3dmetal: D3DMetalCopy? = D3DMetalStore().current
    ) {
        self.runtime = runtime
        self.engines = engines
        self.inheritedEnvironment = inheritedEnvironment
        self.d3dmetal = d3dmetal
    }

    /// The Wine a bottle runs on, and its engine when it has one.
    public struct Context: Sendable {
        public var runtime: WineRuntime
        public var engine: Engine?
    }

    /// A bottle made with an engine only ever runs on that engine; it is never quietly
    /// started with a different Wine.
    public func context(for bottle: Bottle) throws -> Context {
        if let id = bottle.settings.engineID {
            guard let engine = engines.engine(id: id) else {
                throw ProcessError("“\(bottle.name)” was made with the engine “\(id)”, which is not installed. Install it again in \(AppInfo.name) › Settings.")
            }
            return Context(runtime: engine.runtime, engine: engine)
        }
        guard let runtime else {
            throw ProcessError("No Wine runtime is set up. Choose one in \(AppInfo.name) › Settings.")
        }
        return Context(runtime: runtime, engine: engines.engine(containing: runtime.root))
    }

    /// The engine behind a bottle, if any (nil for plain Wine bottles or a missing engine).
    public func engine(for bottle: Bottle) -> Engine? { (try? context(for: bottle))?.engine }

    public typealias Progress = @Sendable (Double, String) -> Void
    public typealias Output = @Sendable (OutputStream, String) -> Void

    public func environment(
        for bottle: Bottle, graphics: GraphicsMode? = nil, extra: [String: String] = [:]
    ) throws -> [String: String] {
        let c = try context(for: bottle)
        if (graphics ?? bottle.settings.graphics) == .d3dmetal {
            guard c.engine != nil else {
                throw ProcessError("D3DMetal only works in a game bottle. Choose another graphics layer for “\(bottle.name)”.")
            }
            guard d3dmetal?.isUsable == true else {
                throw ProcessError("“\(bottle.name)” is set to draw with D3DMetal, but no copy of Apple’s Game Porting Toolkit has been added. Add it in \(AppInfo.name) › Settings, or choose another graphics layer.")
            }
        }
        return WineEnvironment.forBottle(
            prefix: bottle.prefix, settings: bottle.settings, runtime: c.runtime, engine: c.engine,
            graphics: graphics, extra: extra, inherited: inheritedEnvironment, d3dmetal: d3dmetal)
    }

    // MARK: Creating and settings

    /// Runs wineboot to build the prefix, then writes the Windows version and display setting.
    /// Returns the bottle with its `applied` state updated (the caller saves it).
    public func initialise(_ bottle: Bottle, progress: Progress? = nil, output: Output? = nil) async throws -> Bottle {
        progress?(0.05, "Preparing the bottle folder")
        try FileManager.default.createDirectory(at: bottle.prefix, withIntermediateDirectories: true)

        progress?(0.1, "Setting up Windows files (this can take a minute)")
        let boot = try await run(bottle, ["wineboot", "--init"], timeout: 600, output: output)
        guard boot.succeeded else {
            throw ProcessError(boot.timedOut
                ? "Setting up the bottle took too long and was stopped."
                : "Wine could not set up the bottle (exit code \(boot.status)).")
        }
        // wineboot returns before everything is written; wait for the server to settle.
        progress?(0.7, "Finishing setup")
        _ = try? await runServer(bottle, ["-w"], timeout: 120)
        guard bottle.isInitialised else { throw ProcessError("Wine finished, but the bottle’s files are missing.") }

        progress?(0.8, "Setting the Windows version to \(bottle.settings.windowsVersion.displayName)")
        let updated = try await applyRegistrySettings(bottle, force: true, output: output)
        progress?(1.0, "Bottle is ready")
        return updated
    }

    /// Writes the Windows version and Retina setting into the prefix when they have changed.
    public func applyRegistrySettings(_ bottle: Bottle, force: Bool = false, output: Output? = nil) async throws -> Bottle {
        var updated = bottle
        let s = bottle.settings
        if force || s.applied.windowsVersion != s.windowsVersion {
            let r = try await run(bottle, ["winecfg", "-v", s.windowsVersion.wineName], timeout: 120, output: output)
            guard r.succeeded else { throw ProcessError("Could not set the Windows version (exit code \(r.status)).") }
            updated.settings.applied.windowsVersion = s.windowsVersion
        }
        if force || s.applied.retina != s.retinaMode {
            let r = try await run(bottle, [
                "reg", "add", #"HKCU\Software\Wine\Mac Driver"#, "/v", "RetinaMode",
                "/t", "REG_SZ", "/d", s.retinaMode ? "y" : "n", "/f",
            ], timeout: 60, output: output)
            guard r.succeeded else { throw ProcessError("Could not change the high-resolution setting.") }
            updated.settings.applied.retina = s.retinaMode
        }
        return updated
    }

    /// Reads one registry value from the bottle (used by the self-test and the settings view).
    public func registryValue(_ bottle: Bottle, key: String, value: String) async -> String? {
        guard let r = try? await run(bottle, ["reg", "query", key, "/v", value], timeout: 60), r.succeeded
        else { return nil }
        for line in r.stdout.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if parts.count >= 3, parts[0].caseInsensitiveCompare(value) == .orderedSame {
                return parts[2...].joined(separator: " ")
            }
        }
        return nil
    }

    // MARK: Running

    /// Runs `wine <arguments>` in the bottle to completion.
    public func run(
        _ bottle: Bottle, _ arguments: [String], workingDirectory: URL? = nil,
        timeout: TimeInterval = 120, graphics: GraphicsMode? = nil, extraEnvironment: [String: String] = [:],
        output: Output? = nil
    ) async throws -> ProcessResult {
        try await ProcessRunner.runAsync(
            try context(for: bottle).runtime.wine, arguments,
            environment: try environment(for: bottle, graphics: graphics, extra: extraEnvironment),
            workingDirectory: workingDirectory ?? defaultDirectory(bottle), timeout: timeout, onOutput: output)
    }

    /// drive_c once it exists; the bottle folder before wineboot has made it.
    func defaultDirectory(_ bottle: Bottle) -> URL {
        FileManager.default.fileExists(atPath: bottle.driveC.path) ? bottle.driveC : bottle.prefix
    }

    func runServer(_ bottle: Bottle, _ arguments: [String], timeout: TimeInterval) async throws -> ProcessResult {
        try await ProcessRunner.runAsync(
            try context(for: bottle).runtime.wineserver, arguments,
            environment: try environment(for: bottle), timeout: timeout)
    }

    /// The command line for starting a file, chosen by its kind.
    public func launchArguments(for file: URL, arguments: [String] = []) -> [String] {
        switch LaunchKind(fileExtension: file.pathExtension) {
        case .installerPackage:
            return ["msiexec", "/i", WinePath.windowsPath(forUnix: file.path)] + arguments
        case .batch:
            return ["cmd", "/c", WinePath.windowsPath(forUnix: file.path)] + arguments
        case .shortcut:
            return ["start", "/wait", "/unix", file.path] + arguments
        case .executable, .none:
            return [file.path] + arguments
        }
    }

    /// Starts a program and returns at once; the process reports its output live.
    public func start(
        _ bottle: Bottle, arguments: [String], workingDirectory: URL? = nil,
        graphics: GraphicsMode? = nil, extraEnvironment: [String: String] = [:], output: Output? = nil
    ) throws -> RunningProcess {
        let p = RunningProcess(
            executable: try context(for: bottle).runtime.wine, arguments: arguments,
            environment: try environment(for: bottle, graphics: graphics, extra: extraEnvironment),
            workingDirectory: workingDirectory ?? defaultDirectory(bottle), onOutput: output)
        try p.start()
        return p
    }

    /// The saved choices for a program file in this bottle, if it has any.
    public func options(for file: URL, in bottle: Bottle) -> ProgramOptions? {
        bottle.settings.programOptions[ProgramOptions.key(forFile: file, in: bottle.prefix)]
    }

    /// Why a file cannot be a Windows program or installer, judged by its first bytes; nil when it looks right.
    /// Catches a failed download saved under an installer's name, which Wine only answers with a bare error code.
    public static func problem(withFile file: URL) -> String? {
        let kind = LaunchKind(fileExtension: file.pathExtension)
        guard kind == .executable || kind == .installerPackage else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = [UInt8]((try? handle.read(upToCount: 512)) ?? Data())
        let name = file.lastPathComponent
        if head.isEmpty { return "“\(name)” is empty. Download it again." }
        let looksRight: Bool
        switch kind {
        case .installerPackage: looksRight = head.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
        default: looksRight = head.starts(with: [0x4D, 0x5A]) // "MZ"
        }
        if looksRight { return nil }
        let text = String(decoding: head, as: UTF8.self).lowercased()
        if text.contains("<html") || text.contains("<!doctype") || text.contains("<head") || text.contains("<script") {
            return "“\(name)” is a web page saved under an installer’s name, not a Windows installer. "
                + "The download did not go through; get the file again from the maker’s website in your browser."
        }
        return "“\(name)” is not a Windows \(kind == .installerPackage ? "installer package" : "program"). "
            + "The download may be incomplete; get the file again."
    }

    public func start(_ bottle: Bottle, file: URL, arguments: [String] = [], output: Output? = nil) throws -> RunningProcess {
        if let problem = Self.problem(withFile: file) { throw ProcessError(problem) }
        let wd = file.deletingLastPathComponent()
        let saved = options(for: file, in: bottle)
        let extra = saved.map { Self.splitWindowsArguments($0.arguments) } ?? []
        return try start(bottle, arguments: launchArguments(for: file, arguments: arguments + extra),
                         workingDirectory: FileManager.default.fileExists(atPath: wd.path) ? wd : nil,
                         graphics: saved?.graphics, extraEnvironment: saved?.environment ?? [:],
                         output: output)
    }

    /// Starts an installed program from its shortcut details, falling back to the shortcut itself.
    public func start(_ bottle: Bottle, program: InstalledProgram, output: Output? = nil) throws -> RunningProcess {
        if let target = program.target, FileManager.default.fileExists(atPath: target.path),
           LaunchKind(fileExtension: target.pathExtension) == .executable {
            let saved = options(for: target, in: bottle)
            let args = (program.arguments.map(Self.splitWindowsArguments) ?? [])
                + (saved.map { Self.splitWindowsArguments($0.arguments) } ?? [])
            let wd = program.workingDirectory ?? target.deletingLastPathComponent()
            return try start(bottle, arguments: [target.path] + args, workingDirectory: wd,
                             graphics: saved?.graphics, extraEnvironment: saved?.environment ?? [:],
                             output: output)
        }
        return try start(bottle, arguments: launchArguments(for: program.shortcut), output: output)
    }

    public func start(_ bottle: Bottle, tool: BottleTool, output: Output? = nil) throws -> RunningProcess {
        try start(bottle, arguments: tool.wineArguments, output: output)
    }

    /// Stops one started program: asks it to quit, then forces it.
    public func stop(_ process: RunningProcess, in bottle: Bottle) async {
        process.terminate()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { _ = process.wait(timeout: 10); c.resume() }
        }
    }

    /// Stops every Windows program in the bottle and waits for Wine to finish writing.
    public func stopAll(_ bottle: Bottle) async {
        _ = try? await runServer(bottle, ["-k"], timeout: 30)
        _ = try? await runServer(bottle, ["-w"], timeout: 30)
    }

    public func windowsProcesses(_ bottle: Bottle) async -> [WindowsProcess] {
        guard let r = try? await run(bottle, ["tasklist", "/fo", "csv", "/nh"], timeout: 30), r.succeeded
        else { return [] }
        return WindowsProcess.parseTasklistCSV(r.stdout)
    }

    public func endProcess(_ bottle: Bottle, pid: Int) async -> Bool {
        let r = try? await run(bottle, ["taskkill", "/pid", String(pid), "/f"], timeout: 30)
        return r?.succeeded ?? false
    }

    /// Splits a Windows command line on spaces, keeping quoted parts together.
    public static func splitWindowsArguments(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var hasToken = false
        for ch in line {
            // A null can never be part of a program argument.
            if ch == "\u{0}" { continue }
            if ch == "\"" { inQuotes.toggle(); hasToken = true; continue }
            if ch == " " && !inQuotes {
                if hasToken { result.append(current); current = ""; hasToken = false }
                continue
            }
            current.append(ch)
            hasToken = true
        }
        if hasToken { result.append(current) }
        return result
    }
}
