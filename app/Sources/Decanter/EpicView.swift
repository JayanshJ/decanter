import DecanterCore
import SwiftUI

/// A download the person is about to confirm.
private struct EpicOffer: Identifiable {
    var game: EpicGame
    var size: EpicSize
    var free: Int64?
    var id: String { game.appName }
    var fits: Bool { free.map { $0 > size.disk } ?? true }
}

/// Sign in to Epic, then download and play the Windows games in the library.
struct EpicSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bottleID: UUID
    @State private var search = ""
    @State private var code = ""
    @State private var offer: EpicOffer?
    @State private var sizing: String?

    private var epic: EpicState { model.epic }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            Group {
                if !epic.isSetUp {
                    setUp
                } else if epic.account == nil {
                    signIn
                } else {
                    library
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            footer
        }
        .frame(width: 660, height: 600)
        .task {
            await model.epicRefresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                model.epicPoll()
            }
        }
        .alert(item: $offer) { offer in
            let text = "\(EpicClient.gigabytes(offer.size.download)) to download, \(EpicClient.gigabytes(offer.size.disk)) on disk."
                + (offer.free.map { " This Mac has \(EpicClient.gigabytes($0)) free." } ?? "")
            if offer.fits {
                return Alert(
                    title: Text("Download \(offer.game.title)?"),
                    message: Text(text + " The download keeps going if you close Decanter, and can be stopped and resumed."),
                    primaryButton: .default(Text("Download")) { model.epicInstall(offer.game, in: bottleID) },
                    secondaryButton: .cancel())
            }
            return Alert(
                title: Text("Not enough free space"),
                message: Text(text + " Free up some space and try again."),
                dismissButton: .default(Text("OK")))
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "bag")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Epic Games").font(.title3.weight(.semibold))
                Text(epic.account.map { "Signed in as \($0)" } ?? "Download and play the Windows games you own on Epic")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if epic.account != nil {
                Button("Sign Out") { model.epicSignOut() }
            }
        }
        .padding(16)
    }

    private var setUp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Epic’s own launcher does not install games under Wine. Decanter uses Legendary instead, an open-source Epic client that downloads the Windows files directly.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Setting up downloads Legendary \(EpicClient.version) (15 MB) from its GitHub releases and checks it against a pinned checksum. It is free software under the GPL-3.0 licence and runs as a separate program.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Set Up Epic Games") { model.epicSetUp() }
                    .buttonStyle(.borderedProminent)
                    .disabled(epic.working != nil)
                Link("About Legendary", destination: EpicClient.projectURL)
            }
            status
        }
        .padding(20)
    }

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in to Epic").font(.headline)
            Label {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Open Epic’s sign-in page and sign in.")
                    Button("Open Epic Sign-In") { model.epicOpenSignInPage() }
                }
            } icon: { Image(systemName: "1.circle.fill").foregroundStyle(.secondary) }
            Label {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The page then shows a line of text with “authorizationCode”. Copy that 32-character code (or the whole text) and paste it here.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        SecureField("Authorization code", text: $code)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 340)
                            .onSubmit(submitCode)
                            .accessibilityLabel("Epic authorization code")
                        Button("Sign In", action: submitCode)
                            .buttonStyle(.borderedProminent)
                            .disabled(code.isEmpty || epic.working != nil)
                    }
                }
            } icon: { Image(systemName: "2.circle.fill").foregroundStyle(.secondary) }
            Text("The code works once. Decanter passes it to Legendary, which keeps a sign-in token on this Mac only. Sign Out removes it.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            status
        }
        .padding(20)
    }

    private func submitCode() {
        guard !code.isEmpty else { return }
        model.epicSignIn(pasted: code)
        code = ""
    }

    @ViewBuilder private var status: some View {
        if let working = epic.working {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(working).foregroundStyle(.secondary)
            }
        }
        if let message = epic.message {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var shownGames: [EpicGame] {
        let filtered = search.isEmpty ? epic.games : epic.games.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.developer.localizedCaseInsensitiveContains(search)
        }
        func rank(_ g: EpicGame) -> Int {
            if epic.installed[g.appName] != nil { return 0 }
            switch epic.downloads[g.appName] ?? .none {
            case .running, .finished: return 1
            case .stopped: return 2
            case .none: return 3
            }
        }
        return filtered.sorted {
            let (a, b) = (rank($0), rank($1))
            return a != b ? a < b : $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TextField("Search \(epic.games.count) games", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search games")
                Button {
                    Task { await model.epicRefresh(reloadLibrary: true) }
                } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    .disabled(epic.working != nil)
                    .help("Read the library from Epic again")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            if epic.working != nil || epic.message != nil {
                VStack(alignment: .leading, spacing: 6) { status }
                    .padding(.horizontal, 16).padding(.bottom, 8)
            }
            List(shownGames) { game in
                EpicGameRow(game: game, bottleID: bottleID, sizing: sizing == game.appName) { ask(game) }
            }
            .listStyle(.inset)
            .overlay {
                if shownGames.isEmpty && epic.working == nil {
                    Text(search.isEmpty ? "No Windows games in this library" : "No games match “\(search)”")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func ask(_ game: EpicGame) {
        guard sizing == nil else { return }
        sizing = game.appName
        Task {
            do {
                let size = try await model.epicSize(of: game)
                let free = model.epicFolder(in: bottleID).flatMap { EpicClient.freeSpace(at: $0) }
                offer = EpicOffer(game: game, size: size, free: free)
            } catch {
                model.epic.message = error.localizedDescription
            }
            sizing = nil
        }
    }

    private var footer: some View {
        HStack {
            Text("Games are kept in this bottle’s C: drive, in the Games folder.")
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }
}

private struct EpicGameRow: View {
    @Environment(AppModel.self) private var model
    let game: EpicGame
    let bottleID: UUID
    let sizing: Bool
    let install: () -> Void

    var body: some View {
        let installed = model.epic.installed[game.appName]
        let state = model.epic.downloads[game.appName] ?? .none
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(game.title).font(.body.weight(.medium))
                Text(detail(installed: installed, state: state))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2)
                if installed == nil, case .running(let p) = state {
                    ProgressView(value: p.fraction)
                        .accessibilityLabel("Download progress")
                }
            }
            Spacer(minLength: 8)
            controls(installed: installed, state: state)
        }
        .padding(.vertical, 4)
    }

    private func detail(installed: EpicInstalledGame?, state: EpicDownloadState) -> String {
        if let installed {
            let size = installed.installSize > 0 ? " · \(EpicClient.gigabytes(installed.installSize))" : ""
            let needs = game.developer.localizedCaseInsensitiveContains("Rockstar")
                ? " · needs the Rockstar Games Launcher in the same bottle" : ""
            return "Installed\(size)\(needs)"
        }
        switch state {
        case .running(let p):
            return String(format: "Downloading · %.1f%%", p.fraction * 100)
                + (p.timeLeft.map { " · \($0) left" } ?? "") + (p.speed.map { " · \($0)" } ?? "")
        case .finished: return "Finishing…"
        case .stopped: return "Download stopped. Resume continues where it left off."
        case .none: return game.developer
        }
    }

    @ViewBuilder private func controls(installed: EpicInstalledGame?, state: EpicDownloadState) -> some View {
        if installed != nil {
            Button("Play") { model.epicPlay(game, in: bottleID) }
                .buttonStyle(.borderedProminent)
                .disabled(model.epic.working != nil)
        } else {
            switch state {
            case .running:
                Button("Stop") { model.epicStop(game) }
            case .finished:
                ProgressView().controlSize(.small)
            case .stopped:
                Button("Resume") { model.epicInstall(game, in: bottleID) }
            case .none:
                if sizing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Install…", action: install)
                }
            }
        }
    }
}
