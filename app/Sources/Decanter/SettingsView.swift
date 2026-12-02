import DecanterCore
import SwiftUI

/// The app's Settings window: which Wine runtime is used and where bottles live.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.standard

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: appearance) { _, new in AppAppearance.apply(new) }
            } footer: {
                Text("Black is dark mode with a pure black background.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if let rt = model.runtime {
                    LabeledContent("Path") {
                        Text(rt.root.path)
                            .textSelection(.enabled)
                            .lineLimit(2).truncationMode(.middle)
                    }
                    LabeledContent("Version", value: model.runtimeVersion.map(WineRuntime.shortVersion) ?? "Unknown")
                    LabeledContent("Found by", value: rt.source.displayName)
                    if let arch = model.runtimeArchitecture {
                        LabeledContent("Architecture", value: archText(arch))
                    }
                } else {
                    Label("No Wine yet. Download it under Gaming Engine below, or choose your own Wine folder (the one that contains bin/wine).",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Choose Folder…") { model.chooseRuntimeFolder() }
                    if model.preferences.wineRoot != nil {
                        Button("Use Automatic") { model.setRuntimeFolder(nil) }
                            .help("Forget the chosen folder and search the usual places")
                    }
                    if let rt = model.runtime {
                        Button("Show in Finder") { model.revealInFinder(rt.root) }
                    }
                    Spacer()
                    Button("Check Again") { model.reloadRuntime() }
                }
            } header: {
                Text("Wine Runtime")
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Searched in this order:")
                    Text("1. The \(AppInfo.runtimeEnvironmentKey) environment variable")
                    Text("2. The folder chosen here\(model.preferences.wineRoot.map { " (\($0))" } ?? "")")
                    Text("3. Wine inside the app (Contents/Resources/wine)")
                    Text("4. runtime/wine next to the app’s source folder, for development")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                GamingEngineStatus(compact: false)
            } header: {
                Text("Gaming Engine")
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("An open-source Wine 11 build with the DXMT graphics layer, which draws Direct3D 10 and 11 games with Metal. Each part is checked against a known checksum before it is used.")
                    ForEach(EngineCatalog.gaming.parts, id: \.name) { part in
                        Text("• \(part.name): \(part.license). \(part.madeBy).")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                D3DMetalStatus()
            } header: {
                Text("Apple D3DMetal (optional)")
            } footer: {
                Text("D3DMetal is Apple’s translator for DirectX 11 and 12 games. Its licence does not let other apps include it, so \(AppInfo.name) uses your own copy: download the Game Porting Toolkit from developer.apple.com (free Apple Account), then add the disk image here. It is used by game bottles; 32-bit programs in them keep using DXMT.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Bottles") {
                LabeledContent("Folder") {
                    Text(model.store.bottlesFolder.path)
                        .textSelection(.enabled)
                        .lineLimit(2).truncationMode(.middle)
                }
                Button("Show in Finder") {
                    try? model.store.ensureFolders()
                    model.revealInFinder(model.store.bottlesFolder)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func archText(_ arch: String) -> String {
        if arch == "x86_64" && Rosetta.isAppleSilicon {
            return Rosetta.isInstalled ? "Intel (runs with Rosetta 2)" : "Intel — Rosetta 2 is not installed"
        }
        return arch == "arm64" ? "Apple silicon" : arch
    }
}

/// Shows whether the gaming engine is installed, with a button to download it.
struct GamingEngineStatus: View {
    @Environment(AppModel.self) private var model
    let compact: Bool

    var body: some View {
        let descriptor = EngineCatalog.gaming
        VStack(alignment: .leading, spacing: 8) {
            if let engine = model.gamingEngine {
                Label(compact ? "The gaming engine is installed." : "Installed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if !compact {
                    LabeledContent("Location") {
                        Text(engine.root.path).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    }
                    LabeledContent("Graphics", value: model.graphicsChoices(engine).map(\.displayName).joined(separator: ", "))
                    Button("Show in Finder") { model.revealInFinder(engine.root) }
                }
            } else if let state = model.engineInstall, state.failed == nil {
                ProgressView(value: state.fraction) { Text(state.message).font(.callout) }
                    .accessibilityLabel("Installing the gaming engine")
                    .accessibilityValue("\(Int(state.fraction * 100)) percent, \(state.message)")
            } else {
                if let failed = model.engineInstall?.failed {
                    Label(failed, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("\(AppInfo.name) needs Wine to run Windows programs and games. It is a one-time download of about \(descriptor.downloadSize / 1_048_576) MB.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(model.engineInstall?.failed == nil ? "Download Wine" : "Try Again") {
                    model.installGamingEngine()
                }
            }
        }
    }
}

/// Whether the person's own D3DMetal has been added, with Add and Remove.
struct D3DMetalStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let copy = model.d3dmetal {
                Label("Added\(copy.version.map { ", version \($0)" } ?? "")", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Choose “Apple D3DMetal” as a bottle’s graphics, or for one game in its Launch Options.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Replace…") { model.chooseD3DMetal() }
                    Button("Show in Finder") { model.revealInFinder(copy.root) }
                    Spacer()
                    Button("Remove", role: .destructive) { model.removeD3DMetal() }
                }
            } else if model.d3dmetalAdding {
                ProgressView { Text("Adding D3DMetal…").font(.callout) }
                    .progressViewStyle(.linear)
            } else {
                if let problem = model.d3dmetalProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Not added. DirectX 12 games need it.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Add Game Porting Toolkit…") { model.chooseD3DMetal() }
            }
        }
        .disabled(model.d3dmetalAdding)
    }
}
