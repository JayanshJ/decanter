import AppKit
import DecanterCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("logHeight") private var logHeight: Double = 170

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .pageBackground()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            VStack(spacing: 0) {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.showLog {
                    LogSplitter(height: $logHeight)
                    LogConsoleView()
                        .frame(height: logHeight)
                }
            }
            .pageBackground()
        }
        .navigationTitle(model.selectedBottle?.name ?? AppInfo.name)
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .toolbarPageBackground()
        .sheet(isPresented: $model.showNewBottle) {
            NewBottleSheet().pageBackground()
        }
        .sheet(item: $model.launchOptions) { target in
            LaunchOptionsSheet(target: target).pageBackground()
        }
        .sheet(item: $model.epicTarget, onDismiss: {
            if let id = model.selectedBottleID { model.refreshLibrary(id) }
        }) { target in
            EpicSheet(bottleID: target.bottleID).pageBackground()
        }
        .alert("Rename Bottle", isPresented: Binding(
            get: { model.renaming != nil }, set: { if !$0 { model.renaming = nil } })
        ) {
            TextField("Name", text: $model.renameText)
                .accessibilityLabel("New bottle name")
            Button("Rename") { Task { await model.commitRename() } }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { model.renaming = nil }
        } message: {
            Text("Programs in the bottle are closed before it is renamed.")
        }
        .confirmationDialog(
            "Delete “\(model.deleting?.name ?? "")”?",
            isPresented: Binding(get: { model.deleting != nil }, set: { if !$0 { model.deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                if let b = model.deleting { Task { await model.delete(b) } }
            }
            Button("Cancel", role: .cancel) { model.deleting = nil }
        } message: {
            Text("The bottle and every program installed in it will be moved to the Trash.")
        }
        .alert(model.notice?.title ?? "", isPresented: Binding(
            get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
        ) {
            Button("OK", role: .cancel) { model.notice = nil }
        } message: {
            Text(model.notice?.message ?? "")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        if model.runtime == nil {
            NoRuntimeView()
        } else if let bottle = model.selectedBottle {
            BottleDetailView(bottleID: bottle.id)
                .id(bottle.id)
        } else {
            NoBottlesView()
        }
    }

    private var subtitle: String {
        guard let b = model.selectedBottle else { return "" }
        if let busy = model.busy[b.id] { return busy }
        let kind = model.isGaming(b.id) ? "Game bottle" : "Everyday bottle"
        let running = model.runningCount(b.id)
        return [kind, b.settings.windowsVersion.displayName, running > 0 ? "\(running) running" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var model = model
        if let b = model.selectedBottle, model.runtime != nil {
            ToolbarItem(placement: .principal) {
                Picker("Section", selection: $model.detailTab) {
                    ForEach(DetailTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                .accessibilityLabel("Bottle section")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if model.busy[b.id] != nil {
                    ProgressView().controlSize(.small)
                }
                BottleMenu(bottleID: b.id)
                Button { model.pickAndRun(in: b.id) } label: {
                    Label("Run Program…", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                }
                .help("Choose a Windows program or installer to run (⌘O)")
                .disabled(model.busy[b.id] != nil)
            }
        }
    }
}

/// The less common things to do with a bottle, kept out of sight in one menu.
struct BottleMenu: View {
    @Environment(AppModel.self) private var model
    let bottleID: UUID

    var body: some View {
        Menu {
            Button("Open C: Drive in Finder") { model.openDriveC(bottleID) }
            Menu("Windows Tools") {
                ForEach(BottleTool.allCases) { tool in
                    Button(tool.title) { model.run(tool: tool, in: bottleID) }
                }
            }
            Divider()
            Button("Quit All Programs") { model.stopAll(bottleID) }
            Divider()
            Button(model.showLog ? "Hide Log" : "Show Log") { model.showLog.toggle() }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .menuIndicator(.hidden)
        .help("Windows tools, quitting programs and the log")
    }
}

struct NoRuntimeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("No Wine Runtime", systemImage: "shippingbox")
        } description: {
            Text("\(AppInfo.name) uses Wine to run Windows programs, and it couldn’t find one. Download the gaming engine, or choose a Wine folder you already have (the one that contains bin/wine). You can change this later in \(AppInfo.name) › Settings.")
        } actions: {
            if let state = model.engineInstall, state.failed == nil {
                ProgressView(value: state.fraction) { Text(state.message).font(.callout) }
                    .frame(maxWidth: 320)
            } else {
                Button("Download Gaming Engine") { model.installGamingEngine() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                if let failed = model.engineInstall?.failed {
                    Text(failed).font(.callout).foregroundStyle(.red)
                }
            }
            Button("Choose Wine Folder…") { model.chooseRuntimeFolder() }
            SettingsLink { Text("Open Settings…") }
        }
    }
}

struct NoBottlesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("No Bottles Yet", systemImage: "wineglass")
        } description: {
            Text("A bottle is a separate little Windows world. Create one, then install programs into it.")
        } actions: {
            Button("New Bottle…") { model.beginNewBottle() }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// A thin bar above the log console that can be dragged to resize it.
struct LogSplitter: View {
    @Binding var height: Double
    @State private var start: Double?

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if start == nil { start = height }
                    height = min(max((start ?? height) - v.translation.height, 90), 600)
                }
                .onEnded { _ in start = nil })
            .padding(.vertical, -3)
            .accessibilityHidden(true)
    }
}
