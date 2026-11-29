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
        hideLog: Bool = false
    ) -> Never {
        let app = NSApplication.shared
        // An accessory app never becomes active on its own, so the person's focus stays put.
        app.setActivationPolicy(.accessory)
        app.applicationIconImage = IconRenderer.image(size: 256)

        let model = AppModel.shared
        model.screenshotMode = true
        model.start()
        if hideLog { model.showLog = false }
        if let bottle, let match = model.bottles.first(where: { $0.name.caseInsensitiveCompare(bottle) == .orderedSame }) {
            model.selectedBottleID = match.id
        }
        if let tab, let t = DetailTab.allCases.first(where: { $0.rawValue.lowercased() == tab.lowercased() }) {
            model.detailTab = t
        }
        switch appearance?.lowercased() {
        case "light": app.appearance = NSAppearance(named: .aqua)
        case "dark": app.appearance = NSAppearance(named: .darkAqua)
        default: break
        }

        let hosting = NSHostingController(
            rootView: ContentView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 520))
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = model.selectedBottle?.name ?? AppInfo.name
        window.setContentSize(NSSize(width: 1100, height: min(max(height ?? 720, 520), 3000)))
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
                if frames >= 120 {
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
