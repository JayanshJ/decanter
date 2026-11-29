import Foundation

/// `--epic <action>`: Epic Games from the command line.
extension Diagnostics {
    public static let epicUsage = """
        --epic status                              is the Epic client set up, and who is signed in
        --epic setup                               download and verify the Epic client
        --epic login                               sign in; reads the authorization code from standard input
        --epic logout
        --epic list [text]                         Windows games in the library
        --epic installed
        --epic install <game> --bottle <name>      download into the bottle's C:\\Games (resumes if started before)
        --epic progress [game]                     how far downloads are
        --epic stop <game>                         stop a download (it can be resumed)
        --epic run <game> [--bottle <name>]        start an installed game
        """

    static func describe(_ state: EpicDownloadState) -> String {
        switch state {
        case .none: "not downloading"
        case .running(let p):
            String(format: "downloading, %.1f%%", p.fraction * 100)
                + (p.timeLeft.map { ", \($0) left" } ?? "") + (p.speed.map { ", \($0)" } ?? "")
        case .finished: "download finished"
        case .stopped(let why): why.isEmpty ? "stopped" : "stopped (\(why))"
        }
    }

    public static func epic(_ arguments: [String], print say: @escaping Say = { print($0) }) async -> Int32 {
        let client = EpicClient()
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        let action = arguments.first ?? ""
        let subject = arguments.dropFirst().first { !$0.hasPrefix("--") && $0 != value("--bottle") }
        do {
            switch action {
            case "status":
                say("Epic client: \(client.isSetUp ? "set up" : "not set up") (Legendary \(EpicClient.version), in \(client.folder.path))")
                guard client.isSetUp else { return 0 }
                let s = await client.status()
                say(s.signedIn ? "Signed in as \(s.account ?? "")" : "Not signed in")
                return 0

            case "setup":
                try await client.setUp()
                say("The Epic client is set up at \(client.binary.path)")
                return 0

            case "login":
                say("Sign in at \(EpicClient.signInURL.absoluteString) and paste the authorizationCode value, then press Return:")
                guard let pasted = readLine(strippingNewline: true) else { return 64 }
                say("Signed in as \(try await client.signIn(pasted: pasted))")
                return 0

            case "logout":
                try await client.signOut()
                say("Signed out")
                return 0

            case "list":
                let games = try await client.library()
                let shown = subject.map { text in games.filter { $0.title.localizedCaseInsensitiveContains(text) } } ?? games
                for g in shown { say("\(g.title)\t\(g.developer)\t\(g.appName)") }
                say("\(shown.count) of \(games.count) Windows games")
                return 0

            case "installed":
                let games = try await client.installed()
                if games.isEmpty { say("No Epic games are installed yet") }
                for g in games { say("\(g.title)\t\(EpicClient.gigabytes(g.installSize))\t\(g.installPath)") }
                return 0

            case "progress":
                let games = (try? await client.library()) ?? []
                let names = subject.flatMap { EpicClient.find($0, in: games) }.map { [$0.appName] }
                    ?? ((try? FileManager.default.contentsOfDirectory(atPath: client.downloads.path)) ?? [])
                        .filter { $0.hasSuffix(".log") }.map { String($0.dropLast(4)) }
                if names.isEmpty { say("No downloads") }
                for name in names {
                    let title = games.first { $0.appName == name }?.title ?? name
                    say("\(title): \(describe(client.downloadState(name)))")
                }
                return 0

            case "install", "stop", "run":
                guard let subject else { say(epicUsage); return 64 }
                let games = try await client.library()
                guard let game = EpicClient.find(subject, in: games) else {
                    say("No single game matches “\(subject)”. Use --epic list to see titles.")
                    return 1
                }
                if action == "stop" {
                    await client.stopInstall(game.appName)
                    say("\(game.title): \(describe(client.downloadState(game.appName)))")
                    return 0
                }
                if action == "install" {
                    guard let name = value("--bottle"), let (_, bottle) = findBottle(name, say: say) else {
                        say("Say which bottle: --bottle <name>")
                        return 64
                    }
                    let size = try await client.size(of: game.appName)
                    let target = client.recordedBasePath(game.appName)
                        ?? bottle.prefix.appendingPathComponent("drive_c/Games", isDirectory: true)
                    say("\(game.title): \(EpicClient.gigabytes(size.download)) to download, \(EpicClient.gigabytes(size.disk)) on disk")
                    if let free = EpicClient.freeSpace(at: target), free < size.disk {
                        say("Not enough free space: \(EpicClient.gigabytes(free)) free.")
                        return 1
                    }
                    try client.startInstall(appName: game.appName, basePath: target)
                    say("Download started in the background. Check it with --epic progress")
                    return 0
                }
                // run
                guard let installed = try await client.installed().first(where: { $0.appName == game.appName }) else {
                    say("\(game.title) is not installed (\(describe(client.downloadState(game.appName))))")
                    return 1
                }
                let store = BottleStore(dataRoot: AppInfo.defaultDataRoot())
                let bottles = store.list()
                let chosen = value("--bottle").flatMap { name in bottles.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
                    ?? bottles.first { installed.installPath.hasPrefix($0.url.path + "/") }
                guard let bottle = chosen else {
                    say("Say which bottle to run it in: --bottle <name>")
                    return 64
                }
                let launch = try await client.launchDetails(appName: game.appName)
                say("Starting \(game.title) in “\(bottle.name)” (\(launch.executable.lastPathComponent))")
                let process = try defaultController().start(bottle, epic: launch, companion: game.companion, needed: game.neededArguments) { _, line in say(line) }
                return await process.waitAsync()

            default:
                say(epicUsage)
                return 64
            }
        } catch {
            say(error.localizedDescription)
            return 1
        }
    }
}
