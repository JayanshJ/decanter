import DecanterCore
import SwiftUI

struct ToolsView: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    private let columns = [GridItem(.adaptive(minimum: 230, maximum: 360), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Files")
                    .font(.headline)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ToolCard(title: "Open C: Drive", summary: "Browse the bottle’s Windows files in Finder",
                             systemImage: "internaldrive") { model.openDriveC(bottleID) }
                    if let b = model.bottle(bottleID) {
                        ToolCard(title: "Show Bottle in Finder", summary: "The bottle folder and its settings file",
                                 systemImage: "folder") { model.revealInFinder(b.url) }
                    }
                }
                Text("Windows Tools")
                    .font(.headline)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(BottleTool.allCases) { tool in
                        ToolCard(title: tool.title, summary: tool.summary, systemImage: icon(for: tool)) {
                            model.run(tool: tool, in: bottleID)
                        }
                    }
                }
                if model.engine(for: bottleID) != nil {
                    Text("Game Launchers")
                        .font(.headline)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(Recipe.all) { recipe in
                            ToolCard(title: "Install \(recipe.title)", summary: recipe.summary,
                                     systemImage: recipe.systemImage) { model.setUp(recipe, in: bottleID) }
                        }
                    }
                    Text("Each one applies settings known to work, downloads the installer from its maker, and starts it. Tips appear in the log.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Programs")
                    .font(.headline)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ToolCard(title: "Quit All Programs", summary: "Close everything running in this bottle",
                             systemImage: "stop.circle", tint: .red) { model.stopAll(bottleID) }
                }
            }
            .padding(20)
        }
        .disabled(model.busy[bottleID] != nil)
    }

    private func icon(for tool: BottleTool) -> String {
        switch tool {
        case .configuration: "gearshape.2"
        case .registry: "list.bullet.indent"
        case .taskManager: "chart.bar.doc.horizontal"
        case .controlPanel: "slider.horizontal.below.rectangle"
        case .commandPrompt: "terminal"
        }
    }
}

struct ToolCard: View {
    let title: String
    let summary: String
    let systemImage: String
    var tint: Color = .accentColor
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(hovering ? 1 : 0.7)))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(summary)
    }
}
