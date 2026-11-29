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
                    Text("A bottle is a separate Windows space for your programs.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                KindChoice(title: "Games", summary: "Fast graphics for Windows games",
                           gaming: true, selected: gaming) { gaming = true }
                KindChoice(title: "Everyday programs", summary: "Office, tools and older software",
                           gaming: false, selected: !gaming) { gaming = false }
            }
            .disabled(working)

            Form {
                TextField("Name", text: $name)
                    .focused($nameFocused)
                    .disabled(working)
                    .accessibilityLabel("Bottle name")
                Picker("Windows version", selection: $version) {
                    ForEach(WindowsVersion.allCases) { Text($0.displayName).tag($0) }
                }
                .disabled(working)
            }
            .formStyle(.columns)

            if gaming {
                GamingEngineStatus(compact: true)
            } else if model.classicRuntime == nil {
                Label("Everyday bottles need a Wine folder, chosen in \(AppInfo.name) › Settings. Game bottles don’t.",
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

/// One of the two kinds of bottle, as a big clickable choice.
private struct KindChoice: View {
    let title: String
    let summary: String
    let gaming: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                BottleIcon(gaming: gaming, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .quinaryLabelColor)))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(summary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
