import AppKit
import DecanterCore
import Foundation
import Observation
import UniformTypeIdentifiers

/// One line in the log console.
struct LogEntry: Identifiable, Hashable {
    let id: Int
    let date: Date
    let source: String
    let stream: DecanterCore.OutputStream
    let text: String
}

/// A program started from the app, shown under "Running".
@MainActor @Observable
final class RunSession: Identifiable {
    let id = UUID()
    let bottleID: UUID
    let title: String
    let startDate = Date()
    let process: RunningProcess
    var isRunning = true
    var exitCode: Int32?
    /// Set when the person stopped it, so the non-zero exit that follows is not shown as a problem.
    var stopRequested = false

    /// Ended by itself with a non-zero code. Many programs do that on a normal quit too, so this only
    /// offers the log; it does not claim a crash.
    var endedWithCode: Bool { !isRunning && !stopRequested && (exitCode ?? 0) != 0 }

    init(bottleID: UUID, title: String, process: RunningProcess) {
        self.bottleID = bottleID
        self.title = title
        self.process = process
    }
}

/// Progress of an engine download.
struct EngineInstallState: Equatable {
    var fraction: Double
    var message: String
    var failed: String?
}

/// The program whose launch options are being edited.
struct LaunchOptionsTarget: Identifiable, Equatable {
    var bottleID: UUID
    var programName: String
    var key: String
    var id: String { "\(bottleID.uuidString)/\(key)" }
}

/// What the Epic Games screen shows.
struct EpicState {
    var isSetUp = false
    var account: String?
    var games: [EpicGame] = []
    var installed: [String: EpicInstalledGame] = [:]
    var downloads: [String: EpicDownloadState] = [:]
    /// What is being waited for, e.g. "Reading your library…".
    var working: String?
    var message: String?
}

/// The bottle the Epic Games screen was opened from.
struct EpicTarget: Identifiable, Equatable {
    var bottleID: UUID
    var id: UUID { bottleID }
}

/// Progress of the bottle being created.
struct CreationState: Equatable {
    var name: String
    var fraction: Double
    var message: String
    var failed: String?
}

enum DetailTab: String, CaseIterable, Identifiable {
    case programs = "Programs"
    case settings = "Settings"
    var id: String { rawValue }
}

/// Something worth reading that is not an error, e.g. tips for a launcher being installed.
struct Notice: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let dataRoot: URL
    let store: BottleStore
    /// In screenshot mode nothing starts Wine and nothing is written.
    var screenshotMode = false

    var preferences: Preferences
    /// Any usable Wine: the one chosen in Settings, or the gaming engine's when that is all there is.
    var runtime: WineRuntime?
    /// The Wine chosen in Settings, used by standard bottles.
    var classicRuntime: WineRuntime?
    let engineStore = EngineStore()
    var gamingEngine: Engine?
    var engineInstall: EngineInstallState?
    var launchOptions: LaunchOptionsTarget?
    var epic = EpicState()
    var epicTarget: EpicTarget?
    var graphicsResults: [UUID: String] = [:]
    var runtimeVersion: String?
    var runtimeArchitecture: String?

    var bottles: [Bottle] = []
    var selectedBottleID: UUID?
    var detailTab: DetailTab = .programs
    var programs: [UUID: [InstalledProgram]] = [:]
    /// Games found in each bottle's stores (Steam, Epic). Programs the person added are kept in the bottle's settings.
    var storeGames: [UUID: [LibraryGame]] = [:]
    /// Cover art that has been loaded, by `LibraryGame.id`.
    var covers: [String: NSImage] = [:]
    @ObservationIgnored var coverAttempts: Set<String> = []
    /// `--screenshot … --fetch-covers`: lets a screenshot fetch real covers, for checking that path.
    var screenshotFetchesCovers = false
    var sessions: [RunSession] = []
    var busy: [UUID: String] = [:]

    var log: [LogEntry] = []
    /// The log is for finding out what went wrong; it stays out of the way until asked for.
    var showLog = false
    private var nextLogID = 0

    var showNewBottle = false
    var creation: CreationState?
    var renaming: Bottle?
    var renameText = ""
    var deleting: Bottle?
    var errorMessage: String?
    /// The person's own copy of Apple's D3DMetal, once added in Settings.
    var d3dmetal: D3DMetalCopy?
    var d3dmetalAdding = false
    var d3dmetalProblem: String?
    var notice: Notice?

    init() {
        dataRoot = AppInfo.defaultDataRoot()
        store = BottleStore(dataRoot: dataRoot)
        preferences = Preferences.load(dataRoot: dataRoot)
    }

    var selectedBottle: Bottle? {
        bottles.first { $0.id == selectedBottleID }
    }

    var controller: WineController? {
        runtime == nil ? nil : WineController(runtime: classicRuntime, engines: engineStore)
    }

    /// The engine a bottle was made with, when it is installed.
    func engine(for id: UUID) -> Engine? {
        guard let engineID = bottle(id)?.settings.engineID else { return nil }
        return engineStore.engine(id: engineID)
    }

    func start() {
        d3dmetal = D3DMetalStore(dataRoot: dataRoot).current
        reloadRuntime()
        reloadBottles()
        if selectedBottleID == nil { selectedBottleID = bottles.first?.id }
        if let gamingEngine {
            addLog("\(AppInfo.name)", .info, "\(gamingEngine.name) is installed")
        }
        if let runtime {
            addLog("\(AppInfo.name)", .info, "Using Wine \(runtimeVersion.map(WineRuntime.shortVersion) ?? "(unknown version)") at \(runtime.root.path)")
        } else {
            addLog("\(AppInfo.name)", .info, "No Wine runtime found. Choose one in Settings.")
        }
    }

    // MARK: Runtime

    func reloadRuntime() {
        let locator = RuntimeLocator(chosenFolder: preferences.wineRoot.map { URL(fileURLWithPath: $0) })
        classicRuntime = locator.locate()
        gamingEngine = engineStore.engine(id: EngineCatalog.gaming.id)
        runtime = classicRuntime ?? gamingEngine?.runtime
        runtimeVersion = runtime?.version()
        runtimeArchitecture = runtime?.architecture()
    }

    func chooseRuntimeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose a Wine folder: the one that contains bin/wine and bin/wineserver."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard WineRuntime.isRuntime(url) else {
            errorMessage = "“\(url.lastPathComponent)” doesn’t look like a Wine folder. It needs bin/wine and bin/wineserver inside it."
            return
        }
        setRuntimeFolder(url.path)
    }

    func setRuntimeFolder(_ path: String?) {
        preferences.wineRoot = path
        do { try preferences.save(dataRoot: dataRoot) } catch { errorMessage = error.localizedDescription }
        reloadRuntime()
        addLog(AppInfo.name, .info, runtime.map { "Wine runtime is now \($0.root.path)" } ?? "No Wine runtime found.")
    }

    // MARK: Engines

    /// Downloads and installs the gaming engine, checking every part's checksum.
    func installGamingEngine() {
        guard engineInstall == nil || engineInstall?.failed != nil, !screenshotMode else { return }
        let descriptor = EngineCatalog.gaming
        engineInstall = EngineInstallState(fraction: 0, message: "Starting")
        addLog(descriptor.name, .info, "Downloading about \(descriptor.downloadSize / 1_048_576) MB")
        let store = engineStore
        Task {
            do {
                _ = try await EngineInstaller().install(descriptor, into: store) { fraction, message in
                    Task { @MainActor in
                        guard self.engineInstall != nil, self.engineInstall?.failed == nil else { return }
                        self.engineInstall = EngineInstallState(fraction: fraction, message: message)
                    }
                }
                engineInstall = nil
                reloadRuntime()
                addLog(descriptor.name, .info, "Installed and checked")
            } catch {
                engineInstall = EngineInstallState(fraction: 0, message: "", failed: error.localizedDescription)
                addLog(descriptor.name, .stderr, error.localizedDescription)
            }
        }
    }

    /// Draws a Direct3D 11 test picture in the bottle and reports which graphics layer answered.
    func testGraphics(_ id: UUID) {
        guard let b = bottle(id), let controller, !screenshotMode, busy[id] == nil else { return }
        busy[id] = "Testing graphics…"
        graphicsResults[id] = nil
        Task {
            do {
                let report = try await GraphicsProbe.run(controller: controller, bottle: b)
                graphicsResults[id] = report.passed
                    ? "Passed: \(report.summary)."
                    : "Did not pass: \(report.summary)."
                addLog(b.name, report.passed ? .info : .stderr, "Graphics test: \(report.summary)")
            } catch {
                graphicsResults[id] = "Could not run the test: \(error.localizedDescription)"
                addLog(b.name, .stderr, error.localizedDescription)
            }
            busy[id] = nil
        }
    }

    // MARK: Game add-ons

    /// True when Microsoft's files for the add-on are in the bottle and in use.
    func isInstalled(_ addOn: GameAddOn, in id: UUID) -> Bool {
        guard let b = bottle(id) else { return false }
        return AddOnInstaller.isInstalled(addOn, in: b)
    }

    /// Downloads the add-on from Microsoft, checks it and installs it silently.
    func installAddOn(_ addOn: GameAddOn, in id: UUID) {
        guard let b = bottle(id), let controller, !screenshotMode, busy[id] == nil else { return }
        busy[id] = "Installing \(addOn.title)…"
        let installer = AddOnInstaller(
            controller: controller, downloads: dataRoot.appendingPathComponent("Downloads/AddOns", isDirectory: true))
        Task {
            do {
                _ = try await installer.install(addOn, in: b, progress: { [weak self] text in
                    Task { @MainActor in if self?.busy[id] != nil { self?.busy[id] = text } }
                }, output: logger(addOn.title))
                // Merged into the current settings, in case something else changed meanwhile.
                update(id) {
                    $0.addOns = AddOnInstaller.record(addOn, in: $0.addOns)
                    $0.dllOverrides = AddOnInstaller.preferNative(addOn.nativeDLLs, in: $0.dllOverrides)
                }
                addLog(addOn.title, .info, "Installed in “\(b.name)”")
            } catch {
                errorMessage = error.localizedDescription
                addLog(addOn.title, .stderr, error.localizedDescription)
            }
            busy[id] = nil
        }
    }

    // MARK: Recipes

    /// Applies a launcher's known settings, downloads its installer from the vendor and starts it.
    func setUp(_ recipe: Recipe, in id: UUID) {
        guard let b = bottle(id), let controller, !screenshotMode, busy[id] == nil else { return }
        busy[id] = "Setting up \(recipe.title)…"
        let runner = RecipeRunner(
            controller: controller, downloads: dataRoot.appendingPathComponent("Downloads", isDirectory: true))
        Task {
            do {
                let prepared = try await runner.prepare(recipe, bottle: b, output: logger(recipe.title))
                try store.save(prepared)
                replace(prepared)
                addLog(recipe.title, .info, "Settings applied to “\(prepared.name)”")
                for note in recipe.notes { addLog(recipe.title, .info, "Note: \(note)") }
                if !recipe.notes.isEmpty {
                    notice = Notice(title: "Installing \(recipe.title)", message: recipe.notes.joined(separator: "\n\n"))
                }
                busy[id] = "Downloading \(recipe.title)…"
                let installer = try await runner.downloadInstaller(recipe)
                busy[id] = nil
                if let installer {
                    addLog(recipe.title, .info, "Downloaded the installer from \(recipe.installerURL?.host ?? "the vendor")")
                    run(file: installer, arguments: recipe.installerArguments, in: id)
                }
            } catch {
                busy[id] = nil
                errorMessage = error.localizedDescription
                addLog(recipe.title, .stderr, error.localizedDescription)
            }
        }
    }

    // MARK: Launch options

    func optionsKey(for program: InstalledProgram, in id: UUID) -> String? {
        guard let b = bottle(id) else { return nil }
        return ProgramOptions.key(forFile: program.target ?? program.shortcut, in: b.prefix)
    }

    func options(for program: InstalledProgram, in id: UUID) -> ProgramOptions {
        guard let key = optionsKey(for: program, in: id) else { return ProgramOptions() }
        return bottle(id)?.settings.programOptions[key] ?? ProgramOptions()
    }

    func editLaunchOptions(_ program: InstalledProgram, in id: UUID) {
        guard let key = optionsKey(for: program, in: id) else { return }
        launchOptions = LaunchOptionsTarget(bottleID: id, programName: program.name, key: key)
    }

    func saveLaunchOptions(_ options: ProgramOptions, for target: LaunchOptionsTarget) {
        update(target.bottleID) { s in
            if options.isEmpty { s.programOptions[target.key] = nil } else { s.programOptions[target.key] = options }
        }
    }

    // MARK: Bottles

    func reloadBottles() {
        bottles = store.list()
        if let id = selectedBottleID, !bottles.contains(where: { $0.id == id }) {
            selectedBottleID = bottles.first?.id
        }
        for b in bottles where programs[b.id] == nil { refreshPrograms(b.id) }
    }

    func bottle(_ id: UUID) -> Bottle? { bottles.first { $0.id == id } }

    private func replace(_ bottle: Bottle) {
        if let i = bottles.firstIndex(where: { $0.id == bottle.id }) { bottles[i] = bottle }
        bottles.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Changes a bottle's settings and saves them straight away.
    func update(_ id: UUID, _ change: (inout BottleSettings) -> Void) {
        guard var b = bottle(id) else { return }
        change(&b.settings)
        replace(b)
        guard !screenshotMode else { return }
        do { try store.save(b) } catch { errorMessage = "Could not save settings: \(error.localizedDescription)" }
    }

    func beginNewBottle() {
        // With no Wine at all, the sheet still opens: a games bottle can download its own engine.
        creation = nil
        showNewBottle = true
    }

    func createBottle(name: String, version: WindowsVersion, gaming: Bool = false) async -> Bool {
        guard let controller else { return false }
        if gaming && gamingEngine == nil {
            creation = CreationState(name: name, fraction: 0, message: "", failed: "Install the gaming engine first.")
            return false
        }
        // Without a separate Wine, everyday bottles run on the downloaded engine too.
        let everydayOnEngine = !gaming && classicRuntime == nil
        if everydayOnEngine && gamingEngine == nil {
            creation = CreationState(name: name, fraction: 0, message: "",
                                     failed: "Download Wine first (the button on \(AppInfo.name)’s first screen, or Settings › Gaming Engine).")
            return false
        }
        creation = CreationState(name: name, fraction: 0, message: "Starting")
        let source = "New bottle “\(name)”"
        var bottle: Bottle
        do {
            bottle = try store.create(name: name, windowsVersion: version)
            if gaming || everydayOnEngine, let engine = gamingEngine {
                bottle.settings.engineID = engine.id
                bottle.settings.graphics = engine.supports(.dxmt) ? .dxmt : .wineDefault
                bottle.settings.everyday = everydayOnEngine
                try store.save(bottle)
            }
        } catch {
            creation?.failed = error.localizedDescription
            return false
        }
        bottles.append(bottle)
        replace(bottle)
        selectedBottleID = bottle.id
        busy[bottle.id] = "Setting up…"
        addLog(source, .info, "Creating \(bottle.url.path)")
        do {
            bottle = try await controller.initialise(
                bottle,
                progress: { [weak self] fraction, message in
                    Task { @MainActor in
                        self?.creation?.fraction = fraction
                        self?.creation?.message = message
                        self?.addLog(source, .info, message)
                    }
                },
                output: logger(source))
            try store.save(bottle)
            replace(bottle)
            busy[bottle.id] = nil
            refreshPrograms(bottle.id)
            addLog(source, .info, "Ready")
            creation = nil
            return true
        } catch {
            // Don't leave a half-made bottle behind; it would block the same name on retry.
            await controller.stopAll(bottle)
            try? store.delete(bottle)
            bottles.removeAll { $0.id == bottle.id }
            if selectedBottleID == bottle.id { selectedBottleID = bottles.first?.id }
            busy[bottle.id] = nil
            creation?.failed = error.localizedDescription
            addLog(source, .stderr, "\(error.localizedDescription) The unfinished bottle was removed.")
            return false
        }
    }

    func beginRename(_ bottle: Bottle) {
        renameText = bottle.name
        renaming = bottle
    }

    func commitRename() async {
        guard let b = renaming, let current = bottle(b.id) else { return }
        renaming = nil
        let newName = renameText
        guard newName.trimmingCharacters(in: .whitespaces) != current.name else { return }
        busy[b.id] = "Renaming…"
        if let controller { await controller.stopAll(current) }
        do {
            let renamed = try store.rename(current, to: newName)
            replace(renamed)
            refreshPrograms(renamed.id)
        } catch {
            errorMessage = error.localizedDescription
        }
        busy[b.id] = nil
    }

    func duplicate(_ b: Bottle) async {
        busy[b.id] = "Duplicating…"
        if let controller { await controller.stopAll(b) }
        let original = b
        let store = self.store
        do {
            let copy = try await Task.detached { try store.duplicate(original) }.value
            bottles.append(copy)
            replace(copy)
            selectedBottleID = copy.id
            refreshPrograms(copy.id)
            addLog(copy.name, .info, "Duplicated from “\(b.name)”")
        } catch {
            errorMessage = "Could not duplicate: \(error.localizedDescription)"
        }
        busy[b.id] = nil
    }

    func delete(_ b: Bottle) async {
        deleting = nil
        busy[b.id] = "Deleting…"
        for s in sessions where s.bottleID == b.id && s.isRunning { s.process.terminate() }
        if let controller { await controller.stopAll(b) }
        do {
            try store.delete(b, toTrash: true)
            bottles.removeAll { $0.id == b.id }
            programs[b.id] = nil
            if selectedBottleID == b.id { selectedBottleID = bottles.first?.id }
            addLog(b.name, .info, "Moved to the Trash")
        } catch {
            errorMessage = "Could not delete: \(error.localizedDescription)"
        }
        busy[b.id] = nil
    }

    // MARK: Programs

    /// Set in screenshot mode when sample programs are shown, so a scan does not replace them.
    var refreshProgramsDisabled = false

    func refreshPrograms(_ id: UUID) {
        guard !refreshProgramsDisabled, let b = bottle(id) else { return }
        let prefix = b.prefix
        Task.detached(priority: .userInitiated) {
            let found = ShortcutScanner.scan(prefix: prefix)
            await MainActor.run { [weak self] in
                guard let self, !self.refreshProgramsDisabled else { return }
                self.programs[id] = found
            }
        }
        refreshLibrary(id)
    }

    func togglePin(_ program: InstalledProgram, in id: UUID) {
        update(id) { s in
            if let i = s.pinnedPrograms.firstIndex(of: program.id) { s.pinnedPrograms.remove(at: i) }
            else { s.pinnedPrograms.append(program.id) }
        }
    }

    func dismiss(_ session: RunSession) {
        sessions.removeAll { $0.id == session.id }
    }

    /// True for a bottle made for games, i.e. one that runs on the gaming engine.
    func isGaming(_ id: UUID) -> Bool {
        guard let s = bottle(id)?.settings else { return false }
        return s.engineID != nil && !s.everyday
    }

    /// True when a launcher's program is already in the bottle.
    func isInstalled(_ recipe: Recipe, in id: UUID) -> Bool {
        guard let b = bottle(id), let path = recipe.program?.path else { return false }
        return FileManager.default.fileExists(atPath: b.url.appendingPathComponent(path).path)
    }

    func sessions(for id: UUID) -> [RunSession] {
        sessions.filter { $0.bottleID == id }
    }

    func runningCount(_ id: UUID) -> Int {
        sessions.filter { $0.bottleID == id && $0.isRunning }.count
    }

    /// Writes changed registry settings, then starts the process and follows it.
    /// `logArguments` is off for programs whose arguments carry a sign-in token.
    func launch(_ id: UUID, title: String, logArguments: Bool = true, _ make: @escaping (WineController, Bottle, @escaping WineController.Output) throws -> RunningProcess) async {
        guard !screenshotMode else { return }
        guard let controller else {
            errorMessage = "No Wine runtime is set up. Choose one in Settings."
            return
        }
        guard var b = bottle(id) else { return }
        if b.settings.needsRegistryUpdate {
            busy[id] = "Applying settings…"
            do {
                b = try await controller.applyRegistrySettings(b, output: logger(b.name))
                try store.save(b)
                replace(b)
                addLog(b.name, .info, "Applied settings: \(b.settings.windowsVersion.displayName), high resolution \(b.settings.retinaMode ? "on" : "off")")
            } catch {
                addLog(b.name, .stderr, error.localizedDescription)
            }
            busy[id] = nil
        }
        do {
            let process = try make(controller, b, logger(title))
            let session = RunSession(bottleID: id, title: title, process: process)
            sessions.removeAll { $0.bottleID == id && $0.title == title && !$0.isRunning }
            sessions.insert(session, at: 0)
            addLog(title, .info, logArguments
                ? "Started in “\(b.name)” (\(process.arguments.joined(separator: " ")))" : "Started in “\(b.name)”")
            let code = await process.waitAsync()
            session.isRunning = false
            session.exitCode = code
            addLog(title, .info, "Finished with exit code \(code)")
            refreshPrograms(id)
            // A clean finish tidies itself away; one that failed stays until dismissed, with a way to the log.
            guard !session.endedWithCode else { return }
            try? await Task.sleep(for: .seconds(8))
            sessions.removeAll { $0.id == session.id }
        } catch {
            errorMessage = error.localizedDescription
            addLog(title, .stderr, error.localizedDescription)
        }
    }

    func run(file: URL, arguments: [String] = [], in id: UUID) {
        guard LaunchKind(fileExtension: file.pathExtension) != nil else {
            errorMessage = "“\(file.lastPathComponent)” isn’t a Windows program or installer (.exe or .msi)."
            return
        }
        Task {
            await launch(id, title: file.lastPathComponent) { c, b, out in
                try c.start(b, file: file, arguments: arguments, output: out)
            }
        }
    }

    func run(program: InstalledProgram, in id: UUID) {
        Task { await launch(id, title: program.name) { c, b, out in try c.start(b, program: program, output: out) } }
    }

    func run(tool: BottleTool, in id: UUID) {
        Task { await launch(id, title: tool.title) { c, b, out in try c.start(b, tool: tool, output: out) } }
    }

    func stop(_ session: RunSession) {
        session.stopRequested = true
        session.process.terminate()
        addLog(session.title, .info, "Stopping…")
    }

    func stopAll(_ id: UUID) {
        guard let b = bottle(id), let controller else { return }
        busy[id] = "Quitting programs…"
        for s in sessions where s.bottleID == id && s.isRunning { s.stopRequested = true }
        addLog(b.name, .info, "Quitting all programs")
        Task {
            await controller.stopAll(b)
            busy[id] = nil
            addLog(b.name, .info, "All programs have quit")
        }
    }

    func openDriveC(_ id: UUID) {
        guard let b = bottle(id) else { return }
        NSWorkspace.shared.open(b.driveC)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func pickAndRun(in id: UUID? = nil) {
        guard let id = id ?? selectedBottleID else {
            errorMessage = "Create or select a bottle first."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = LaunchKind.pickableExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Run"
        panel.message = "Choose a Windows program or installer to run in “\(bottle(id)?.name ?? "")”."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run(file: url, in: id)
    }

    // MARK: Log

    func logger(_ source: String) -> WineController.Output {
        { [weak self] stream, line in
            Task { @MainActor in self?.addLog(source, stream, line) }
        }
    }

    func addLog(_ source: String, _ stream: DecanterCore.OutputStream, _ text: String) {
        nextLogID += 1
        log.append(LogEntry(id: nextLogID, date: Date(), source: source, stream: stream, text: text))
        if log.count > 5000 { log.removeFirst(log.count - 5000) }
    }

    func clearLog() { log.removeAll() }

    var logText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return log.map { "\(f.string(from: $0.date)) [\($0.source)] \($0.text)" }.joined(separator: "\n")
    }
}
