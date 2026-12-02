import DecanterCore
import SwiftUI

struct BottleDetailView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    var body: some View {
        if model.bottle(bottleID) != nil {
            switch model.detailTab {
            case .programs: ProgramsView(bottleID: bottleID)
            case .settings: BottleSettingsView(bottleID: bottleID)
            }
        }
    }
}

// MARK: - Programs

struct ProgramsView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID
    @State private var dropTargeted = false
    @State private var showSecondary = false

    private let columns = [GridItem(.adaptive(minimum: 118, maximum: 150), spacing: 14, alignment: .top)]
    private let gameColumns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 18, alignment: .top)]

    var body: some View {
        let games = model.libraryGames(bottleID)
        let onShelf = Set(model.bottle(bottleID)?.settings.libraryPrograms ?? [])
        let all = (model.programs[bottleID] ?? []).filter { !onShelf.contains($0.id) }
        let pinnedIDs = model.bottle(bottleID)?.settings.pinnedPrograms ?? []
        let pinned = pinnedIDs.compactMap { id in all.first { $0.id == id } }
        let others = all.filter { !pinnedIDs.contains($0.id) && (showSecondary || !$0.isSecondary) }
        let hiddenCount = all.filter { !pinnedIDs.contains($0.id) && $0.isSecondary }.count
        let shown = pinned + others
        let sessions = model.sessions(for: bottleID)

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !sessions.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(sessions) { SessionRow(session: $0) }
                    }
                }
                if !games.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle("Games")
                        LazyVGrid(columns: gameColumns, alignment: .leading, spacing: 22) {
                            ForEach(games) { GameCard(game: $0, bottleID: bottleID) }
                        }
                    }
                }
                if shown.isEmpty && games.isEmpty {
                    EmptyBottleView(bottleID: bottleID)
                } else if !shown.isEmpty || hiddenCount > 0 {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle("Programs")
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            ForEach(shown) { p in
                                ProgramTile(program: p, bottleID: bottleID, pinned: pinnedIDs.contains(p.id))
                            }
                        }
                        if hiddenCount > 0 {
                            Button(showSecondary ? "Hide uninstallers and help files"
                                   : "Show uninstallers and help files (\(hiddenCount))") {
                                withAnimation(.snappy) { showSecondary.toggle() }
                            }
                            .buttonStyle(.link)
                            .font(.callout)
                        }
                    }
                }
                if (!shown.isEmpty || !games.isEmpty) && model.isGaming(bottleID) {
                    StoresSection(bottleID: bottleID, title: "Add a game store")
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(0.08)))
                    .overlay(Label("Drop to run in this bottle", systemImage: "arrow.down.app")
                        .font(.title3.weight(.medium)))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let runnable = urls.filter { LaunchKind(fileExtension: $0.pathExtension) != nil }
            guard !runnable.isEmpty else {
                model.errorMessage = "Drop an .exe or .msi file to run it."
                return false
            }
            runnable.forEach { model.run(file: $0, in: bottleID) }
            return true
        } isTargeted: { dropTargeted = $0 }
        .onAppear { model.refreshPrograms(bottleID) }
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

/// What a new bottle shows: one clear thing to do, and for game bottles, the stores to start from.
struct EmptyBottleView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(spacing: 14) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text("Install a Windows program")
                        .font(.title2.weight(.semibold))
                    Text("Drag an installer (.exe or .msi) here, or choose one. Installed programs show up on this page.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { model.pickAndRun(in: bottleID) } label: {
                    Text("Choose Installer…").padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.busy[bottleID] != nil)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .padding(.horizontal, 24)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])))

            if model.isGaming(bottleID) {
                StoresSection(bottleID: bottleID, title: "Or start with a game store")
            }
        }
    }
}

/// One-click set-ups for game stores and launchers. Ones already installed are left out.
struct StoresSection: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID
    let title: String

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 12)]

    var body: some View {
        let recipes = Recipe.all.filter { !model.isInstalled($0, in: bottleID) }
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(recipes) { recipe in
                    StoreCard(title: recipe.title, summary: recipe.summary, systemImage: recipe.systemImage) {
                        model.setUp(recipe, in: bottleID)
                    }
                }
                StoreCard(title: "Epic Games", summary: "Download and play the games you own on Epic",
                          systemImage: "bag.fill") { model.openEpic(bottleID) }
            }
        }
        .disabled(model.busy[bottleID] != nil)
    }
}

struct StoreCard: View {
    let title: String
    let summary: String
    let systemImage: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.tint))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 72, maxHeight: 72, alignment: .leading)
            .background(CardBackground(highlighted: hovering))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Set up \(title)")
        .accessibilityHint(summary)
    }
}

/// The quiet raised surface that cards and tiles share.
struct CardBackground: View {
    var highlighted = false

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: highlighted ? .quaternaryLabelColor : .quinaryLabelColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6)))
    }
}

struct ProgramTile: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let bottleID: UUID
    let pinned: Bool
    @State private var hovering = false

    var body: some View {
        Button { model.run(program: program, in: bottleID) } label: {
            VStack(spacing: 8) {
                LetterTile(text: program.name, size: 56)
                    .overlay(alignment: .topTrailing) {
                        if pinned {
                            Image(systemName: "pin.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.accentColor)
                                .font(.system(size: 16))
                                .offset(x: 6, y: -6)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !model.options(for: program, in: bottleID).isEmpty {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(Circle().fill(.black.opacity(0.55)))
                                .offset(x: 5, y: 5)
                                .help("Has its own launch options")
                        }
                    }
                Text(program.name)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .quaternaryLabelColor).opacity(hovering ? 1 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(program.windowsTarget ?? program.name)
        .contextMenu {
            Button("Open") { model.run(program: program, in: bottleID) }
            Button(pinned ? "Unpin" : "Pin to Top") { model.togglePin(program, in: bottleID) }
            Button("Show with Games") { model.toggleLibrary(program, in: bottleID) }
            Button("Launch Options…") { model.editLaunchOptions(program, in: bottleID) }
            Divider()
            if let target = program.target { Button("Show Program in Finder") { model.revealInFinder(target) } }
            Button("Show Shortcut in Finder") { model.revealInFinder(program.shortcut) }
        }
        .accessibilityLabel("\(program.name)\(pinned ? ", pinned" : "")")
        .accessibilityHint("Opens the program")
        .accessibilityAction(named: pinned ? "Unpin" : "Pin") { model.togglePin(program, in: bottleID) }
        .accessibilityAction(named: "Launch Options") { model.editLaunchOptions(program, in: bottleID) }
    }
}

/// A program started from the app: running, or finished with a problem.
struct SessionRow: View {
    @Environment(AppModel.self) private var model
    let session: RunSession

    var body: some View {
        let failed = session.endedWithCode
        HStack(spacing: 12) {
            Group {
                if session.isRunning {
                    ProgressView().controlSize(.small)
                } else if failed {
                    Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title).font(.body.weight(.medium)).lineLimit(1)
                Text(status(failed: failed)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if session.isRunning {
                Button("Stop") { model.stop(session) }
                    .accessibilityLabel("Stop \(session.title)")
            } else {
                if failed {
                    Button("Show Log") { model.showLog = true }
                }
                Button { model.dismiss(session) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(CardBackground())
        .accessibilityElement(children: .contain)
    }

    private func status(failed: Bool) -> String {
        if session.isRunning { return "Running since \(session.startDate.formatted(date: .omitted, time: .shortened))" }
        if failed { return "Ended with code \(session.exitCode ?? 0). If something went wrong, the log has Wine’s details." }
        return session.stopRequested ? "Stopped" : "Finished"
    }
}

/// A coloured square with a program's first letter, standing in for its icon.
struct LetterTile: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let hue = Double(abs(text.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }) % 360) / 360
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(hue: hue, saturation: 0.55, brightness: 0.85),
                         Color(hue: hue, saturation: 0.7, brightness: 0.6)],
                startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(
                Text(String(text.first(where: { $0.isLetter || $0.isNumber }) ?? "?").uppercased())
                    .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// Extra arguments and a graphics choice for one program.
struct LaunchOptionsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: LaunchOptionsTarget
    @State private var arguments = ""
    @State private var graphics: GraphicsMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Launch Options").font(.title3.weight(.semibold))
                Text(target.programName).font(.callout).foregroundStyle(.secondary)
            }
            Form {
                TextField("Extra arguments", text: $arguments, prompt: Text("for example -nobattleye"))
                    .font(.body.monospaced())
                    .accessibilityLabel("Extra arguments")
                if let engine = model.engine(for: target.bottleID) {
                    Picker("Graphics", selection: $graphics) {
                        Text("Same as the bottle").tag(GraphicsMode?.none)
                        ForEach(model.graphicsChoices(engine)) { Text($0.plainName).tag(GraphicsMode?.some($0)) }
                    }
                }
            }
            .formStyle(.columns)
            Text("Arguments are added every time this program is started from \(AppInfo.name).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    var options = model.bottle(target.bottleID)?.settings.programOptions[target.key] ?? ProgramOptions()
                    options.arguments = arguments.trimmingCharacters(in: .whitespaces)
                    options.graphics = graphics
                    model.saveLaunchOptions(options, for: target)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            let saved = model.bottle(target.bottleID)?.settings.programOptions[target.key] ?? ProgramOptions()
            arguments = saved.arguments
            graphics = saved.graphics
        }
    }
}

/// One game on the shelf: its cover, and Play on hover or click.
struct GameCard: View {
    @Environment(AppModel.self) private var model
    let game: LibraryGame
    let bottleID: UUID
    @State private var hovering = false

    var body: some View {
        Button { model.play(game, in: bottleID) } label: {
            VStack(alignment: .leading, spacing: 8) {
                CoverArt(game: game, image: model.covers[game.id])
                    .overlay {
                        ZStack {
                            Color.black.opacity(0.35)
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 46))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.35))
                        }
                        .opacity(hovering ? 1 : 0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08)))
                    .shadow(color: .black.opacity(hovering ? 0.45 : 0.25), radius: hovering ? 10 : 4, y: hovering ? 6 : 2)
                    .scaleEffect(hovering ? 1.025 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(game.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(game.store.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.snappy(duration: 0.18)) { hovering = inside } }
        .onAppear { model.loadCover(game) }
        .help("Play \(game.title)")
        .contextMenu {
            Button("Play") { model.play(game, in: bottleID) }
            switch game.store {
            case .program:
                if let p = model.programs[bottleID]?.first(where: { $0.id == game.key }) {
                    Button("Launch Options…") { model.editLaunchOptions(p, in: bottleID) }
                    Button("Move to Programs") { model.toggleLibrary(p, in: bottleID) }
                }
            case .epic:
                Button("Open Epic Games…") { model.openEpic(bottleID) }
            case .steam:
                EmptyView()
            }
        }
        .accessibilityLabel("\(game.title), from \(game.store.displayName)")
        .accessibilityHint("Starts the game")
    }
}

/// A game's cover, or a drawn one with its title while there is none.
struct CoverArt: View {
    let game: LibraryGame
    let image: NSImage?

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    drawn
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private var drawn: some View {
        let hue = Double(abs(game.title.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }) % 360) / 360
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(hue: hue, saturation: 0.55, brightness: 0.55),
                         Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.22)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 34))
                .foregroundStyle(.white.opacity(0.18))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(14)
            Text(game.title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(3)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                .padding(12)
        }
    }
}
