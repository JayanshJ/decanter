import AppKit
import DecanterCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // When run straight from the build folder there is no bundle icon; draw ours.
        if Bundle.main.bundleURL.pathExtension != "app" {
            NSApp.applicationIconImage = IconRenderer.image(size: 512)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct DecanterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup(AppInfo.name, id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 520)
                .task { model.start() }
        }
        .defaultSize(width: 1100, height: 720)
        .commands { DecanterCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

struct DecanterCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Bottle…") { model.beginNewBottle() }
                .keyboardShortcut("n")
            Button("Run Program…") { model.pickAndRun() }
                .keyboardShortcut("o")
                .disabled(model.selectedBottle == nil || model.runtime == nil)
        }
        CommandMenu("Bottle") {
            let b = model.selectedBottle
            Button("Rename…") { if let b { model.beginRename(b) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(b == nil)
            Button("Duplicate") { if let b { Task { await model.duplicate(b) } } }
                .keyboardShortcut("d")
                .disabled(b == nil)
            Button("Delete…") { model.deleting = b }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(b == nil)
            Divider()
            Button("Show Programs") { model.detailTab = .programs }
                .keyboardShortcut("1")
            Button("Show Tools") { model.detailTab = .tools }
                .keyboardShortcut("2")
            Button("Show Settings") { model.detailTab = .settings }
                .keyboardShortcut("3")
            Divider()
            Button("Refresh Programs") { if let b { model.refreshPrograms(b.id) } }
                .keyboardShortcut("r")
                .disabled(b == nil)
            Button("Open C: Drive") { if let b { model.openDriveC(b.id) } }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(b == nil)
            Menu("Tools") {
                ForEach(BottleTool.allCases) { tool in
                    Button(tool.title) { if let b { model.run(tool: tool, in: b.id) } }
                }
            }
            .disabled(b == nil || model.runtime == nil)
            Divider()
            Button("Quit All Programs") { if let b { model.stopAll(b.id) } }
                .keyboardShortcut("k", modifiers: [.command, .option])
                .disabled(b == nil || model.runtime == nil)
        }
        CommandGroup(after: .toolbar) {
            Button(model.showLog ? "Hide Log" : "Show Log") { model.showLog.toggle() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
        }
    }
}
