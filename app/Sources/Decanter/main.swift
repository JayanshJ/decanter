import AppKit
import DecanterCore
import Foundation

/// Command-line entry: checks that work without the window, a screenshot mode, or the normal app.
let arguments = Array(CommandLine.arguments.dropFirst())

func usage() -> String {
    """
    \(AppInfo.name) \(AppInfo.version)
    Usage:
      \(AppInfo.name)                         open the app
      \(AppInfo.name) --check                 print the Wine runtime path and version
      \(AppInfo.name) --self-test             make a temporary bottle, run cmd /c echo in it, delete it
      \(AppInfo.name) --list                  list bottles and their programs
      \(AppInfo.name) --create-bottle <name> [--windows win11|win10|win81|win7] [--gaming] [--graphics wine|dxmt|dxvk|d3dmetal]
      \(AppInfo.name) --engines               list engines and whether they are installed
      \(AppInfo.name) --install-engine [id]   download, verify and install the gaming engine
      \(AppInfo.name) --graphics-test [--bottle <name>]  draw with Direct3D 11 (in a temporary gaming bottle, or that bottle) and check it
      \(AppInfo.name) --setup <rockstar|steam> --bottle <name> [--settings-only]
                                          apply a launcher's settings to a bottle and run its installer
      \(AppInfo.name) --addons list|install <id> --bottle <name>   game add-ons: vcredist, dotnet-desktop, directx-jun2010
      \(AppInfo.name) --d3dmetal status|add <dmg or folder>|remove   your own copy of Apple's D3DMetal (Game Porting Toolkit)
      \(AppInfo.name) --run <bottle> <file> [arguments…]   start a program in a bottle and wait for it
      \(AppInfo.name) --start <bottle> <program name>       start an installed program from its Start Menu shortcut
      \(AppInfo.name) --epic <action>                       Epic Games: status, setup, login, list, install, progress, stop, run
      \(AppInfo.name) --screenshot <file.png> draw the window once and save it as a picture
                                          (optional: --bottle <name> --tab programs|settings --appearance black|dark|light|system --height <points> --hide-log --view epic|newbottle|settings --seconds <n>)
      \(AppInfo.name) --render-icon <folder>  write the app icon PNGs (used by build.sh)
    """
}

/// Runs async work from top-level code without the main actor waiting on itself.
func runBlocking(_ work: @escaping @Sendable () async -> Int32) -> Never {
    let box = ExitBox()
    Task.detached {
        box.code = await work()
        box.semaphore.signal()
    }
    box.semaphore.wait()
    fflush(stdout)
    exit(box.code)
}

final class ExitBox: @unchecked Sendable {
    var code: Int32 = 0
    let semaphore = DispatchSemaphore(value: 0)
}

setvbuf(stdout, nil, _IOLBF, 0)

if arguments.contains("--help") || arguments.contains("-h") {
    print(usage())
    exit(0)
} else if arguments.contains("--check") {
    exit(Diagnostics.check())
} else if arguments.contains("--self-test") {
    runBlocking { await Diagnostics.selfTest() }
} else if arguments.contains("--list") {
    let store = BottleStore()
    let list = store.list()
    if list.isEmpty { print("No bottles in \(store.bottlesFolder.path)") }
    for b in list {
        print("\(b.name)\t\(b.settings.windowsVersion.displayName)\t\(b.url.path)")
        for p in ShortcutScanner.scan(prefix: b.prefix) { print("    \(p.name)\t\(p.windowsTarget ?? "")") }
    }
    exit(0)
} else if let i = arguments.firstIndex(of: "--create-bottle") {
    guard i + 1 < arguments.count else { print(usage()); exit(64) }
    let name = arguments[i + 1]
    var version = WindowsVersion.windows10
    if let v = arguments.firstIndex(of: "--windows"), v + 1 < arguments.count {
        guard let parsed = WindowsVersion(rawValue: arguments[v + 1]) else {
            print("Windows version must be one of: \(WindowsVersion.allCases.map(\.rawValue).joined(separator: ", "))")
            exit(64)
        }
        version = parsed
    }
    let chosen = version
    var graphics: GraphicsMode?
    if let g = arguments.firstIndex(of: "--graphics"), g + 1 < arguments.count {
        guard let parsed = GraphicsMode(rawValue: arguments[g + 1]) else {
            print("Graphics must be one of: \(GraphicsMode.allCases.map(\.rawValue).joined(separator: ", "))")
            exit(64)
        }
        graphics = parsed
    }
    let chosenGraphics = graphics
    let engineID = arguments.contains("--gaming") ? EngineCatalog.gaming.id : nil
    runBlocking {
        await Diagnostics.createBottle(name: name, version: chosen, engineID: engineID, graphics: chosenGraphics)
    }
} else if arguments.contains("--engines") {
    exit(Diagnostics.engines())
} else if let i = arguments.firstIndex(of: "--install-engine") {
    let id = i + 1 < arguments.count && !arguments[i + 1].hasPrefix("--") ? arguments[i + 1] : nil
    runBlocking { await Diagnostics.installEngine(id: id) }
} else if arguments.contains("--graphics-test") {
    if let b = arguments.firstIndex(of: "--bottle"), b + 1 < arguments.count {
        let name = arguments[b + 1]
        runBlocking { await Diagnostics.graphicsTest(bottleName: name) }
    }
    runBlocking { await Diagnostics.graphicsTest() }
} else if let i = arguments.firstIndex(of: "--setup") {
    guard i + 1 < arguments.count, let b = arguments.firstIndex(of: "--bottle"), b + 1 < arguments.count else {
        print(usage()); exit(64)
    }
    let recipe = arguments[i + 1], bottle = arguments[b + 1]
    let settingsOnly = arguments.contains("--settings-only")
    runBlocking { await Diagnostics.setUp(recipeID: recipe, bottleName: bottle, runInstaller: !settingsOnly) }
} else if let i = arguments.firstIndex(of: "--run") {
    guard i + 2 < arguments.count else { print(usage()); exit(64) }
    let bottle = arguments[i + 1], file = arguments[i + 2]
    let rest = Array(arguments[(i + 3)...])
    runBlocking { await Diagnostics.run(bottleName: bottle, file: file, arguments: rest) }
} else if let i = arguments.firstIndex(of: "--addons") {
    let rest = Array(arguments[(i + 1)...])
    runBlocking { await Diagnostics.addOns(rest) }
} else if let i = arguments.firstIndex(of: "--d3dmetal") {
    let rest = Array(arguments[(i + 1)...])
    runBlocking { await Diagnostics.d3dmetal(rest) }
} else if let i = arguments.firstIndex(of: "--epic") {
    let rest = Array(arguments[(i + 1)...])
    runBlocking { await Diagnostics.epic(rest) }
} else if let i = arguments.firstIndex(of: "--start") {
    guard i + 2 < arguments.count else { print(usage()); exit(64) }
    let bottle = arguments[i + 1], program = arguments[i + 2]
    runBlocking { await Diagnostics.start(bottleName: bottle, programName: program) }
} else if let i = arguments.firstIndex(of: "--render-icon") {
    guard i + 1 < arguments.count else { print(usage()); exit(64) }
    exit(MainActor.assumeIsolated { IconRenderer.writeIconSet(to: URL(fileURLWithPath: arguments[i + 1])) })
} else if let i = arguments.firstIndex(of: "--screenshot") {
    guard i + 1 < arguments.count else { print(usage()); exit(64) }
    MainActor.assumeIsolated {
        func value(_ flag: String) -> String? {
            guard let j = arguments.firstIndex(of: flag), j + 1 < arguments.count else { return nil }
            return arguments[j + 1]
        }
        ScreenshotHost.run(
            output: URL(fileURLWithPath: arguments[i + 1]),
            bottle: value("--bottle"), tab: value("--tab"), appearance: value("--appearance"),
            height: value("--height").flatMap(Double.init), hideLog: arguments.contains("--hide-log"), view: value("--view"),
            seconds: value("--seconds").flatMap(Double.init), sample: arguments.contains("--sample"),
            showLog: arguments.contains("--show-log"), width: value("--width").flatMap(Double.init),
            fetchCovers: arguments.contains("--fetch-covers"))
    }
} else {
    MainActor.assumeIsolated {
        DecanterApp.main()
    }
}
