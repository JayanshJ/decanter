import Foundation

/// The Windows versions a bottle can pretend to be.
public enum WindowsVersion: String, Codable, CaseIterable, Sendable, Identifiable {
    case windows11 = "win11"
    case windows10 = "win10"
    case windows81 = "win81"
    case windows7 = "win7"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .windows11: "Windows 11"
        case .windows10: "Windows 10"
        case .windows81: "Windows 8.1"
        case .windows7: "Windows 7"
        }
    }

    /// The value `winecfg -v` understands.
    public var wineName: String { rawValue }

    /// The build number Wine writes for this version (used by the self-test).
    public var expectedBuildPrefix: String {
        switch self {
        case .windows11: "22"
        case .windows10: "19"
        case .windows81: "96"
        case .windows7: "76"
        }
    }
}

/// How Wine should load a DLL.
public enum DLLOverrideMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case native = "n"
    case builtin = "b"
    case nativeThenBuiltin = "n,b"
    case builtinThenNative = "b,n"
    case disabled = ""

    public var id: String { rawValue.isEmpty ? "disabled" : rawValue }

    public var displayName: String {
        switch self {
        case .native: "Native (Windows)"
        case .builtin: "Built-in (Wine)"
        case .nativeThenBuiltin: "Native, then built-in"
        case .builtinThenNative: "Built-in, then native"
        case .disabled: "Disabled"
        }
    }
}

public struct DLLOverride: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var dll: String
    public var mode: DLLOverrideMode

    public init(id: UUID = UUID(), dll: String, mode: DLLOverrideMode) {
        self.id = id
        self.dll = dll
        self.mode = mode
    }
}

public struct EnvironmentEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var key: String
    public var value: String

    public init(id: UUID = UUID(), key: String, value: String) {
        self.id = id
        self.key = key
        self.value = value
    }
}

/// What has already been written into the prefix's registry, so it is only redone when it changes.
public struct AppliedState: Codable, Hashable, Sendable {
    public var windowsVersion: WindowsVersion?
    public var retina: Bool?

    public init(windowsVersion: WindowsVersion? = nil, retina: Bool? = nil) {
        self.windowsVersion = windowsVersion
        self.retina = retina
    }
}

/// Extra choices for one program in a bottle.
public struct ProgramOptions: Codable, Hashable, Sendable {
    /// Added after the program's own arguments, e.g. `-nobattleye`.
    public var arguments: String
    /// A graphics mode for this program only; nil follows the bottle.
    public var graphics: GraphicsMode?
    /// Variables set for this program only.
    public var environment: [String: String]

    public init(arguments: String = "", graphics: GraphicsMode? = nil, environment: [String: String] = [:]) {
        self.arguments = arguments
        self.graphics = graphics
        self.environment = environment
    }

    public var isEmpty: Bool {
        arguments.trimmingCharacters(in: .whitespaces).isEmpty && graphics == nil && environment.isEmpty
    }
}

extension ProgramOptions {
    /// Programs are told apart by their path inside the bottle, ignoring case as Windows does.
    public static func key(forFile file: URL, in prefix: URL) -> String {
        let full = file.standardizedFileURL.path
        let base = prefix.standardizedFileURL.path
        let relative = full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : full
        return relative.lowercased()
    }
}

/// The contents of a bottle's Bottle.json.
public struct BottleSettings: Codable, Hashable, Sendable {
    public var formatVersion: Int
    public var id: UUID
    public var name: String
    public var windowsVersion: WindowsVersion
    public var created: Date
    public var environment: [EnvironmentEntry]
    public var dllOverrides: [DLLOverride]
    public var retinaMode: Bool
    public var esync: Bool
    public var msync: Bool
    /// Pinned programs, stored as paths relative to the bottle folder.
    public var pinnedPrograms: [String]
    public var applied: AppliedState
    /// The engine this bottle was made with. Nil means the Wine runtime chosen in Settings.
    /// A bottle keeps its engine: Windows files made by one Wine are not run under another.
    public var engineID: String?
    /// How Direct3D is drawn. Only engines offer anything but Wine's own.
    public var graphics: GraphicsMode
    /// Per-program choices, keyed by `ProgramOptions.key(for:)`.
    public var programOptions: [String: ProgramOptions]
    /// Shows Apple's Metal performance overlay (frame rate and more) in programs that draw with Metal.
    public var showFPS: Bool
    /// Game add-ons installed in this bottle, by `GameAddOn.id`.
    public var addOns: [String]
    /// Programs shown with the games, stored as paths relative to the bottle folder.
    public var libraryPrograms: [String]
    /// An everyday bottle that runs on the engine because no separate Wine was chosen.
    public var everyday: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        windowsVersion: WindowsVersion = .windows10,
        created: Date = Date(),
        environment: [EnvironmentEntry] = [],
        dllOverrides: [DLLOverride] = [],
        retinaMode: Bool = false,
        esync: Bool = false,
        msync: Bool = false,
        pinnedPrograms: [String] = [],
        applied: AppliedState = AppliedState(),
        engineID: String? = nil,
        graphics: GraphicsMode = .wineDefault,
        programOptions: [String: ProgramOptions] = [:],
        showFPS: Bool = false,
        addOns: [String] = [],
        libraryPrograms: [String] = [],
        everyday: Bool = false
    ) {
        self.formatVersion = 1
        self.id = id
        self.name = name
        self.windowsVersion = windowsVersion
        self.created = created
        self.environment = environment
        self.dllOverrides = dllOverrides
        self.retinaMode = retinaMode
        self.esync = esync
        self.msync = msync
        self.pinnedPrograms = pinnedPrograms
        self.applied = applied
        self.engineID = engineID
        self.graphics = graphics
        self.programOptions = programOptions
        self.showFPS = showFPS
        self.addOns = addOns
        self.libraryPrograms = libraryPrograms
        self.everyday = everyday
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion, id, name, windowsVersion, created, environment, dllOverrides
        case retinaMode, esync, msync, pinnedPrograms, applied
        case engineID, graphics, programOptions
        case showFPS, addOns, libraryPrograms, everyday
    }

    /// Reads leniently so older or hand-edited files still open.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        windowsVersion = try c.decodeIfPresent(WindowsVersion.self, forKey: .windowsVersion) ?? .windows10
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        environment = try c.decodeIfPresent([EnvironmentEntry].self, forKey: .environment) ?? []
        dllOverrides = try c.decodeIfPresent([DLLOverride].self, forKey: .dllOverrides) ?? []
        retinaMode = try c.decodeIfPresent(Bool.self, forKey: .retinaMode) ?? false
        esync = try c.decodeIfPresent(Bool.self, forKey: .esync) ?? false
        msync = try c.decodeIfPresent(Bool.self, forKey: .msync) ?? false
        pinnedPrograms = try c.decodeIfPresent([String].self, forKey: .pinnedPrograms) ?? []
        applied = try c.decodeIfPresent(AppliedState.self, forKey: .applied) ?? AppliedState()
        engineID = try c.decodeIfPresent(String.self, forKey: .engineID)
        graphics = (try? c.decodeIfPresent(GraphicsMode.self, forKey: .graphics)) ?? .wineDefault
        programOptions = (try? c.decodeIfPresent([String: ProgramOptions].self, forKey: .programOptions)) ?? [:]
        showFPS = (try? c.decodeIfPresent(Bool.self, forKey: .showFPS)) ?? false
        addOns = (try? c.decodeIfPresent([String].self, forKey: .addOns)) ?? []
        libraryPrograms = (try? c.decodeIfPresent([String].self, forKey: .libraryPrograms)) ?? []
        everyday = (try? c.decodeIfPresent(Bool.self, forKey: .everyday)) ?? false
    }

    /// The value for WINEDLLOVERRIDES, e.g. `d3d9=n,b;dxgi=`.
    public var dllOverrideString: String? {
        let parts = dllOverrides
            .map { ($0.dll.trimmingCharacters(in: .whitespaces), $0.mode) }
            .filter { !$0.0.isEmpty }
            .map { "\($0.0)=\($0.1.rawValue)" }
        return parts.isEmpty ? nil : parts.joined(separator: ";")
    }

    /// True when the registry needs updating before the next program starts.
    public var needsRegistryUpdate: Bool {
        applied.windowsVersion != windowsVersion || applied.retina != retinaMode
    }
}

extension JSONEncoder {
    static var decanter: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var decanter: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
