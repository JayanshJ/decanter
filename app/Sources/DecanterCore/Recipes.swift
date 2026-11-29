import Foundation

/// A value a recipe writes into the bottle's registry.
public struct RegistryEntry: Sendable, Hashable {
    public var key: String
    public var name: String
    public var type: String
    public var data: String
}

/// The program a recipe installs, so it can be given launch options up front.
public struct RecipeProgram: Sendable, Hashable {
    public var name: String
    /// Path inside the bottle folder, e.g. `drive_c/Program Files/App/app.exe`.
    public var path: String
    public var options: ProgramOptions
    /// Other programs that get the same options, e.g. the starter that a Start Menu shortcut opens.
    public var otherPaths: [String] = []
}

/// A known-good way to set up one launcher or game in a bottle.
///
/// The settings in the built-in recipes come from the public-domain (CC0) recipe data that the
/// Highball project publishes, which records what was measured to work.
public struct Recipe: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var summary: String
    public var systemImage: String
    /// True when the bottle must be on the gaming engine.
    public var needsEngine: Bool
    public var graphics: GraphicsMode?
    public var msync: Bool?
    public var registry: [RegistryEntry]
    /// The vendor's own download address for the installer.
    public var installerURL: URL?
    public var installerFileName: String
    public var installerArguments: [String]
    public var program: RecipeProgram?
    /// Things the person needs to know or do themselves.
    public var notes: [String]

    public static let rockstar = Recipe(
        id: "rockstar",
        title: "Rockstar Games Launcher",
        summary: "Needed for Grand Theft Auto V and other Rockstar games",
        systemImage: "star.circle",
        needsEngine: true,
        graphics: .dxmt,
        msync: nil,
        registry: [
            RegistryEntry(key: #"HKLM\System\CurrentControlSet\Control"#, name: "ServicesPipeTimeout",
                          type: "REG_SZ", data: "60000"),
            RegistryEntry(
                key: #"HKLM\Software\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\Rockstar-Games-Launcher.exe"#,
                name: "GlobalFlag", type: "REG_DWORD", data: "16"),
        ],
        installerURL: URL(string: "https://gamedownloads.rockstargames.com/public/installer/Rockstar-Games-Launcher.exe"),
        installerFileName: "Rockstar-Games-Launcher.exe",
        installerArguments: [],
        program: RecipeProgram(
            name: "Rockstar Games Launcher",
            path: "drive_c/Program Files/Rockstar Games/Launcher/Launcher.exe",
            // The launcher was measured to work with neither msync nor esync, whatever the bottle uses.
            options: ProgramOptions(environment: ["WINEMSYNC": "0", "WINEESYNC": "0"]),
            // The Start Menu shortcut opens the patcher, which then starts the launcher.
            otherPaths: ["drive_c/Program Files/Rockstar Games/Launcher/LauncherPatcher.exe"]),
        notes: [
            "Grand Theft Auto V: use the Legacy edition and story mode. Add -nobattleye to the game’s launch arguments (in the launcher: Settings › Grand Theft Auto V › Launch arguments). GTA Online cannot work: its anti-cheat needs a Windows kernel driver.",
            "If the sign-in window stays empty the first time, choose More › Quit All Programs and open the launcher again.",
            "If sign-in fails with “unable to handle your request”, set the Mac’s clock: System Settings › General › Date & Time, with the time zone set automatically.",
            "If the launcher window stays black, you can switch its graphics to Vulkan (DXVK) in its Launch Options to get through sign-in. A game started from the launcher uses the same graphics, and Vulkan does not draw games correctly here, so switch back to Metal (DXMT) and choose More › Quit All Programs before you press Play.",
        ])

    public static let steam = Recipe(
        id: "steam",
        title: "Steam",
        summary: "The Windows version of Steam, for Windows-only games in your library",
        systemImage: "gamecontroller",
        needsEngine: true,
        graphics: .dxmt,
        msync: true,
        registry: [],
        installerURL: URL(string: "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe"),
        installerFileName: "SteamSetup.exe",
        installerArguments: ["/S"],
        program: RecipeProgram(
            name: "Steam",
            path: "drive_c/Program Files (x86)/Steam/steam.exe",
            // Steam's own window hangs under msync, while games gain from it.
            options: ProgramOptions(environment: ["WINEMSYNC": "0", "WINEESYNC": "0"])),
        notes: [
            "The installer is quick, but Steam’s first start downloads and unpacks the full client. That takes 15 to 25 minutes and can look frozen; let it finish.",
            "Leave “GPU accelerated rendering in web views” on in Steam’s Interface settings, or its window stays black.",
            "Games that need kernel anti-cheat (for example GTA Online) do not run under Wine.",
        ])

    public static let all = [rockstar, steam]

    public static func named(_ id: String) -> Recipe? { all.first { $0.id == id.lowercased() } }
}

/// Applies a recipe to a bottle: settings, registry values, then the vendor's installer.
public struct RecipeRunner: Sendable {
    public var controller: WineController
    public var downloads: URL

    public init(controller: WineController, downloads: URL) {
        self.controller = controller
        self.downloads = downloads
    }

    /// Writes the recipe's settings and registry values. Returns the changed bottle (the caller saves it).
    public func prepare(
        _ recipe: Recipe, bottle: Bottle, output: WineController.Output? = nil
    ) async throws -> Bottle {
        let engine = controller.engine(for: bottle)
        if recipe.needsEngine && bottle.settings.engineID == nil {
            throw ProcessError("\(recipe.title) needs a gaming bottle. Create a new bottle and choose “Games”.")
        }
        var updated = bottle
        if let graphics = recipe.graphics, engine?.supports(graphics) == true {
            updated.settings.graphics = graphics
        }
        if let msync = recipe.msync { updated.settings.msync = msync }
        if let program = recipe.program, !program.options.isEmpty {
            for path in [program.path] + program.otherPaths {
                let key = ProgramOptions.key(forFile: bottle.url.appendingPathComponent(path), in: bottle.prefix)
                if updated.settings.programOptions[key] == nil { updated.settings.programOptions[key] = program.options }
            }
        }
        for entry in recipe.registry {
            let r = try await controller.run(updated, [
                "reg", "add", entry.key, "/v", entry.name, "/t", entry.type, "/d", entry.data, "/f",
            ], timeout: 120, output: output)
            guard r.succeeded else {
                throw ProcessError("Could not write the registry value \(entry.name) (exit code \(r.status)).")
            }
        }
        return updated
    }

    /// Downloads the vendor's installer and returns where it was saved.
    public func downloadInstaller(_ recipe: Recipe) async throws -> URL? {
        guard let url = recipe.installerURL else { return nil }
        guard url.scheme == "https" else { throw ProcessError("The installer address is not secure (https).") }
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let file = downloads.appendingPathComponent(recipe.installerFileName)
        let partial = downloads.appendingPathComponent(recipe.installerFileName + ".part")
        try? FileManager.default.removeItem(at: partial)
        let r = try await ProcessRunner.runAsync(
            URL(fileURLWithPath: "/usr/bin/curl"),
            ["-fL", "--retry", "3", "--silent", "--show-error", "-o", partial.path, url.absoluteString],
            timeout: 1800)
        guard r.succeeded else {
            try? FileManager.default.removeItem(at: partial)
            throw ProcessError("Downloading \(recipe.title) failed: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: partial, to: file)
        return file
    }
}
