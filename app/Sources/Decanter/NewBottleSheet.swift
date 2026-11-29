import DecanterCore
import SwiftUI

struct NewBottleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var version: WindowsVersion = .windows10
    @State private var gaming = false
    @State private var working = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: IconRenderer.image(size: 96))
                    .resizable()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("New Bottle").font(.title3.weight(.semibold))
                    Text("A bottle keeps a set of Windows programs and their settings apart from everything else.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Form {
                TextField("Name", text: $name)
                    .focused($nameFocused)
                    .disabled(working)
                    .accessibilityLabel("Bottle name")
                Picker("Windows version", selection: $version) {
                    ForEach(WindowsVersion.allCases) { Text($0.displayName).tag($0) }
                }
                .disabled(working)
                Picker("Use it for", selection: $gaming) {
                    Text("Everyday programs").tag(false)
                    Text("Games (Direct3D 10 and 11)").tag(true)
                }
                .disabled(working)
            }
            .formStyle(.columns)

            if gaming {
                GamingEngineStatus(compact: true)
            } else if model.classicRuntime == nil {
                Label("Everyday bottles need a Wine runtime chosen in Settings. A games bottle uses the gaming engine instead.",
                      systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let c = model.creation {
                VStack(alignment: .leading, spacing: 6) {
                    if let failed = c.failed {
                        Label(failed, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ProgressView(value: c.fraction) { Text(c.message).font(.callout) }
                            .accessibilityLabel("Creating bottle")
                            .accessibilityValue("\(Int(c.fraction * 100)) percent, \(c.message)")
                        Text("Details are shown in the log console.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Spacer()
                Button(working ? "Close" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(working && model.creation?.failed == nil)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty
                              || (gaming ? model.gamingEngine == nil : model.classicRuntime == nil))
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            name = model.store.suggestedNewName()
            nameFocused = true
            gaming = model.classicRuntime == nil
        }
    }

    private func create() {
        working = true
        Task {
            let ok = await model.createBottle(name: name, version: version, gaming: gaming)
            if ok {
                dismiss()
            } else {
                working = model.creation?.failed == nil ? false : true
                if model.creation?.failed != nil { working = false }
            }
        }
    }
}
