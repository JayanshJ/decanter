import AppKit
import SwiftUI

/// How the app looks. Black is dark mode with pure black behind every page; it is the default.
enum AppAppearance: String, CaseIterable, Identifiable {
    case black, dark, light, system

    static let storageKey = "appearance"
    static let standard = AppAppearance.black

    var id: Self { self }

    var title: String {
        switch self {
        case .black: "Black"
        case .dark: "Dark"
        case .light: "Light"
        case .system: "Match System"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .black, .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }

    /// The saved choice, or the default when nothing was chosen yet.
    static var current: AppAppearance {
        UserDefaults.standard.string(forKey: storageKey).flatMap(AppAppearance.init(rawValue:)) ?? standard
    }

    @MainActor static func apply(_ appearance: AppAppearance) {
        NSApp.appearance = appearance.nsAppearance
    }

    /// For screenshots: use this look without saving it.
    static func useWithoutSaving(_ appearance: AppAppearance) {
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[storageKey] = appearance.rawValue
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }
}

/// Paints a page pure black when the Black appearance is chosen, and leaves it alone otherwise.
/// It also hides the grey behind forms and lists inside the page, so the black shows through.
struct PageBackground: ViewModifier {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.standard

    func body(content: Content) -> some View {
        if appearance == .black {
            content
                .scrollContentBackground(.hidden)
                .background(Color.black)
        } else {
            content
        }
    }
}

/// Makes the window's title bar and toolbar black too when the Black appearance is chosen.
struct ToolbarBackground: ViewModifier {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.standard

    func body(content: Content) -> some View {
        content.background(WindowColor(black: appearance == .black))
    }
}

/// Reaches the window a view sits in: a black window with a see-through title bar, or the system's own.
private struct WindowColor: NSViewRepresentable {
    let black: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let black = black
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.titlebarAppearsTransparent = black
            window.backgroundColor = black ? .black : .windowBackgroundColor
        }
    }
}

extension View {
    func pageBackground() -> some View { modifier(PageBackground()) }
    func toolbarPageBackground() -> some View { modifier(ToolbarBackground()) }
}
