import AppKit
import DecanterCore
import Foundation

/// The games shelf: what the Programs page asks the model to do.
extension AppModel {
    /// Reads a bottle's games: Steam's files straight away, Epic's installed games through its client.
    func refreshLibrary(_ id: UUID) {
        guard !refreshProgramsDisabled, let b = bottle(id) else { return }
        let client = epicClient
        Task.detached(priority: .userInitiated) {
            let steam = SteamLibrary.games(in: b)
            await MainActor.run { [weak self] in self?.found(steam, from: .steam, in: id) }
            guard client.isSetUp else {
                await MainActor.run { [weak self] in self?.found([], from: .epic, in: id) }
                return
            }
            // When the client does not answer, the games shown last time stay on the shelf.
            guard let installed = try? await client.installed() else { return }
            let epic = EpicCatalogCache.games(installed: installed, catalog: EpicCatalogCache(client: client).load(), in: b)
            await MainActor.run { [weak self] in self?.found(epic, from: .epic, in: id) }
        }
    }

    private func found(_ games: [LibraryGame], from store: LibraryGame.Store, in id: UUID) {
        guard !refreshProgramsDisabled else { return }
        let updated = (storeGames[id] ?? []).filter { $0.store != store } + games
        if updated != storeGames[id] { storeGames[id] = updated }
    }

    /// Everything on the bottle's shelf: store games and the programs the person added.
    func libraryGames(_ id: UUID) -> [LibraryGame] {
        let all = programs[id] ?? []
        let picked = (bottle(id)?.settings.libraryPrograms ?? []).compactMap { key in
            all.first { $0.id == key }.map { LibraryGame(store: .program, key: key, title: $0.name) }
        }
        return LibraryGame.sorted((storeGames[id] ?? []) + picked)
    }

    func isInLibrary(_ program: InstalledProgram, in id: UUID) -> Bool {
        bottle(id)?.settings.libraryPrograms.contains(program.id) ?? false
    }

    func toggleLibrary(_ program: InstalledProgram, in id: UUID) {
        update(id) { s in
            if let i = s.libraryPrograms.firstIndex(of: program.id) { s.libraryPrograms.remove(at: i) }
            else { s.libraryPrograms.append(program.id) }
        }
    }

    func play(_ game: LibraryGame, in id: UUID) {
        guard !screenshotMode, let b = bottle(id) else { return }
        switch game.store {
        case .program:
            if let p = programs[id]?.first(where: { $0.id == game.key }) { run(program: p, in: id) }
        case .steam:
            let steam = SteamLibrary.steamExe(in: b)
            guard FileManager.default.fileExists(atPath: steam.path) else {
                errorMessage = "Steam is not installed in “\(b.name)” any more."
                return
            }
            // Steam starts the game itself, or hands it to the Steam that is already open.
            Task {
                await launch(id, title: game.title) { controller, bottle, output in
                    try controller.start(bottle, file: steam, arguments: ["-applaunch", game.key], output: output)
                }
            }
        case .epic:
            Task {
                // The maker decides whether a game needs its own launcher next to it (Rockstar's),
                // so a game Decanter knows nothing about yet is looked up first.
                var known = EpicCatalogCache(client: epicClient).load()[game.key]
                    ?? epic.games.first { $0.appName == game.key }
                if known == nil, let games = try? await epicClient.library() {
                    try? EpicCatalogCache(client: epicClient).save(games)
                    known = games.first { $0.appName == game.key }
                }
                epicPlay(known ?? EpicGame(appName: game.key, title: game.title, developer: ""), in: id)
            }
        }
    }

    /// Fetches a game's cover from its store once and keeps it on disk. Screenshots never fetch.
    func loadCover(_ game: LibraryGame) {
        guard !screenshotMode || screenshotFetchesCovers, covers[game.id] == nil, coverAttempts.insert(game.id).inserted else { return }
        let urls = [game.cover, game.fallbackCover].compactMap { $0 }.filter { $0.scheme == "https" }
        let name = game.id.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let file = dataRoot.appendingPathComponent("Covers", isDirectory: true)
            .appendingPathComponent(String(name) + ".img")
        Task.detached(priority: .utility) {
            var data = try? Data(contentsOf: file)
            if data == nil {
                for url in urls {
                    guard let (d, response) = try? await URLSession.shared.data(from: url),
                          (response as? HTTPURLResponse)?.statusCode == 200, NSImage(data: d) != nil else { continue }
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? d.write(to: file, options: .atomic)
                    data = d
                    break
                }
            }
            guard let data else { return }
            await MainActor.run { [weak self] in
                if let image = NSImage(data: data) { self?.covers[game.id] = image }
            }
        }
    }
}
