import DecanterCore
import SwiftUI

struct BottleSettingsView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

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
                } header: {
                    Text("General")
                } footer: {
                    if bottle.settings.needsRegistryUpdate {
                        Label("Changes are applied the next time a program starts in this bottle.",
                              systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let engine = model.engine(for: bottleID) {
                    Section {
                        Picker("Draw Direct3D with", selection: binding(\.graphics, default: .wineDefault)) {
                            ForEach(engine.supportedGraphics) { Text($0.displayName).tag($0) }
                        }
                        Text(bottle.settings.graphics.summary)
                            .font(.callout).foregroundStyle(.secondary)
                        LabeledContent("Engine", value: engine.name)
                        HStack {
                            Button("Test Graphics") { model.testGraphics(bottleID) }
                                .disabled(model.busy[bottleID] != nil)
                                .help("Draws a small Direct3D 11 picture in this bottle and checks the result")
                            if let result = model.graphicsResults[bottleID] {
                                Text(result).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } header: {
                        Text("Graphics")
                    } footer: {
                        Text("A change applies to programs started after it. Quit All Programs first if something is still running in this bottle.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if let missing = bottle.settings.engineID {
                    Section("Graphics") {
                        Label("This bottle was made with the engine “\(missing)”, which is not installed. Install the gaming engine in Settings to use it.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section("Display") {
                    Toggle(isOn: binding(\.retinaMode, default: false)) {
                        Text("High resolution (Retina)")
                        Text("Draw programs at full screen resolution. Text is sharper but some older programs look small.")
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
            .formStyle(.grouped)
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
