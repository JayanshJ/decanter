import DecanterCore
import SwiftUI

struct BottleDetailView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    var body: some View {
        @Bindable var model = model
        if let bottle = model.bottle(bottleID) {
            VStack(spacing: 0) {
                BottleHeader(bottle: bottle)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
                Picker("Section", selection: $model.detailTab) {
                    ForEach(DetailTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.systemImage).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
                .padding(.bottom, 10)
                .accessibilityLabel("Bottle section")
                Divider()
                Group {
                    switch model.detailTab {
                    case .programs: ProgramsView(bottleID: bottleID)
                    case .tools: ToolsView(bottleID: bottleID)
                    case .settings: BottleSettingsView(bottleID: bottleID)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct BottleHeader: View {
    @Environment(AppModel.self) private var model
    let bottle: Bottle

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: IconRenderer.image(size: 96))
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(bottle.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 10) {
                    Label(bottle.settings.windowsVersion.displayName, systemImage: "macwindow")
                    Label("Created \(bottle.settings.created.formatted(date: .abbreviated, time: .omitted))",
                          systemImage: "calendar")
                    let count = model.programs[bottle.id]?.count ?? 0
                    Label("\(count) program\(count == 1 ? "" : "s")", systemImage: "square.grid.2x2")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
            Spacer()
            if let busy = model.busy[bottle.id] {
                ProgressView().controlSize(.small)
                Text(busy).foregroundStyle(.secondary)
            }
            Button("Run Program…") { model.pickAndRun(in: bottle.id) }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy[bottle.id] != nil)
                .accessibilityHint("Choose an .exe or .msi file to run in this bottle")
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Programs

struct ProgramsView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID
    @State private var selection: InstalledProgram.ID?
    @State private var dropTargeted = false
    @State private var showSecondary = false

    var body: some View {
        let all = model.programs[bottleID] ?? []
        let pinnedIDs = model.bottle(bottleID)?.settings.pinnedPrograms ?? []
        let pinned = pinnedIDs.compactMap { id in all.first { $0.id == id } }
        let others = all.filter { !pinnedIDs.contains($0.id) && (showSecondary || !$0.isSecondary) }
        let hiddenCount = all.filter { !pinnedIDs.contains($0.id) && $0.isSecondary }.count
        let sessions = model.sessions(for: bottleID)

        List(selection: $selection) {
            if !sessions.isEmpty {
                Section("Running") {
                    ForEach(sessions) { session in
                        SessionRow(session: session)
                    }
                }
            }
            if !pinned.isEmpty {
                Section("Pinned") {
                    ForEach(pinned) { p in ProgramRow(program: p, bottleID: bottleID, pinned: true).tag(p.id) }
                }
            }
            Section {
                if others.isEmpty && pinned.isEmpty {
                    EmptyProgramsRow(bottleID: bottleID)
                } else {
                    ForEach(others) { p in ProgramRow(program: p, bottleID: bottleID, pinned: false).tag(p.id) }
                }
            } header: {
                HStack {
                    Text("Installed Programs")
                    Spacer()
                    if hiddenCount > 0 {
                        Toggle("Show uninstallers and help", isOn: $showSecondary)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                    }
                    Button { model.refreshPrograms(bottleID) } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
                    .help("Look for newly installed programs (⌘R)")
                }
            }
            WindowsProcessesSection(bottleID: bottleID)
        }
        .contextMenu(forSelectionType: InstalledProgram.ID.self) { ids in
            if let id = ids.first, let p = all.first(where: { $0.id == id }) {
                Button("Open") { model.run(program: p, in: bottleID) }
                Button(model.isPinned(p, in: bottleID) ? "Unpin" : "Pin") { model.togglePin(p, in: bottleID) }
                Button("Launch Options…") { model.editLaunchOptions(p, in: bottleID) }
                Divider()
                if let target = p.target { Button("Show Program in Finder") { model.revealInFinder(target) } }
                Button("Show Shortcut in Finder") { model.revealInFinder(p.shortcut) }
            }
        } primaryAction: { ids in
            if let id = ids.first, let p = all.first(where: { $0.id == id }) { model.run(program: p, in: bottleID) }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.08)))
                    .overlay(Label("Drop to run in this bottle", systemImage: "arrow.down.app")
                        .font(.title3.weight(.medium)))
                    .padding(8)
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

struct EmptyProgramsRow: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.down.app")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("No programs installed yet")
                    .font(.headline)
                Text("Drag an installer (.exe or .msi) here, or choose Run Program… Installed programs appear here from the bottle’s Start Menu.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

struct ProgramRow: View {
    @Environment(AppModel.self) private var model
    let program: InstalledProgram
    let bottleID: UUID
    let pinned: Bool

    var body: some View {
        HStack(spacing: 10) {
            LetterTile(text: program.name, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(program.name).lineLimit(1)
                Text(program.windowsTarget ?? program.shortcut.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if !model.options(for: program, in: bottleID).isEmpty {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(.secondary)
                    .help("This program has its own launch options")
                    .accessibilityHidden(true)
            }
            if !program.group.isEmpty {
                Text(program.group)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Image(systemName: pinned ? "pin.fill" : "pin")
                .foregroundStyle(pinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .onTapGesture { model.togglePin(program, in: bottleID) }
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(program.name)\(pinned ? ", pinned" : "")")
        .accessibilityHint("Double-click or press Return to open")
        .accessibilityAction(named: pinned ? "Unpin" : "Pin") {
            model.togglePin(program, in: bottleID)
        }
        .accessibilityAction(named: "Launch Options") {
            model.editLaunchOptions(program, in: bottleID)
        }
    }
}

struct SessionRow: View {
    @Environment(AppModel.self) private var model
    let session: RunSession

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: session.isRunning ? "circle.fill" : "checkmark.circle")
                .font(.system(size: session.isRunning ? 8 : 13))
                .foregroundStyle(session.isRunning ? .green : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title).lineLimit(1)
                if session.isRunning {
                    Text("Running since \(session.startDate.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Finished (exit code \(session.exitCode ?? 0))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if session.isRunning {
                Button("Stop") { model.stop(session) }
                    .accessibilityLabel("Stop \(session.title)")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Windows processes reported by tasklist, including ones started by installers or launchers.
struct WindowsProcessesSection: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID
    @State private var expanded = false

    var body: some View {
        Section(isExpanded: $expanded) {
            let list = model.windowsProcesses[bottleID] ?? []
            if list.isEmpty {
                Text("No Windows programs are running in this bottle.")
                    .foregroundStyle(.secondary)
            }
            ForEach(list) { p in
                HStack {
                    Text(p.name)
                    Text("PID \(p.pid)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("End") { model.endWindowsProcess(p, in: bottleID) }
                        .accessibilityLabel("End \(p.name)")
                }
            }
            Button("Refresh List") { model.refreshWindowsProcesses(bottleID) }
                .buttonStyle(.link)
        } header: {
            Text("All Windows Processes")
        }
        .onChange(of: expanded) { _, open in if open { model.refreshWindowsProcesses(bottleID) } }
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
                        ForEach(engine.supportedGraphics) { Text($0.displayName).tag(GraphicsMode?.some($0)) }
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
