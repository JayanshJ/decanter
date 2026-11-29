import Foundation

/// A program found in a bottle's Start Menu.
public struct InstalledProgram: Identifiable, Hashable, Sendable {
    /// Path of the .lnk relative to the bottle folder; stable, so it is used for pinning.
    public var id: String
    public var name: String
    public var shortcut: URL
    /// Folder inside the Start Menu, e.g. "Accessories" (empty at the top level).
    public var group: String
    public var target: URL?
    public var windowsTarget: String?
    public var arguments: String?
    public var workingDirectory: URL?

    public init(
        id: String, name: String, shortcut: URL, group: String = "", target: URL? = nil,
        windowsTarget: String? = nil, arguments: String? = nil, workingDirectory: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.shortcut = shortcut
        self.group = group
        self.target = target
        self.windowsTarget = windowsTarget
        self.arguments = arguments
        self.workingDirectory = workingDirectory
    }

    /// True for uninstallers and help files, which are listed after real programs.
    public var isSecondary: Bool {
        let n = name.lowercased()
        let t = (windowsTarget ?? "").lowercased()
        return n.contains("uninstall") || n.contains("readme") || n.hasPrefix("help")
            || t.hasSuffix(".chm") || t.hasSuffix(".txt") || t.hasSuffix(".url") || t.hasSuffix(".html")
    }
}

/// Lists a bottle's programs by reading the Start Menu shortcuts inside the prefix.
public enum ShortcutScanner {
    /// Start Menu folders, relative to drive_c: the shared one and each user's own.
    public static func startMenuFolders(driveC: URL) -> [URL] {
        var folders = [driveC.appendingPathComponent("ProgramData/Microsoft/Windows/Start Menu/Programs")]
        let users = driveC.appendingPathComponent("users")
        if let names = try? FileManager.default.contentsOfDirectory(atPath: users.path) {
            for name in names.sorted() where !name.hasPrefix(".") {
                folders.append(users.appendingPathComponent(
                    "\(name)/AppData/Roaming/Microsoft/Windows/Start Menu/Programs"))
            }
        }
        return folders
    }

    public static func scan(prefix: URL) -> [InstalledProgram] {
        let driveC = prefix.appendingPathComponent("drive_c")
        let fm = FileManager.default
        var found: [InstalledProgram] = []
        var seenTargets = Set<String>()
        let prefixPath = prefix.standardizedFileURL.resolvingSymlinksInPath().path

        for folder in startMenuFolders(driveC: driveC) {
            guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            else { continue }
            for case let url as URL in e where url.pathExtension.lowercased() == "lnk" {
                let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
                let relative = resolved.path.hasPrefix(prefixPath + "/")
                    ? String(resolved.path.dropFirst(prefixPath.count + 1)) : resolved.path
                let name = url.deletingPathExtension().lastPathComponent
                let groupPath = url.deletingLastPathComponent().standardizedFileURL.path
                let base = folder.standardizedFileURL.path
                let group = groupPath.count > base.count ? String(groupPath.dropFirst(base.count + 1)) : ""

                var program = InstalledProgram(id: relative, name: name, shortcut: url, group: group)
                if let link = try? ShellLink.parse(contentsOf: url) {
                    program.windowsTarget = link.targetPath
                    program.arguments = link.arguments.flatMap { $0.isEmpty ? nil : $0 }
                    if let t = link.targetPath {
                        program.target = WinePath.unixURL(forWindows: t, prefix: prefix)
                    } else if let rel = link.relativePath {
                        let candidate = url.deletingLastPathComponent()
                            .appendingPathComponent(rel.replacingOccurrences(of: "\\", with: "/"))
                        program.target = WinePath.resolveCaseInsensitive(candidate.standardizedFileURL)
                    }
                    if let wd = link.workingDirectory, !wd.isEmpty {
                        program.workingDirectory = WinePath.unixURL(forWindows: wd, prefix: prefix)
                    }
                }
                // The same program is often linked from both the shared and the user menu.
                let key = (program.windowsTarget?.lowercased() ?? relative) + "|" + (program.arguments ?? "")
                if seenTargets.insert(key + "|" + name.lowercased()).inserted {
                    found.append(program)
                }
            }
        }
        return found.sorted {
            if $0.isSecondary != $1.isSecondary { return !$0.isSecondary }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
