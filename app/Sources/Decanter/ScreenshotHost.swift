import AppKit
import DecanterCore
import SwiftUI

/// `--screenshot <file.png>`: opens the window without taking focus, lets it draw about
/// 120 frames, saves its picture and quits. Nothing starts Wine and nothing is written.
@MainActor
enum ScreenshotHost {
    private static var window: NSWindow?
    private static var timer: Timer?

    /// Optional extras: which bottle and tab to show, and light or dark appearance.
    static func run(
        output: URL, bottle: String? = nil, tab: String? = nil, appearance: String? = nil, height: Double? = nil,
        hideLog: Bool = false, view: String? = nil, seconds: Double? = nil, sample: Bool = false,
        showLog: Bool = false, width: Double? = nil, fetchCovers: Bool = false
    ) -> Never {
        let app = NSApplication.shared
        // An accessory app never becomes active on its own, so the person's focus stays put.
        app.setActivationPolicy(.accessory)
        app.applicationIconImage = IconRenderer.image(size: 256)

        let model = AppModel.shared
        model.screenshotMode = true
        model.screenshotFetchesCovers = fetchCovers
        model.start()
        if hideLog { model.showLog = false }
        if showLog { model.showLog = true }
        if let bottle, let match = model.bottles.first(where: { $0.name.caseInsensitiveCompare(bottle) == .orderedSame }) {
            model.selectedBottleID = match.id
        }
        if let tab, let t = DetailTab.allCases.first(where: { $0.rawValue.lowercased() == tab.lowercased() }) {
            model.detailTab = t
        }
        // `--sample` shows made-up programs, to see a filled page without installing anything.
        if sample, let id = model.selectedBottleID, let b = model.selectedBottle {
            let names = ["Steam", "Rockstar Games Launcher", "Notepad++", "7-Zip File Manager", "Paint.NET",
                         "Winamp", "Uninstall Winamp"]
            model.programs[id] = names.map { name in
                let lnk = b.url.appendingPathComponent("drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/\(name).lnk")
                return InstalledProgram(id: name, name: name, shortcut: lnk, windowsTarget: "C:\\Program Files\\\(name)\\\(name).exe")
            }
            // Made-up games with drawn covers: screenshots never fetch real cover art.
            model.storeGames[id] = [
                LibraryGame(store: .steam, key: "sample-1", title: "Skyline Racer"),
                LibraryGame(store: .epic, key: "sample-2", title: "Hollow Keep"),
                LibraryGame(store: .steam, key: "sample-3", title: "Star Courier"),
                LibraryGame(store: .epic, key: "sample-4", title: "Tidebreaker"),
                LibraryGame(store: .program, key: "sample-5", title: "Lanterns of Ost"),
            ]
            model.refreshProgramsDisabled = true
        }
        if let look = appearance.flatMap({ AppAppearance(rawValue: $0.lowercased()) }) {
            AppAppearance.useWithoutSaving(look)
        }
        AppAppearance.apply(.current)

        // `--view epic` draws the Epic Games screen on its own, since a sheet cannot be photographed.
        let root: AnyView
        if view?.lowercased() == "epic", let id = model.selectedBottleID {
            root = AnyView(EpicSheet(bottleID: id).environment(model).pageBackground())
        } else if view?.lowercased() == "newbottle" {
            root = AnyView(NewBottleSheet().environment(model).padding(.top, 28).pageBackground())
        } else if view?.lowercased() == "settings" {
            root = AnyView(SettingsView().environment(model).padding(.top, 28).pageBackground())
        } else {
            root = AnyView(ContentView().environment(model).frame(minWidth: 820, minHeight: 520))
        }
        let isEpic = ["epic", "newbottle", "settings"].contains(view?.lowercased() ?? "")
        let hosting = NSHostingController(rootView: root)
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = model.selectedBottle?.name ?? AppInfo.name
        if !isEpic {
            window.setContentSize(NSSize(width: min(max(width ?? 1100, 820), 3000), height: min(max(height ?? 720, 520), 3000)))
        }
        window.isReleasedWhenClosed = false
        window.center()
        window.orderFrontRegardless()
        Self.window = window

        var frames = 0
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
            MainActor.assumeIsolated {
                frames += 1
                window.contentView?.needsDisplay = true
                window.displayIfNeeded()
                if frames >= Int((seconds ?? 2) * 60) {
                    Self.timer?.invalidate()
                    let code = save(window: window, to: output)
                    exit(code)
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        app.run()
        exit(0)
    }

    static func save(window: NSWindow, to url: URL) -> Int32 {
        // The frame view includes the title bar and toolbar, not only the content.
        guard let view = window.contentView?.superview ?? window.contentView else { return 1 }
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return 1 }
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: url)
            print("Saved \(url.path) (\(rep.pixelsWide)×\(rep.pixelsHigh))")
            return 0
        } catch {
            FileHandle.standardError.write(Data("Could not save the picture: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}
