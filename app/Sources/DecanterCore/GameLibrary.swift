import Foundation

/// A game shown in a bottle's library, whichever store it came from.
public struct LibraryGame: Sendable, Hashable, Identifiable {
    public enum Store: String, Sendable, Codable {
        case epic, steam, program

        public var displayName: String {
            switch self {
            case .epic: "Epic Games"
            case .steam: "Steam"
            case .program: "Added by you"
            }
        }
    }

    public var store: Store
    /// The Epic app name, the Steam app ID, or the program's id (its shortcut, relative to the bottle).
    public var key: String
    public var title: String
    /// Cover art on the store's own server; nil when the store gave none.
    public var cover: URL?
    /// A second picture to try when the first is missing.
    public var fallbackCover: URL?

    public var id: String { "\(store.rawValue):\(key)" }

    public init(store: Store, key: String, title: String, cover: URL? = nil, fallbackCover: URL? = nil) {
        self.store = store
        self.key = key
        self.title = title
        self.cover = cover
        self.fallbackCover = fallbackCover
    }

    /// Games first by title, the way a shelf is read.
    public static func sorted(_ games: [LibraryGame]) -> [LibraryGame] {
        games.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

/// Steam games installed in a bottle, read from Steam's own files. Nothing is started to read them.
public enum SteamLibrary {
    public static let folder = "drive_c/Program Files (x86)/Steam"
    /// Steam's shared installers and Linux runtimes, which are not games.
    static let notGames: Set<String> = ["228980", "1070560", "1391110", "1628350"]

    public static func steamExe(in bottle: Bottle) -> URL {
        bottle.url.appendingPathComponent(folder).appendingPathComponent("steam.exe")
    }

    /// The tall cover Steam's store shows in its library, and the wide header as a second try.
    public static func cover(appID: String) -> URL? {
        URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/library_600x900.jpg")
    }

    public static func fallbackCover(appID: String) -> URL? {
        URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/header.jpg")
    }

    /// The quoted key and value pairs of a Valve text file (`"key"  "value"`), in order.
    public static func pairs(in text: String) -> [(key: String, value: String)] {
        var result: [(String, String)] = []
        var strings: [String] = []
        var current: String?
        var escaped = false
        for ch in text {
            if var s = current {
                if escaped { s.append(ch); escaped = false; current = s; continue }
                if ch == "\\" { escaped = true; continue }
                if ch == "\"" { strings.append(s); current = nil; continue }
                s.append(ch)
                current = s
            } else if ch == "\"" {
                current = ""
            } else if ch == "{" || ch == "}" || ch == "\n" {
                // A key followed by a block, or the end of a line, closes what was collected.
                if strings.count == 2 { result.append((strings[0], strings[1])) }
                strings = []
            }
        }
        if strings.count == 2 { result.append((strings[0], strings[1])) }
        return result
    }

    /// The app ID and name from an `appmanifest_<id>.acf`, when the game is fully installed.
    public static func parseManifest(_ text: String) -> (appID: String, name: String)? {
        var values: [String: String] = [:]
        for (key, value) in pairs(in: text) where values[key.lowercased()] == nil { values[key.lowercased()] = value }
        guard let id = values["appid"], !id.isEmpty, let name = values["name"], !name.isEmpty else { return nil }
        // Bit 4 of StateFlags means "fully installed"; a download in progress does not count.
        guard let flags = values["stateflags"].flatMap(Int.init), flags & 4 != 0 else { return nil }
        return (id, name)
    }

    /// Every Steam library folder listed in `libraryfolders.vdf`, as folders on the Mac.
    public static func libraryFolders(vdf: String, prefix: URL) -> [URL] {
        pairs(in: vdf).filter { $0.key.lowercased() == "path" }
            .compactMap { WinePath.unixURL(forWindows: $0.value, prefix: prefix) }
    }

    public static func games(in bottle: Bottle) -> [LibraryGame] {
        let fm = FileManager.default
        let steam = bottle.url.appendingPathComponent(folder, isDirectory: true)
        var libraries = [steam]
        if let vdf = try? String(contentsOf: steam.appendingPathComponent("steamapps/libraryfolders.vdf"), encoding: .utf8) {
            libraries += libraryFolders(vdf: vdf, prefix: bottle.prefix)
        }
        var seen = Set<String>()
        var games: [LibraryGame] = []
        for library in libraries {
            let apps = library.appendingPathComponent("steamapps", isDirectory: true)
            guard seen.insert(apps.standardizedFileURL.path.lowercased()).inserted,
                  let files = try? fm.contentsOfDirectory(atPath: apps.path) else { continue }
            for file in files where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                guard let text = try? String(contentsOf: apps.appendingPathComponent(file), encoding: .utf8),
                      let (id, name) = parseManifest(text), !notGames.contains(id),
                      !games.contains(where: { $0.key == id }) else { continue }
                games.append(LibraryGame(store: .steam, key: id, title: name,
                                         cover: cover(appID: id), fallbackCover: fallbackCover(appID: id)))
            }
        }
        return games
    }
}

/// What Decanter remembers about Epic games between visits, so the library shows at once:
/// titles, makers and cover addresses from the last time the Epic library was read.
public struct EpicCatalogCache: Sendable {
    public var file: URL

    public init(client: EpicClient) { file = client.folder.appendingPathComponent("catalog.json") }

    public func load() -> [String: EpicGame] {
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([EpicGame].self, from: data) else { return [:] }
        return Dictionary(list.map { ($0.appName, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func save(_ games: [EpicGame]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(games).write(to: file, options: .atomic)
    }

    /// The installed Epic games whose files are in this bottle.
    public static func games(installed: [EpicInstalledGame], catalog: [String: EpicGame], in bottle: Bottle) -> [LibraryGame] {
        installed.filter { $0.installPath.hasPrefix(bottle.url.path + "/") }.map { game in
            LibraryGame(store: .epic, key: game.appName, title: catalog[game.appName]?.title ?? game.title,
                        cover: catalog[game.appName]?.cover)
        }
    }
}
