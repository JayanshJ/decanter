import Foundation

/// Everything that names the app lives here, so a rename touches one file
/// (plus `APP_NAME` / `BUNDLE_ID` at the top of build.sh and the target names in Package.swift).
public enum AppInfo {
    /// The name people see: window titles, menus, folders.
    public static let name = "Decanter"
    /// Reverse-DNS identifier used for the bundle.
    public static let bundleIdentifier = "app.decanter.Decanter"
    /// Version shown in About and Info.plist.
    public static let version = "1.1.0"
    /// Environment variable that points at a Wine runtime folder.
    public static let runtimeEnvironmentKey = "DECANTER_WINE_ROOT"
    /// Environment variable that moves the data folder (used by tests and development).
    public static let dataRootEnvironmentKey = "DECANTER_DATA_ROOT"
    /// Environment variable that moves the folder engines are kept in.
    public static let enginesRootEnvironmentKey = "DECANTER_ENGINES_ROOT"
    /// File name of a bottle's settings, kept at the top of the bottle folder.
    public static let bottleSettingsFileName = "Bottle.json"
    /// File name of the app-wide preferences.
    public static let preferencesFileName = "Preferences.json"

    /// ~/Library/Application Support/Decanter, unless `DECANTER_DATA_ROOT` says otherwise.
    public static func defaultDataRoot(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let custom = environment[dataRootEnvironmentKey], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(name, isDirectory: true)
    }
}
