import DecanterCore
import SwiftUI

struct BottleSettingsView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID
    @AppStorage("showAdvancedSettings") private var showAdvanced = false

    private func binding<T>(_ keyPath: WritableKeyPath<BottleSettings, T>, default value: T) -> Binding<T> {
        Binding(
            get: { model.bottle(bottleID)?.settings[keyPath: keyPath] ?? value },
            set: { new in model.update(bottleID) { $0[keyPath: keyPath] = new } })
    }

    var body: some View {
        if let bottle = model.bottle(bottleID) {
            Form {
                Section {
                    LabeledContent("Name") {
                        HStack {
                            Text(bottle.name)
                            Button("Rename…") { model.beginRename(bottle) }
                        }
                    }
                    Picker("Windows version", selection: binding(\.windowsVersion, default: .windows10)) {
                        ForEach(WindowsVersion.allCases) { Text($0.displayName).tag($0) }
                    }
                    Toggle(isOn: binding(\.retinaMode, default: false)) {
                        Text("Sharper text (Retina)")
                        Text("Some older programs look small with this on.")
                    }
                } footer: {
                    if bottle.settings.needsRegistryUpdate {
                        Label("Applied the next time a program starts.", systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let engine = model.engine(for: bottleID) {
                    Section {
                        Picker(selection: binding(\.graphics, default: .wineDefault)) {
                            ForEach(model.graphicsChoices(engine)) { Text($0.plainName).tag($0) }
                        } label: {
                            Text("Graphics")
                            Text(bottle.settings.graphics.summary)
                        }
                        Toggle(isOn: binding(\.showFPS, default: false)) {
                            Text("Show FPS counter")
                            Text("Apple’s Metal overlay in the corner of a game: frame rate and frame time.")
                        }
                        LabeledContent {
                            Button("Test") { model.testGraphics(bottleID) }
                                .disabled(model.busy[bottleID] != nil)
                        } label: {
                            Text("Check that games can draw")
                            Text(model.graphicsResults[bottleID] ?? "Draws a small test picture in this bottle and checks it.")
                        }
                    } header: {
                        Text("Games")
                    } footer: {
                        Text("Changes apply to programs started afterwards. If something is still running, choose More › Quit All Programs first.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if let missing = bottle.settings.engineID {
                    Section("Games") {
                        Label("This bottle needs the gaming engine “\(missing)”, which is not installed. Download it in \(AppInfo.name) › Settings.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                if model.controller != nil, bottle.settings.engineID == nil || model.engine(for: bottleID) != nil {
                    Section {
                        ForEach(GameAddOn.all) { addOn in
                            LabeledContent {
                                if model.isInstalled(addOn, in: bottleID) {
                                    Label("Installed", systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else {
                                    Button("Install") { model.installAddOn(addOn, in: bottleID) }
                                        .disabled(model.busy[bottleID] != nil)
                                        .accessibilityLabel("Install \(addOn.title)")
                                }
                            } label: {
                                Text(addOn.title)
                                Text("\(addOn.summary) \(addOn.downloadSize / 1_048_576) MB download.")
                            }
                        }
                    } header: {
                        Text("Add-ons")
                    } footer: {
                        Text("Downloaded from Microsoft and checked before they are installed. Progress shows under the bottle’s name.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle("Show advanced settings", isOn: $showAdvanced.animation(.snappy))
                }

                if showAdvanced {
                    Section("Details") {
                        if let engine = model.engine(for: bottleID) {
                            LabeledContent("Engine", value: engine.name)
                        }
                        LabeledContent("Created", value: bottle.settings.created.formatted(date: .long, time: .shortened))
                        LabeledContent("Location") {
                            HStack {
                                Text((bottle.url.path as NSString).abbreviatingWithTildeInPath)
                                    .lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled)
                                Button("Show") { model.revealInFinder(bottle.url) }
                                    .accessibilityLabel("Show bottle in Finder")
                            }
                        }
                    }
                    Section("Performance") {
                        Toggle(isOn: binding(\.esync, default: false)) {
                            Text("Esync")
                            Text("Faster thread syncing using event files. Only Wine builds that support it use this.")
                        }
                        Toggle(isOn: binding(\.msync, default: false)) {
                            Text("Msync")
                            Text("Faster thread syncing using macOS kernel messages. Only Wine builds that support it use this.")
                        }
                    }
                    EnvironmentSection(bottleID: bottleID)
                    DLLOverridesSection(bottleID: bottleID)
                }

                Section {
                    HStack {
                        Button("Duplicate Bottle") { Task { await model.duplicate(bottle) } }
                        Spacer()
                        Button(role: .destructive) { model.deleting = bottle } label: {
                            Text("Delete Bottle…").foregroundStyle(.red)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }
}

struct EnvironmentSection: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    var body: some View {
        let entries = model.bottle(bottleID)?.settings.environment ?? []
        Section {
            if entries.isEmpty {
                Text("None. Variables added here are set for every program started in this bottle.")
                    .foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                HStack {
                    TextField("Name", text: field(entry.id, \.key))
                        .font(.body.monospaced())
                        .frame(maxWidth: 220)
                        .accessibilityLabel("Variable name")
                    Text("=").foregroundStyle(.secondary)
                    TextField("Value", text: field(entry.id, \.value))
                        .font(.body.monospaced())
                        .accessibilityLabel("Value of \(entry.key.isEmpty ? "variable" : entry.key)")
                    if !entry.key.isEmpty && !WineEnvironment.isValidKey(entry.key) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                            .help("Names can use letters, digits and underscores only; this one is skipped.")
                            .accessibilityLabel("Invalid name, skipped")
                    }
                    Button { model.update(bottleID) { $0.environment.removeAll { $0.id == entry.id } } } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(entry.key.isEmpty ? "variable" : entry.key)")
                }
                .labelsHidden()
            }
        } header: {
            HStack {
                Text("Environment Variables")
                Spacer()
                Button { model.update(bottleID) { $0.environment.append(EnvironmentEntry(key: "", value: "")) } } label: {
                    Label("Add Variable", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func field(_ id: UUID, _ keyPath: WritableKeyPath<EnvironmentEntry, String>) -> Binding<String> {
        Binding(
            get: { model.bottle(bottleID)?.settings.environment.first { $0.id == id }?[keyPath: keyPath] ?? "" },
            set: { v in
                model.update(bottleID) { s in
                    if let i = s.environment.firstIndex(where: { $0.id == id }) { s.environment[i][keyPath: keyPath] = v }
                }
            })
    }
}

struct DLLOverridesSection: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    var body: some View {
        let overrides = model.bottle(bottleID)?.settings.dllOverrides ?? []
        Section {
            if overrides.isEmpty {
                Text("None. Use an override when a program needs its own copy of a Windows library.")
                    .foregroundStyle(.secondary)
            }
            ForEach(overrides) { o in
                HStack {
                    TextField("Library, e.g. d3d9", text: dllName(o.id))
                        .font(.body.monospaced())
                        .accessibilityLabel("Library name")
                    Picker("Load", selection: dllMode(o.id)) {
                        ForEach(DLLOverrideMode.allCases) { Text($0.displayName).tag($0) }
                    }
                    .frame(maxWidth: 220)
                    .accessibilityLabel("How to load \(o.dll.isEmpty ? "the library" : o.dll)")
                    Button { model.update(bottleID) { $0.dllOverrides.removeAll { $0.id == o.id } } } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove override for \(o.dll.isEmpty ? "library" : o.dll)")
                }
                .labelsHidden()
            }
        } header: {
            HStack {
                Text("DLL Overrides")
                Spacer()
                Button {
                    model.update(bottleID) { $0.dllOverrides.append(DLLOverride(dll: "", mode: .nativeThenBuiltin)) }
                } label: {
                    Label("Add Override", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
        } footer: {
            if let s = model.bottle(bottleID)?.settings.dllOverrideString {
                Text("Passed to programs as WINEDLLOVERRIDES=\(s)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func dllName(_ id: UUID) -> Binding<String> {
        Binding(
            get: { model.bottle(bottleID)?.settings.dllOverrides.first { $0.id == id }?.dll ?? "" },
            set: { v in
                model.update(bottleID) { s in
                    if let i = s.dllOverrides.firstIndex(where: { $0.id == id }) { s.dllOverrides[i].dll = v }
                }
            })
    }

    private func dllMode(_ id: UUID) -> Binding<DLLOverrideMode> {
        Binding(
            get: { model.bottle(bottleID)?.settings.dllOverrides.first { $0.id == id }?.mode ?? .builtin },
            set: { v in
                model.update(bottleID) { s in
                    if let i = s.dllOverrides.firstIndex(where: { $0.id == id }) { s.dllOverrides[i].mode = v }
                }
            })
    }
}

extension GraphicsMode {
    /// The name shown in settings; the technical one stays in the log and the launch options.
    var plainName: String {
        switch self {
        case .dxmt: "Metal (DXMT, recommended)"
        case .dxvk: "Vulkan (DXVK)"
        case .wineDefault: "Basic (Wine’s own)"
        case .d3dmetal: "Apple D3DMetal (DirectX 12)"
        }
    }
}
