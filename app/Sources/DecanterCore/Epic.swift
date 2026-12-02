import Foundation

/// A Windows game in the signed-in Epic account's library.
public struct EpicGame: Sendable, Hashable, Identifiable, Codable {
    /// Epic's own identifier, e.g. `9d2d0eb64d5c44529cece33fe2a46482`.
    public var appName: String
    public var title: String
    public var developer: String
    /// Box art on Epic's servers, from the game's catalog entry.
    public var cover: URL?
    public var id: String { appName }

    public init(appName: String, title: String, developer: String, cover: URL? = nil) {
        self.appName = appName
        self.title = title
        self.developer = developer
        self.cover = cover
    }

    /// The tall box art when the catalog has it, then any other picture it lists.
    public static func cover(from keyImages: [[String: Any]]) -> URL? {
        func image(_ type: String) -> URL? {
            keyImages.first { ($0["type"] as? String) == type }.flatMap { ($0["url"] as? String).flatMap(URL.init(string:)) }
        }
        let url = image("DieselGameBoxTall") ?? image("DieselGameBox") ?? image("Thumbnail")
            ?? keyImages.lazy.compactMap { ($0["url"] as? String).flatMap(URL.init(string:)) }.first
        return url?.scheme == "https" ? url : nil
    }

    /// Arguments the game is known to need under Wine.
    public var neededArguments: [String] {
        // GTA V's anti-cheat needs a Windows kernel driver and stops the game from starting.
        // Without it story mode runs; GTA Online does not.
        title.localizedCaseInsensitiveContains("Grand Theft Auto V") ? ["-nobattleye"] : []
    }

    /// A launcher the game opens by itself and cannot run without.
    public var companion: RecipeProgram? {
        developer.localizedCaseInsensitiveContains("Rockstar") ? Recipe.rockstar.program : nil
    }
}

/// A game whose files are on this Mac.
public struct EpicInstalledGame: Sendable, Hashable {
    public var appName: String
    public var title: String
    public var installPath: String
    public var executable: String
    public var version: String
    public var installSize: Int64
}

public struct EpicStatus: Sendable, Equatable {
    /// The account's display name, or nil when nobody is signed in.
    public var account: String?
    public var gamesAvailable: Int
    public var signedIn: Bool { account != nil }
}

public struct EpicSize: Sendable, Equatable {
    public var download: Int64
    public var disk: Int64
    public var version: String
}

/// What to start, as worked out by the Epic client. The arguments hold a one-time sign-in
/// token for the game, so they are never written to a log.
public struct EpicLaunch: Sendable, Equatable {
    public var executable: URL
    public var arguments: [String]
    public var workingDirectory: URL
    public var environment: [String: String]
}

public struct EpicProgress: Sendable, Equatable {
    /// 0 to 1.
    public var fraction: Double
    /// Time left as the client prints it, e.g. "01:12:14".
    public var timeLeft: String?
    /// e.g. "18.8 MiB/s".
    public var speed: String?
}

public enum EpicDownloadState: Sendable, Equatable {
    case none
    case running(EpicProgress)
    case finished
    /// Not running and not finished; the text is the last thing the client said. It can be resumed.
    case stopped(String)
}

/// Talks to Epic through Legendary, an open-source Epic Games client (GPL-3.0) that Decanter
/// downloads and runs as a separate program. Epic's own launcher is reported not to install
/// games under Wine; Legendary downloads the Windows files directly on the Mac.
public struct EpicClient: Sendable {
    public static let version = "0.21.1"
    public static let signInURL = URL(string: "https://legendary.gl/epiclogin")!
    public static let projectURL = URL(string: "https://github.com/derrod/legendary")!

    #if arch(arm64)
    static let downloadURL = URL(string: "https://github.com/derrod/legendary/releases/download/0.21.1/legendary_macOS_arm64")!
    static let sha256 = "d87978321dba9cb731fab40c72f0a30bed55baca8b5341ab21024c5733cd837e"
    #else
    static let downloadURL = URL(string: "https://github.com/derrod/legendary/releases/download/0.21.1/legendary_macOS_x64")!
    static let sha256 = "3dfab50277284b5bb0104f8710e4ff1d9ff00c992e44f5843fd0c977c5cc99c4"
    #endif

    /// `<data folder>/Epic`: the client, its settings and sign-in token, and download logs.
    public var folder: URL

    public init(dataRoot: URL = AppInfo.defaultDataRoot()) {
        folder = dataRoot.appendingPathComponent("Epic", isDirectory: true)
    }

    public var binary: URL { folder.appendingPathComponent("legendary") }
    public var config: URL { folder.appendingPathComponent("config", isDirectory: true) }
    public var downloads: URL { folder.appendingPathComponent("downloads", isDirectory: true) }
    public var isSetUp: Bool { FileManager.default.isExecutableFile(atPath: binary.path) }

    public func logFile(_ appName: String) -> URL { downloads.appendingPathComponent(Self.safe(appName) + ".log") }
    func pidFile(_ appName: String) -> URL { downloads.appendingPathComponent(Self.safe(appName) + ".pid") }
    func pathFile(_ appName: String) -> URL { downloads.appendingPathComponent(Self.safe(appName) + ".path") }

    /// The folder a download was started into, so that resuming it carries on in the same place.
    public func recordedBasePath(_ appName: String) -> URL? {
        guard let text = try? String(contentsOf: pathFile(appName), encoding: .utf8) else { return nil }
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty || !FileManager.default.fileExists(atPath: path) ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    /// App names come from Epic; keep only what is safe in a file name.
    static func safe(_ appName: String) -> String {
        String(appName.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" })
    }

    func environment() -> [String: String] {
        var env: [String: String] = [
            "LEGENDARY_CONFIG_PATH": config.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "HOME": NSHomeDirectory(),
        ]
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = tmp }
        return env
    }

    func run(_ arguments: [String], timeout: TimeInterval = 120) async throws -> ProcessResult {
        guard isSetUp else { throw ProcessError("The Epic client is not set up yet.") }
        return try await ProcessRunner.runAsync(binary, arguments, environment: environment(), timeout: timeout)
    }

    /// The client's last error line, without its "[cli] ERROR:" prefix.
    static func lastError(_ r: ProcessResult) -> String {
        let lines = (r.stderr + "\n" + r.stdout).split(whereSeparator: \.isNewline).map(String.init)
        let wanted = lines.last { $0.contains("ERROR") || $0.contains("CRITICAL") || $0.contains("FATAL") } ?? lines.last ?? ""
        if let colon = wanted.range(of: ": ") { return String(wanted[colon.upperBound...]) }
        return wanted.isEmpty ? "the Epic client stopped with code \(r.status)" : wanted
    }

    // MARK: Setting up

    /// Downloads the client, checks it against the pinned checksum, and only then keeps it.
    public func setUp() async throws {
        if isSetUp, (try? EngineInstaller.sha256(of: binary)) == Self.sha256 { return }
        let fm = FileManager.default
        try fm.createDirectory(at: config, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent("legendary.part")
        try? fm.removeItem(at: partial)
        let r = try await ProcessRunner.runAsync(
            URL(fileURLWithPath: "/usr/bin/curl"),
            ["-fL", "--retry", "3", "--silent", "--show-error", "-o", partial.path, Self.downloadURL.absoluteString],
            timeout: 900)
        guard r.succeeded else {
            try? fm.removeItem(at: partial)
            throw ProcessError("Downloading the Epic client failed: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let actual = try EngineInstaller.sha256(of: partial)
        guard actual == Self.sha256 else {
            try? fm.removeItem(at: partial)
            throw ProcessError("The Epic client did not match its expected checksum, so it was deleted.")
        }
        try? fm.removeItem(at: binary)
        try fm.moveItem(at: partial, to: binary)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    }

    // MARK: Account

    public func status() async -> EpicStatus {
        guard let r = try? await run(["status", "--offline", "--json"], timeout: 60), r.succeeded else {
            return EpicStatus(account: nil, gamesAvailable: 0)
        }
        return Self.parseStatus(Data(r.stdout.utf8))
    }

    /// The 32-character code from whatever was pasted: the code alone, or the whole page text.
    public static func authorizationCode(in pasted: String) -> String? {
        var run = ""
        var found: String?
        for ch in pasted + " " {
            if ch.isHexDigit { run.append(ch) } else {
                if run.count == 32 { found = found ?? run }
                run = ""
            }
        }
        return found
    }

    /// Signs in with the one-time code from Epic's sign-in page. Returns the account name.
    public func signIn(pasted: String) async throws -> String {
        guard let code = Self.authorizationCode(in: pasted) else {
            throw ProcessError("That does not contain an Epic authorization code. It is 32 letters and digits, shown after “authorizationCode”.")
        }
        let r = try await run(["auth", "--code", code], timeout: 120)
        guard r.succeeded else {
            throw ProcessError("Epic did not accept the code (\(Self.lastError(r))). Codes work once and expire quickly; open the sign-in page again for a new one.")
        }
        let token = config.appendingPathComponent("user.json")
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: token.path)
        return await status().account ?? "your account"
    }

    public func signOut() async throws {
        _ = try await run(["auth", "--delete"], timeout: 60)
    }

    // MARK: Library

    public func library(refresh: Bool = false) async throws -> [EpicGame] {
        let r = try await run(["list", "--platform", "Windows", "--json"] + (refresh ? ["--force-refresh"] : []), timeout: 300)
        guard r.succeeded else { throw ProcessError("Could not read the Epic library: \(Self.lastError(r))") }
        return Self.parseLibrary(Data(r.stdout.utf8))
    }

    public func installed() async throws -> [EpicInstalledGame] {
        let r = try await run(["list-installed", "--json"], timeout: 120)
        guard r.succeeded else { throw ProcessError("Could not read the installed Epic games: \(Self.lastError(r))") }
        return Self.parseInstalled(Data(r.stdout.utf8))
    }

    public func size(of appName: String) async throws -> EpicSize {
        let r = try await run(["info", appName, "--platform", "Windows", "--json"], timeout: 180)
        guard r.succeeded, let size = Self.parseSize(Data(r.stdout.utf8)) else {
            throw ProcessError("Could not read the game’s size: \(Self.lastError(r))")
        }
        return size
    }

    // MARK: Downloads

    /// Starts (or resumes) a download as its own background program, so it keeps going when
    /// Decanter is closed. Progress is read back from its log.
    public func startInstall(appName: String, basePath: URL) throws {
        guard isSetUp else { throw ProcessError("The Epic client is not set up yet.") }
        if case .running = downloadState(appName) { throw ProcessError("This game is already downloading.") }
        let fm = FileManager.default
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        try fm.createDirectory(at: basePath, withIntermediateDirectories: true)
        endLeftovers(appName)
        let log = logFile(appName)
        try Data().write(to: log)
        var env = environment()
        env["DECANTER_EPIC_LOG"] = log.path
        let r = try ProcessRunner.run(
            URL(fileURLWithPath: "/bin/sh"),
            // "set -m" gives the download its own process group, so Stop can reach every part of
            // it, and stops the shell from making it deaf to the interrupt signal.
            ["-c", #"set -m; nohup "$@" >> "$DECANTER_EPIC_LOG" 2>&1 < /dev/null & echo $!"#, "sh",
             binary.path, "-y", "install", appName, "--platform", "Windows",
             "--base-path", basePath.path, "--skip-sdl", "--skip-dlcs"],
            environment: env, timeout: 30)
        guard r.succeeded, let pid = Int32(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw ProcessError("Could not start the download.")
        }
        try Data("\(pid)\n".utf8).write(to: pidFile(appName))
        try Data("\(basePath.path)\n".utf8).write(to: pathFile(appName))
    }

    /// The number written down when the download was started, whether or not it still runs.
    func recordedPID(_ appName: String) -> Int32? {
        guard let text = try? String(contentsOf: pidFile(appName), encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return nil }
        return pid
    }

    /// The running download's process. After a restart the recorded number can belong to some other
    /// program, so the process must also be this client.
    func downloadPID(_ appName: String) -> Int32? {
        guard let pid = recordedPID(appName), kill(pid, 0) == 0, isClient(pid) else { return nil }
        return pid
    }

    func isClient(_ pid: Int32) -> Bool {
        Self.commandLine(of: pid)?.contains(binary.path) ?? false
    }

    /// A process's program path and arguments, as the system holds them.
    static func commandLine(of pid: Int32) -> String? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        // Four bytes of argument count, then the program path and the arguments, each ended by a zero.
        return String(decoding: buffer[4..<size].map { $0 == 0 ? UInt8(ascii: " ") : $0 }, as: UTF8.self)
    }

    /// Ends workers that outlived a download, e.g. after it was killed from outside. Left alone
    /// they keep failing and fill the log that the next download writes to.
    func endLeftovers(_ appName: String) {
        guard let leader = recordedPID(appName),
              let r = try? ProcessRunner.run(URL(fileURLWithPath: "/bin/ps"), ["-axo", "pid=,pgid="], timeout: 10)
        else { return }
        // Started with "set -m", so every part of a download is in the group named after its first
        // process. The second column here is that group, not the parent.
        for (pid, group) in Self.parseProcessTable(r.stdout) where group == leader && isClient(pid) {
            kill(pid, SIGKILL)
        }
    }

    func logTail(_ appName: String, bytes: UInt64 = 6000) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: logFile(appName)) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    func logHead(_ appName: String, bytes: Int = 6000) -> String {
        guard let handle = try? FileHandle(forReadingFrom: logFile(appName)) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: bytes)) ?? Data(), as: UTF8.self)
    }

    public func downloadState(_ appName: String) -> EpicDownloadState {
        guard let tail = logTail(appName) else { return .none }
        let running = downloadPID(appName) != nil
        return Self.downloadState(logTail: tail, running: running, logHead: logHead(appName))
    }

    /// `logHead` is the start of the log, where the client says how much of the game is already on disk.
    public static func downloadState(logTail tail: String, running: Bool, logHead head: String = "") -> EpicDownloadState {
        let lines = tail.split(whereSeparator: \.isNewline).map(String.init)
        var progress: EpicProgress?
        if let line = lines.last(where: { $0.contains("= Progress:") }), var p = parseProgress(line) {
            // A resumed download counts from zero again; show how far the whole game is instead.
            if let total = megabytes(after: "Install size: ", in: head), total > 0,
               let left = megabytes(after: "Download size: ", in: head), left < total {
                p.fraction = 1 - (left / total) * (1 - p.fraction)
            }
            progress = p
        }
        if running {
            var shown = progress ?? EpicProgress(fraction: 0, timeLeft: nil, speed: nil)
            if progress == nil, let total = megabytes(after: "Install size: ", in: head), total > 0,
               let left = megabytes(after: "Download size: ", in: head), left < total {
                shown.fraction = 1 - left / total
            }
            if let line = lines.last(where: { $0.contains("+ Download") }) { shown.speed = parseSpeed(line) }
            return .running(shown)
        }
        if (head + tail).contains("Finished installation process") { return .finished }
        // The reason is the client's last complaint, if it made one. Its lines start with "[Name]";
        // anything else is noise from its runtime.
        let complaint = lines.last {
            $0.hasPrefix("[") && !$0.contains("locale") && !$0.contains("Immediate exit requested")
                && ($0.contains("] ERROR: ") || $0.contains("] CRITICAL: ") || $0.contains("] WARNING: "))
        }
        if let complaint, let colon = complaint.range(of: ": ") {
            return .stopped(String(complaint[colon.upperBound...]).trimmingCharacters(in: .whitespaces))
        }
        return .stopped(progress.map { String(format: "at %.1f%%", $0.fraction * 100) } ?? "")
    }

    /// "[cli] INFO: Install size: 123200.92 MiB" gives 123200.92.
    static func megabytes(after label: String, in text: String) -> Double? {
        guard let start = text.range(of: label) else { return nil }
        return Double(text[start.upperBound...].prefix { $0.isNumber || $0 == "." })
    }

    /// "[DLManager] INFO: = Progress: 0.81% (1012/125700), Running for 00:00:35, ETA: 01:12:14"
    public static func parseProgress(_ line: String) -> EpicProgress? {
        guard let start = line.range(of: "Progress: "), let percent = line[start.upperBound...].firstIndex(of: "%"),
              let value = Double(line[start.upperBound..<percent]) else { return nil }
        var left: String?
        if let eta = line.range(of: "ETA: ") {
            left = String(line[eta.upperBound...].prefix { $0.isNumber || $0 == ":" })
            if left?.isEmpty == true { left = nil }
        }
        return EpicProgress(fraction: min(max(value / 100, 0), 1), timeLeft: left, speed: nil)
    }

    /// "[DLManager] INFO:  + Download\t- 18.84 MiB/s (raw) / 18.98 MiB/s (decompressed)"
    static func parseSpeed(_ line: String) -> String? {
        guard let dash = line.range(of: "- "), let raw = line.range(of: " (raw)") , dash.upperBound <= raw.lowerBound else { return nil }
        return String(line[dash.upperBound..<raw.lowerBound])
    }

    /// Asks a running download to stop. What is on disk stays, and the download can be resumed.
    ///
    /// A download is a family of programs: a parent, the downloader and its workers. Every one of
    /// them is told, as Ctrl-C in a terminal would. Workers left behind carry on without their
    /// parent and fail forever.
    public func stopInstall(_ appName: String) async {
        await stopInstall(appName, patience: [(SIGINT, 20), (SIGTERM, 6)])
    }

    /// `patience` is each signal to try and how many half seconds to wait after it.
    func stopInstall(_ appName: String, patience: [(Int32, Int)]) async {
        guard let pid = downloadPID(appName) else { return }
        let ownGroup = getpgid(pid) == pid
        let family = [pid] + Self.descendants(of: pid, in: await Self.processTable())
        func tell(_ signal: Int32) {
            if ownGroup { kill(-pid, signal) }
            for member in family { kill(member, signal) }
        }
        func anyAlive() -> Bool {
            (ownGroup && kill(-pid, 0) == 0) || family.contains { kill($0, 0) == 0 }
        }
        // Ask politely first, then firmly. What is already on disk is kept either way.
        for (signal, halfSeconds) in patience where anyAlive() {
            tell(signal)
            for _ in 0..<halfSeconds where anyAlive() { try? await Task.sleep(for: .milliseconds(500)) }
        }
        if anyAlive() {
            tell(SIGKILL)
            for _ in 0..<10 where anyAlive() { try? await Task.sleep(for: .milliseconds(200)) }
        }
        try? FileManager.default.removeItem(at: pidFile(appName))
    }

    /// Every running process with its parent, from one reading of the process table.
    static func processTable() async -> [(pid: Int32, parent: Int32)] {
        let r = try? await ProcessRunner.runAsync(URL(fileURLWithPath: "/bin/ps"), ["-axo", "pid=,ppid="], timeout: 10)
        return parseProcessTable(r?.stdout ?? "")
    }

    static func parseProcessTable(_ text: String) -> [(pid: Int32, parent: Int32)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: " ")
            guard parts.count == 2, let pid = Int32(parts[0]), let parent = Int32(parts[1]) else { return nil }
            return (pid, parent)
        }
    }

    /// The children of `pid`, their children, and so on.
    static func descendants(of pid: Int32, in table: [(pid: Int32, parent: Int32)]) -> [Int32] {
        var found: [Int32] = []
        var seen: Set<Int32> = [pid]
        var queue = [pid]
        while let next = queue.popLast() {
            for row in table where row.parent == next && seen.insert(row.pid).inserted {
                found.append(row.pid)
                queue.append(row.pid)
            }
        }
        return found
    }

    // MARK: Starting a game

    /// Asks the client how to start an installed game. Decanter then runs it with its own Wine.
    public func launchDetails(appName: String) async throws -> EpicLaunch {
        let r = try await run(["launch", appName, "--no-wine", "--json"], timeout: 180)
        guard r.succeeded, let launch = Self.parseLaunch(Data(r.stdout.utf8)) else {
            throw ProcessError("Epic would not start this game: \(Self.lastError(r))")
        }
        return launch
    }

    // MARK: Reading the client's JSON

    static func object(_ data: Data) -> Any? {
        // The client may print a warning line before the JSON; start at the first bracket.
        guard let start = data.firstIndex(where: { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "[") }) else { return nil }
        return try? JSONSerialization.jsonObject(with: data[start...])
    }

    public static func parseStatus(_ data: Data) -> EpicStatus {
        guard let d = object(data) as? [String: Any] else { return EpicStatus(account: nil, gamesAvailable: 0) }
        let account = d["account"] as? String
        let signedIn = account.map { !$0.isEmpty && !$0.hasPrefix("<") } ?? false
        return EpicStatus(account: signedIn ? account : nil, gamesAvailable: (d["games_available"] as? Int) ?? 0)
    }

    public static func parseLibrary(_ data: Data) -> [EpicGame] {
        guard let list = object(data) as? [[String: Any]] else { return [] }
        return list.compactMap { g -> EpicGame? in
            guard let appName = g["app_name"] as? String, !appName.isEmpty else { return nil }
            let title = (g["app_title"] as? String) ?? appName
            let metadata = g["metadata"] as? [String: Any]
            let developer = (metadata?["developer"] as? String) ?? ""
            let cover = EpicGame.cover(from: (metadata?["keyImages"] as? [[String: Any]]) ?? [])
            return EpicGame(appName: appName, title: title, developer: developer, cover: cover)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public static func parseInstalled(_ data: Data) -> [EpicInstalledGame] {
        guard let list = object(data) as? [[String: Any]] else { return [] }
        return list.compactMap { g -> EpicInstalledGame? in
            guard let appName = g["app_name"] as? String, let path = g["install_path"] as? String else { return nil }
            return EpicInstalledGame(
                appName: appName, title: (g["title"] as? String) ?? appName, installPath: path,
                executable: (g["executable"] as? String) ?? "", version: (g["version"] as? String) ?? "",
                installSize: (g["install_size"] as? NSNumber)?.int64Value ?? 0)
        }
    }

    public static func parseSize(_ data: Data) -> EpicSize? {
        guard let d = object(data) as? [String: Any], let m = d["manifest"] as? [String: Any],
              let download = (m["download_size"] as? NSNumber)?.int64Value,
              let disk = (m["disk_size"] as? NSNumber)?.int64Value else { return nil }
        return EpicSize(download: download, disk: disk, version: (m["build_version"] as? String) ?? "")
    }

    public static func parseLaunch(_ data: Data) -> EpicLaunch? {
        guard let d = object(data) as? [String: Any], let directory = d["game_directory"] as? String,
              let exe = d["game_executable"] as? String, !directory.isEmpty, !exe.isEmpty else { return nil }
        func strings(_ key: String) -> [String] { (d[key] as? [Any])?.compactMap { $0 as? String } ?? [] }
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        let working = (d["working_directory"] as? String).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        var environment: [String: String] = [:]
        for (k, v) in (d["environment"] as? [String: Any]) ?? [:] { if let v = v as? String { environment[k] = v } }
        return EpicLaunch(
            executable: folder.appendingPathComponent(exe.replacingOccurrences(of: "\\", with: "/")),
            arguments: strings("game_parameters") + strings("user_parameters") + strings("egl_parameters"),
            workingDirectory: working ?? folder, environment: environment)
    }

    // MARK: Helpers for the screens and the command line

    /// Finds a game by Epic's identifier, by exact title, or by a part of the title that fits only one game.
    public static func find(_ wanted: String, in games: [EpicGame]) -> EpicGame? {
        if let g = games.first(where: { $0.appName == wanted }) { return g }
        if let g = games.first(where: { $0.title.caseInsensitiveCompare(wanted) == .orderedSame }) { return g }
        let partial = games.filter { $0.title.localizedCaseInsensitiveContains(wanted) }
        return partial.count == 1 ? partial[0] : nil
    }

    public static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.0f GB", Double(bytes) / 1_000_000_000)
    }

    /// Free space on the disk that holds a folder.
    public static func freeSpace(at folder: URL) -> Int64? {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

extension WineController {
    /// Starts an installed Epic game in a bottle with the details the Epic client gave.
    ///
    /// `companion` is a launcher the game opens by itself, as Rockstar's games do. That launcher then
    /// runs with the game's environment, so the settings its recipe needs are given to the game too.
    /// It also only accepts an Epic copy of a game that Epic's launcher started, so the game is
    /// started through a stand-in with that name.
    /// `needed` are arguments the game must have, added unless they are already there.
    public func start(
        _ bottle: Bottle, epic launch: EpicLaunch, companion: RecipeProgram? = nil, needed: [String] = [],
        output: Output? = nil
    ) throws -> RunningProcess {
        let saved = options(for: launch.executable, in: bottle)
        let extra = saved.map { Self.splitWindowsArguments($0.arguments) } ?? []
        var environment = launch.environment
        var command = [launch.executable.path]
        if let companion {
            let key = ProgramOptions.key(forFile: bottle.prefix.appendingPathComponent(companion.path), in: bottle.prefix)
            let theirs = bottle.settings.programOptions[key] ?? companion.options
            for (k, v) in theirs.environment { environment[k] = v }
            command = Self.epicStandInCommand(
                standIn: try Self.prepareEpicStandIn(in: bottle.prefix), game: launch.executable, prefix: bottle.prefix)
        }
        for (k, v) in saved?.environment ?? [:] { environment[k] = v }
        let needed = needed.filter { wanted in
            !(launch.arguments + extra).contains { $0.caseInsensitiveCompare(wanted) == .orderedSame }
        }
        return try start(
            bottle, arguments: command + launch.arguments + needed + extra,
            workingDirectory: launch.workingDirectory, graphics: saved?.graphics,
            extraEnvironment: environment, output: output)
    }

    /// Where a bottle keeps the stand-in for Epic's launcher.
    public static let epicStandInPath = "drive_c/windows/command/EpicGamesLauncher.exe"

    /// Puts the stand-in in the bottle. It is a copy of Wine's own "start" program under the name
    /// that Rockstar's launcher looks for in the game's parent: it starts the game as its child
    /// and waits for it.
    static func prepareEpicStandIn(in prefix: URL) throws -> URL {
        let fm = FileManager.default
        let source = prefix.appendingPathComponent("drive_c/windows/system32/start.exe")
        let target = prefix.appendingPathComponent(epicStandInPath)
        guard fm.fileExists(atPath: source.path) else {
            throw ProcessError("This bottle has no Windows “start” program, so the game cannot be started the way its launcher needs. Open the bottle once and try again.")
        }
        // Copied again when Wine's program changed, e.g. after an engine update.
        if !fm.contentsEqual(atPath: source.path, andPath: target.path) {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: source, to: target)
        }
        return target
    }

    static func epicStandInCommand(standIn: URL, game: URL, prefix: URL) -> [String] {
        [standIn.path, "/wait", WinePath.windowsPath(for: game, prefix: prefix)]
    }
}
