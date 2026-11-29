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
        HStack(spacing: 10) {
            BottleIcon(gaming: model.isGaming(bottle.id), size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(bottle.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(model.busy[bottle.id] ?? detail(running: running))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.busy[bottle.id] != nil {
                ProgressView().controlSize(.small)
            } else if running > 0 {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                    .help("\(running) running")
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(running: running))
    }

    private func detail(running: Int) -> String {
        running > 0 ? "\(running) running" : (model.isGaming(bottle.id) ? "Game bottle" : "Everyday bottle")
    }

    private func accessibilityText(running: Int) -> String {
        var parts = ["\(bottle.name), \(detail(running: running))"]
        if let busy = model.busy[bottle.id] { parts.append(busy) }
        return parts.joined(separator: ", ")
    }
}

/// A bottle's picture: a small tile in the logo's wine colours, with a game controller for game bottles.
struct BottleIcon: View {
    let gaming: Bool
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(LinearGradient(
                colors: gaming
                    ? [Color(red: 0.70, green: 0.20, blue: 0.38), Color(red: 0.36, green: 0.06, blue: 0.20)]
                    : [Color(red: 0.42, green: 0.45, blue: 0.55), Color(red: 0.24, green: 0.26, blue: 0.33)],
                startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: gaming ? "gamecontroller.fill" : "macwindow")
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white))
            .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
            .accessibilityHidden(true)
    }
}
