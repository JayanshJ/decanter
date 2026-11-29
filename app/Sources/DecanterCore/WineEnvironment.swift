import Foundation

/// Builds the environment a Wine process runs with.
public enum WineEnvironment {
    /// DLLs that are always turned off: the menu builder would write launchers outside the bottle.
    public static let isolationOverrides = "winemenubuilder.exe="

    /// The current environment minus anything that could point Wine at another prefix.
    public static func base(_ inherited: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = inherited
        for key in ["WINEPREFIX", "WINEARCH", "WINESERVER", "WINELOADER", "WINEDLLPATH", "WINEDLLOVERRIDES",
                    "WINEDLLPATH_PREPEND"] {
            env.removeValue(forKey: key)
        }
        if env["WINEDEBUG"] == nil { env["WINEDEBUG"] = "-all" }
        // Keep the graphics layer from filling the log with its feature list.
        if env["MVK_CONFIG_LOG_LEVEL"] == nil { env["MVK_CONFIG_LOG_LEVEL"] = "1" }
        return env
    }

    /// Everything a program in this bottle needs, including the bottle's own settings.
    public static func forBottle(
        prefix: URL,
        settings: BottleSettings,
        runtime: WineRuntime,
        engine: Engine? = nil,
        graphics: GraphicsMode? = nil,
        extra: [String: String] = [:],
        inherited: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var env = base(inherited)
        env["WINEPREFIX"] = prefix.path
        env["WINESERVER"] = runtime.wineserver.path

        if let engine {
            // Errors are worth seeing in the log for games; Wine's "fixme" chatter is not.
            if inherited["WINEDEBUG"] == nil { env["WINEDEBUG"] = "fixme-all" }
            for (key, value) in engine.environment() { env[key] = value }
            if let overlay = engine.overlay(for: graphics ?? settings.graphics) {
                env["WINEDLLPATH_PREPEND"] = overlay.path
            }
        }

        var overrides = [isolationOverrides]
        if let user = settings.dllOverrideString { overrides.append(user) }
        env["WINEDLLOVERRIDES"] = overrides.joined(separator: ";")

        if settings.esync { env["WINEESYNC"] = "1" } else { env.removeValue(forKey: "WINEESYNC") }
        if settings.msync { env["WINEMSYNC"] = "1" } else { env.removeValue(forKey: "WINEMSYNC") }

        // The person's own variables come last so they can override anything above.
        for entry in settings.environment {
            let key = entry.key.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, isValidKey(key) else { continue }
            if key == "WINEDLLOVERRIDES" {
                env[key] = [env[key], entry.value].compactMap { $0 }.joined(separator: ";")
            } else {
                env[key] = entry.value
            }
        }
        // One program's own variables win over the bottle's.
        for (key, value) in extra where isValidKey(key) { env[key] = value }
        return env
    }

    public static func isValidKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first,
              CharacterSet.letters.contains(first) || first == "_" else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        return key.unicodeScalars.allSatisfy { allowed.contains($0) && $0.isASCII }
    }
}

/// Windows path helpers for a prefix.
public enum WinePath {
    /// A Unix path as Wine sees it through the Z: drive (which maps to /).
    public static func windowsPath(forUnix path: String) -> String {
        "Z:" + path.replacingOccurrences(of: "/", with: "\\")
    }

    /// A file as Windows programs in this prefix name it: on C: when it is inside the prefix's
    /// C: drive, otherwise through Z:.
    public static func windowsPath(for file: URL, prefix: URL) -> String {
        let full = file.standardizedFileURL.path
        let drive = prefix.appendingPathComponent("drive_c").standardizedFileURL.path
        guard full.hasPrefix(drive + "/") else { return windowsPath(forUnix: full) }
        return "C:" + full.dropFirst(drive.count).replacingOccurrences(of: "/", with: "\\")
    }

    /// Turns `C:\Program Files\App\app.exe` into a file inside the prefix, following the
    /// prefix's dosdevices links so other drive letters work too.
    public static func unixURL(forWindows path: String, prefix: URL) -> URL? {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "\" ").union(.whitespaces))
        guard trimmed.count >= 2, trimmed.dropFirst().first == ":" else { return nil }
        let letter = trimmed.prefix(1).lowercased()
        var rest = String(trimmed.dropFirst(2)).replacingOccurrences(of: "\\", with: "/")
        while rest.hasPrefix("/") { rest.removeFirst() }

        let drive: URL
        let link = prefix.appendingPathComponent("dosdevices/\(letter):")
        if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) {
            drive = dest.hasPrefix("/")
                ? URL(fileURLWithPath: dest, isDirectory: true)
                : prefix.appendingPathComponent("dosdevices").appendingPathComponent(dest, isDirectory: true)
        } else if letter == "c" {
            drive = prefix.appendingPathComponent("drive_c", isDirectory: true)
        } else if letter == "z" {
            drive = URL(fileURLWithPath: "/", isDirectory: true)
        } else {
            return nil
        }
        let url = rest.isEmpty ? drive : drive.appendingPathComponent(rest)
        return resolveCaseInsensitive(url.standardizedFileURL)
    }

    /// Windows paths ignore case; macOS volumes usually do too, but not always. Try to find
    /// the real spelling one component at a time, and fall back to the path as given.
    static func resolveCaseInsensitive(_ url: URL) -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return url }
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        for component in url.pathComponents.dropFirst() {
            let next = current.appendingPathComponent(component)
            if fm.fileExists(atPath: next.path) { current = next; continue }
            guard let items = try? fm.contentsOfDirectory(atPath: current.path),
                  let match = items.first(where: { $0.caseInsensitiveCompare(component) == .orderedSame })
            else { return url }
            current = current.appendingPathComponent(match)
        }
        return current
    }
}
