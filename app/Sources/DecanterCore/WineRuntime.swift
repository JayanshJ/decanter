import Foundation

/// A Wine installation: a folder with bin/wine and bin/wineserver.
public struct WineRuntime: Sendable, Hashable {
    /// Where it was found, in search order.
    public enum Source: String, Sendable, Hashable {
        case environment
        case chosenFolder
        case appBundle
        case development
        case engine

        public var displayName: String {
            switch self {
            case .environment: "\(AppInfo.runtimeEnvironmentKey) environment variable"
            case .chosenFolder: "Folder chosen in Settings"
            case .appBundle: "Inside the app"
            case .development: "Development folder beside the app's sources"
            case .engine: "An engine installed by \(AppInfo.name)"
            }
        }
    }

    public var root: URL
    public var source: Source

    public init(root: URL, source: Source) {
        self.root = root.standardizedFileURL
        self.source = source
    }

    public var wine: URL { root.appendingPathComponent("bin/wine") }
    public var wineserver: URL { root.appendingPathComponent("bin/wineserver") }

    /// True when the folder looks like a usable runtime.
    public static func isRuntime(_ folder: URL) -> Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: folder.appendingPathComponent("bin/wine").path)
            && fm.isExecutableFile(atPath: folder.appendingPathComponent("bin/wineserver").path)
    }

    /// Runs `wine --version`, e.g. "wine-11.21".
    public func version() -> String? {
        guard let r = try? ProcessRunner.run(
            wine, ["--version"], environment: WineEnvironment.base(), timeout: 30), r.succeeded
        else { return nil }
        let v = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    /// "11.21" out of "wine-11.21".
    public static func shortVersion(_ full: String) -> String {
        full.hasPrefix("wine-") ? String(full.dropFirst(5)) : full
    }

    /// The CPU type of bin/wine ("x86_64", "arm64", or "universal").
    public func architecture() -> String? {
        guard let h = try? FileHandle(forReadingFrom: wine) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 8), d.count == 8 else { return nil }
        let magic = d.withUnsafeBytes { $0.load(fromByteOffset: 0, as: UInt32.self) }
        let cpu = d.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self) }
        switch magic {
        case 0xFEEDFACF: // 64-bit, little-endian
            switch cpu {
            case 0x0100_0007: return "x86_64"
            case 0x0100_000C: return "arm64"
            default: return "other"
            }
        case 0xBEBAFECA, 0xCAFEBABE: return "universal"
        default: return nil
        }
    }
}

/// Is Rosetta 2 installed, so x86_64 Wine can run on Apple silicon?
public enum Rosetta {
    public static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 { return value == 1 }
        return false
    }

    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
    }
}

/// App-wide preferences, kept as JSON beside the Bottles folder (works the same bundled or not).
public struct Preferences: Codable, Sendable, Equatable {
    public var wineRoot: String?

    public init(wineRoot: String? = nil) { self.wineRoot = wineRoot }

    public static func url(dataRoot: URL) -> URL {
        dataRoot.appendingPathComponent(AppInfo.preferencesFileName)
    }

    public static func load(dataRoot: URL) -> Preferences {
        guard let d = try? Data(contentsOf: url(dataRoot: dataRoot)),
              let p = try? JSONDecoder.decanter.decode(Preferences.self, from: d)
        else { return Preferences() }
        return p
    }

    public func save(dataRoot: URL) throws {
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
        try JSONEncoder.decanter.encode(self).write(to: Self.url(dataRoot: dataRoot), options: .atomic)
    }
}

/// Finds Wine in the documented order.
public struct RuntimeLocator: Sendable {
    public var environment: [String: String]
    public var chosenFolder: URL?
    public var bundleResources: URL?
    public var executable: URL?

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        chosenFolder: URL? = nil,
        bundleResources: URL? = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.resourceURL : nil,
        executable: URL? = Bundle.main.executableURL
    ) {
        self.environment = environment
        self.chosenFolder = chosenFolder
        self.bundleResources = bundleResources
        self.executable = executable
    }

    /// Every place that is looked at, in order, and whether it holds a runtime.
    public func candidates() -> [(WineRuntime.Source, URL)] {
        var list: [(WineRuntime.Source, URL)] = []
        if let env = environment[AppInfo.runtimeEnvironmentKey], !env.isEmpty {
            list.append((.environment, URL(fileURLWithPath: (env as NSString).expandingTildeInPath)))
        }
        if let chosenFolder { list.append((.chosenFolder, chosenFolder)) }
        if let bundleResources {
            list.append((.appBundle, bundleResources.appendingPathComponent("wine")))
        }
        if let dev = developmentRuntime() { list.append((.development, dev)) }
        return list
    }

    public func locate() -> WineRuntime? {
        for (source, url) in candidates() {
            let resolved = url.resolvingSymlinksInPath()
            if WineRuntime.isRuntime(resolved) { return WineRuntime(root: resolved, source: source) }
        }
        return nil
    }

    /// `../runtime/wine` beside the folder holding Package.swift, found by walking up from the
    /// executable (and the current folder), so it works from any working directory.
    func developmentRuntime() -> URL? {
        var starts: [URL] = []
        if let executable { starts.append(executable.resolvingSymlinksInPath().deletingLastPathComponent()) }
        starts.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        let fm = FileManager.default
        for start in starts {
            var dir = start.standardizedFileURL
            for _ in 0..<12 {
                if fm.fileExists(atPath: dir.appendingPathComponent("Package.swift").path) {
                    let candidate = dir.deletingLastPathComponent().appendingPathComponent("runtime/wine")
                    if WineRuntime.isRuntime(candidate) { return candidate }
                }
                let parent = dir.deletingLastPathComponent()
                if parent.path == dir.path { break }
                dir = parent
            }
        }
        return nil
    }
}
