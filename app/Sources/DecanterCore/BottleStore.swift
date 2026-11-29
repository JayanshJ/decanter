import Foundation

/// A bottle on disk: its folder (which is the Wine prefix) and its settings.
public struct Bottle: Identifiable, Hashable, Sendable {
    public var url: URL
    public var settings: BottleSettings

    public init(url: URL, settings: BottleSettings) {
        self.url = url.standardizedFileURL
        self.settings = settings
    }

    public var id: UUID { settings.id }
    public var name: String { settings.name }
    public var prefix: URL { url }
    public var driveC: URL { url.appendingPathComponent("drive_c", isDirectory: true) }
    public var settingsFile: URL { url.appendingPathComponent(AppInfo.bottleSettingsFileName) }

    /// True once wineboot has made the prefix.
    public var isInitialised: Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("system.reg").path)
            && FileManager.default.fileExists(atPath: driveC.path)
    }
}

public enum BottleError: Error, LocalizedError, Sendable, Equatable {
    case emptyName
    case nameTaken(String)
    case notFound
    case invalidSettings(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName: "Give the bottle a name."
        case .nameTaken(let n): "There is already a bottle called “\(n)”."
        case .notFound: "That bottle could not be found."
        case .invalidSettings(let why): "The bottle’s settings could not be read: \(why)"
        }
    }
}

/// Keeps bottles in `<data root>/Bottles`, one folder each with a Bottle.json.
public final class BottleStore: @unchecked Sendable {
    public let dataRoot: URL
    public var bottlesFolder: URL { dataRoot.appendingPathComponent("Bottles", isDirectory: true) }
    private let fm = FileManager.default

    public init(dataRoot: URL = AppInfo.defaultDataRoot()) {
        self.dataRoot = dataRoot.standardizedFileURL
    }

    public func ensureFolders() throws {
        try fm.createDirectory(at: bottlesFolder, withIntermediateDirectories: true)
    }

    /// Every bottle, sorted by name. Folders without readable settings are skipped.
    public func list() -> [Bottle] {
        guard let items = try? fm.contentsOfDirectory(
            at: bottlesFolder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        else { return [] }
        return items.compactMap { try? load(at: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func load(at folder: URL) throws -> Bottle {
        let file = folder.appendingPathComponent(AppInfo.bottleSettingsFileName)
        guard fm.fileExists(atPath: file.path) else { throw BottleError.notFound }
        do {
            let settings = try JSONDecoder.decanter.decode(BottleSettings.self, from: Data(contentsOf: file))
            return Bottle(url: folder, settings: settings)
        } catch {
            throw BottleError.invalidSettings(error.localizedDescription)
        }
    }

    public func bottle(id: UUID) -> Bottle? { list().first { $0.id == id } }

    public func save(_ bottle: Bottle) throws {
        try fm.createDirectory(at: bottle.url, withIntermediateDirectories: true)
        try JSONEncoder.decanter.encode(bottle.settings).write(to: bottle.settingsFile, options: .atomic)
    }

    /// Makes the folder and settings file. Initialising the prefix is done by `BottleManager`.
    public func create(name: String, windowsVersion: WindowsVersion) throws -> Bottle {
        let clean = try validated(name)
        try ensureFolders()
        let folder = bottlesFolder.appendingPathComponent(uniqueFolderName(for: clean), isDirectory: true)
        let bottle = Bottle(url: folder, settings: BottleSettings(name: clean, windowsVersion: windowsVersion))
        try save(bottle)
        return bottle
    }

    /// Changes the name and moves the folder to match. Stop the bottle's wineserver first.
    public func rename(_ bottle: Bottle, to newName: String) throws -> Bottle {
        let clean = try validated(newName, ignoring: bottle.id)
        var updated = bottle
        updated.settings.name = clean
        let wanted = Self.folderName(for: clean)
        if wanted != bottle.url.lastPathComponent {
            // A case-only change needs a stop in between on case-insensitive volumes.
            let caseOnly = wanted.lowercased() == bottle.url.lastPathComponent.lowercased()
            let target = bottlesFolder.appendingPathComponent(
                caseOnly ? wanted : uniqueFolderName(for: clean), isDirectory: true)
            if caseOnly {
                let temp = bottlesFolder.appendingPathComponent(".rename-\(UUID().uuidString)")
                try fm.moveItem(at: bottle.url, to: temp)
                try fm.moveItem(at: temp, to: target)
            } else {
                try fm.moveItem(at: bottle.url, to: target)
            }
            updated.url = target
        }
        try save(updated)
        return updated
    }

    /// Copies the whole prefix (symbolic links are kept as links). Stop the source's wineserver first.
    public func duplicate(_ bottle: Bottle, name: String? = nil) throws -> Bottle {
        let newName = try validated(name ?? suggestedCopyName(for: bottle.name))
        let target = bottlesFolder.appendingPathComponent(uniqueFolderName(for: newName), isDirectory: true)
        try fm.copyItem(at: bottle.url, to: target)
        var settings = bottle.settings
        settings.id = UUID()
        settings.name = newName
        settings.created = Date()
        let copy = Bottle(url: target, settings: settings)
        try save(copy)
        return copy
    }

    /// Deletes the bottle. With `toTrash` it goes to the Trash so it can be recovered.
    public func delete(_ bottle: Bottle, toTrash: Bool = false) throws {
        guard bottle.url.path.hasPrefix(bottlesFolder.path + "/") else { throw BottleError.notFound }
        if toTrash {
            try fm.trashItem(at: bottle.url, resultingItemURL: nil)
        } else {
            try fm.removeItem(at: bottle.url)
        }
    }

    public func suggestedCopyName(for name: String) -> String {
        let names = Set(list().map { $0.name.lowercased() })
        var candidate = "\(name) Copy"
        var n = 2
        while names.contains(candidate.lowercased()) {
            candidate = "\(name) Copy \(n)"
            n += 1
        }
        return candidate
    }

    public func suggestedNewName() -> String {
        let names = Set(list().map { $0.name.lowercased() })
        var candidate = "My Bottle"
        var n = 2
        while names.contains(candidate.lowercased()) {
            candidate = "My Bottle \(n)"
            n += 1
        }
        return candidate
    }

    // MARK: - Names

    func validated(_ name: String, ignoring id: UUID? = nil) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw BottleError.emptyName }
        if list().contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            throw BottleError.nameTaken(clean)
        }
        return clean
    }

    /// A safe folder name: no slashes or colons, no leading dot, not too long.
    public static func folderName(for name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        s = s.components(separatedBy: .controlCharacters).joined()
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { s = "Bottle" }
        return String(s.prefix(80))
    }

    func uniqueFolderName(for name: String) -> String {
        let base = Self.folderName(for: name)
        var candidate = base
        var n = 2
        while fm.fileExists(atPath: bottlesFolder.appendingPathComponent(candidate).path) {
            candidate = "\(base) \(n)"
            n += 1
        }
        return candidate
    }
}
