import AppKit
import DecanterCore
import Foundation

/// Epic Games: what the screen asks the model to do.
extension AppModel {
    var epicClient: EpicClient { EpicClient(dataRoot: dataRoot) }

    func openEpic(_ bottleID: UUID) {
        epicTarget = EpicTarget(bottleID: bottleID)
    }

    /// Reads everything the screen shows. The library itself is only read once unless asked again.
    func epicRefresh(reloadLibrary: Bool = false) async {
        let client = epicClient
        epic.isSetUp = client.isSetUp
        guard epic.isSetUp else { return }
        epic.account = await client.status().account
        guard epic.account != nil else {
            epic.games = []
            return
        }
        epicPoll()
        // The client is slow to start, so the two readings run side by side.
        async let installed: Void = epicReloadInstalled()
        if epic.games.isEmpty || reloadLibrary {
            epic.working = "Reading your Epic library…"
            do {
                epic.games = try await client.library(refresh: reloadLibrary)
                epic.message = nil
                // Remembered so the bottle's games show titles and covers without asking Epic again.
                try? EpicCatalogCache(client: client).save(epic.games)
            } catch {
                epic.message = error.localizedDescription
            }
            epic.working = nil
        }
        await installed
        epicPoll()
    }

    func epicReloadInstalled() async {
        guard let list = try? await epicClient.installed() else { return }
        epic.installed = Dictionary(list.map { ($0.appName, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Cheap: reads the end of each download's log. Called every couple of seconds while the screen is open.
    func epicPoll() {
        let client = epicClient
        let files = (try? FileManager.default.contentsOfDirectory(atPath: client.downloads.path)) ?? []
        var states: [String: EpicDownloadState] = [:]
        for file in files where file.hasSuffix(".log") {
            let appName = String(file.dropLast(4))
            states[appName] = client.downloadState(appName)
        }
        let justFinished = states.contains { name, state in
            state == .finished && epic.installed[name] == nil && epic.downloads[name] != .finished
        }
        if states != epic.downloads { epic.downloads = states }
        if justFinished {
            addLog("Epic Games", .info, "A download finished")
            Task { await epicReloadInstalled() }
            for b in bottles { refreshLibrary(b.id) }
        }
    }

    func epicSetUp() {
        guard !screenshotMode, epic.working == nil else { return }
        epic.working = "Downloading the Epic client…"
        epic.message = nil
        Task {
            do {
                try await epicClient.setUp()
                addLog("Epic Games", .info, "Set up Legendary \(EpicClient.version), checksum verified")
            } catch {
                epic.message = error.localizedDescription
            }
            epic.working = nil
            await epicRefresh()
        }
    }

    func epicOpenSignInPage() {
        NSWorkspace.shared.open(EpicClient.signInURL)
    }

    func epicSignIn(pasted: String) {
        guard !screenshotMode, epic.working == nil else { return }
        epic.working = "Signing in…"
        epic.message = nil
        Task {
            do {
                let account = try await epicClient.signIn(pasted: pasted)
                addLog("Epic Games", .info, "Signed in as \(account)")
            } catch {
                epic.message = error.localizedDescription
            }
            epic.working = nil
            await epicRefresh()
        }
    }

    func epicSignOut() {
        guard !screenshotMode else { return }
        Task {
            try? await epicClient.signOut()
            epic.account = nil
            epic.games = []
            addLog("Epic Games", .info, "Signed out")
        }
    }

    func epicSize(of game: EpicGame) async throws -> EpicSize {
        try await epicClient.size(of: game.appName)
    }

    /// Where a bottle keeps Epic games: `C:\Games`.
    func epicFolder(in bottleID: UUID) -> URL? {
        bottle(bottleID)?.prefix.appendingPathComponent("drive_c/Games", isDirectory: true)
    }

    func epicInstall(_ game: EpicGame, in bottleID: UUID) {
        // A download that was started before carries on in the folder it was started into.
        guard !screenshotMode, let b = bottle(bottleID),
              let folder = epicClient.recordedBasePath(game.appName) ?? epicFolder(in: bottleID) else { return }
        do {
            try epicClient.startInstall(appName: game.appName, basePath: folder)
            let owner = bottles.first { folder.path.hasPrefix($0.url.path + "/") }?.name ?? b.name
            addLog("Epic Games", .info, "Downloading \(game.title) into “\(owner)”. It keeps going if you close Decanter.")
            epic.message = nil
        } catch {
            epic.message = error.localizedDescription
        }
        epicPoll()
    }

    func epicStop(_ game: EpicGame) {
        guard !screenshotMode else { return }
        Task {
            await epicClient.stopInstall(game.appName)
            addLog("Epic Games", .info, "Stopped downloading \(game.title). Resume continues where it left off.")
            epicPoll()
        }
    }

    /// The bottle a game's files are in, or the one the screen was opened from.
    func epicBottle(for game: EpicGame, fallback: UUID) -> UUID {
        guard let path = epic.installed[game.appName]?.installPath else { return fallback }
        return bottles.first { path.hasPrefix($0.url.path + "/") }?.id ?? fallback
    }

    func epicPlay(_ game: EpicGame, in bottleID: UUID) {
        guard !screenshotMode, epic.working == nil else { return }
        let target = epicBottle(for: game, fallback: bottleID)
        epic.working = "Starting \(game.title)…"
        epic.message = nil
        // Shown under the bottle's name too, for a game started from the shelf.
        let showsBusy = busy[target] == nil
        if showsBusy { busy[target] = epic.working }
        Task {
            do {
                let details = try await epicClient.launchDetails(appName: game.appName)
                if showsBusy { busy[target] = nil }
                epic.working = nil
                epicTarget = nil
                await launch(target, title: game.title, logArguments: false) { controller, bottle, output in
                    try controller.start(bottle, epic: details, companion: game.companion, needed: game.neededArguments, output: output)
                }
            } catch {
                if showsBusy { busy[target] = nil }
                epic.working = nil
                epic.message = error.localizedDescription
                // Started from the games shelf, with the Epic screen closed: say it where it is seen.
                if epicTarget == nil { errorMessage = error.localizedDescription }
                addLog(game.title, .stderr, error.localizedDescription)
            }
        }
    }
}
