import DecanterCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedBottleID) {
            Section("Bottles") {
                ForEach(model.bottles) { bottle in
                    BottleRow(bottle: bottle)
                        .tag(bottle.id)
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let b = model.bottle(id) {
                Button("Run Program…") { model.pickAndRun(in: id) }
                Button("Open C: Drive") { model.openDriveC(id) }
                Divider()
                Button("Rename…") { model.beginRename(b) }
                Button("Duplicate") { Task { await model.duplicate(b) } }
                Button("Show in Finder") { model.revealInFinder(b.url) }
                Divider()
                Button("Quit All Programs") { model.stopAll(id) }
                Button("Delete…", role: .destructive) { model.deleting = b }
            } else {
                Button("New Bottle…") { model.beginNewBottle() }
            }
        }
        .overlay {
            if model.bottles.isEmpty {
                Text("No bottles")
                    .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { model.beginNewBottle() } label: {
                    Label("New Bottle", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(10)
        }
        .accessibilityLabel("Bottles")
    }
}

struct BottleRow: View {
    @Environment(AppModel.self) private var model
    let bottle: Bottle

    var body: some View {
        let running = model.runningCount(bottle.id)
        HStack(spacing: 8) {
            Image(systemName: "wineglass")
                .foregroundStyle(.tint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(bottle.name)
                    .lineLimit(1)
                Text(model.busy[bottle.id] ?? bottle.settings.windowsVersion.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.busy[bottle.id] != nil {
                ProgressView().controlSize(.small)
            } else if running > 0 {
                Text("\(running)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.green.opacity(0.25)))
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(running: running))
    }

    private func accessibilityText(running: Int) -> String {
        var parts = ["\(bottle.name), \(bottle.settings.windowsVersion.displayName)"]
        if let busy = model.busy[bottle.id] { parts.append(busy) }
        if running > 0 { parts.append("\(running) running") }
        return parts.joined(separator: ", ")
    }
}
