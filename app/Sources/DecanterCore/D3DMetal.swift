import Foundation

/// The person's own copy of Apple's D3DMetal, taken from the Game Porting Toolkit they downloaded
/// from Apple. Decanter never ships or downloads D3DMetal; it only uses a copy added here.
///
/// The toolkit's `lib` folder is kept exactly as Apple laid it out (`external/D3DMetal.framework`,
/// `external/libd3dshared.dylib`, `wine/x86_64-windows`, `wine/x86_64-unix`), because the Wine
/// side finds the framework by relative paths and symbolic links.
public struct D3DMetalCopy: Sendable, Hashable {
    /// `<data folder>/D3DMetal`.
    public var root: URL

    public init(root: URL) { self.root = root.standardizedFileURL }

    public var lib: URL { root.appendingPathComponent("lib", isDirectory: true) }
    /// Searched by Wine before its own DLLs, like the other graphics layers.
    public var wineFolder: URL { lib.appendingPathComponent("wine", isDirectory: true) }
    public var external: URL { lib.appendingPathComponent("external", isDirectory: true) }
    public var sharedLibrary: URL { external.appendingPathComponent("libd3dshared.dylib") }
    public var framework: URL { external.appendingPathComponent("D3DMetal.framework", isDirectory: true) }

    /// The framework's version, from its Info.plist.
    public var version: String? { Self.version(ofFramework: framework) }

    public var isUsable: Bool { Self.problems(inLib: lib).isEmpty }

    /// What a toolkit `lib` folder lacks to be used; empty when it is complete.
    public static func problems(inLib lib: URL) -> [String] {
        let fm = FileManager.default
        var missing: [String] = []
        for part in ["external/D3DMetal.framework", "external/libd3dshared.dylib",
                     "wine/x86_64-windows/d3d12.dll", "wine/x86_64-windows/dxgi.dll", "wine/x86_64-unix"] {
            if !fm.fileExists(atPath: lib.appendingPathComponent(part).path) { missing.append(part) }
        }
        return missing
    }

    public static func version(ofFramework framework: URL) -> String? {
        for plist in ["Resources/Info.plist", "Versions/A/Resources/Info.plist", "Versions/Current/Resources/Info.plist"] {
            if let d = NSDictionary(contentsOf: framework.appendingPathComponent(plist)),
               let v = (d["CFBundleShortVersionString"] ?? d["CFBundleVersion"]) as? String {
                return v
            }
        }
        return nil
    }
}

/// Adds, finds and removes the copy.
public struct D3DMetalStore: Sendable {
    public var copy: D3DMetalCopy

    public init(dataRoot: URL = AppInfo.defaultDataRoot()) {
        copy = D3DMetalCopy(root: dataRoot.appendingPathComponent("D3DMetal", isDirectory: true))
    }

    /// The copy, when one has been added and is complete.
    public var current: D3DMetalCopy? { copy.isUsable ? copy : nil }

    /// Finds the toolkit's `lib` folder (the one holding `external/libd3dshared.dylib`) inside
    /// a folder or mounted disk image, at most a few levels down. Judged by what is inside,
    /// not by names, since the layout has moved between toolkit versions.
    public static func findLib(in folder: URL, depth: Int = 4) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appendingPathComponent("external/libd3dshared.dylib").path) { return folder }
        guard depth > 0, let items = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        else { return nil }
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true,
                  item.pathExtension != "framework", item.pathExtension != "app" else { continue }
            if let found = findLib(in: item, depth: depth - 1) { return found }
        }
        return nil
    }

    /// Symbolic links in `source` that are not links at the same place in `copy`.
    public static func lostLinks(source: URL, copy: URL) -> [String] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else { return [] }
        var lost: [String] = []
        for case let item as URL in walker {
            guard (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true else { continue }
            let relative = String(item.path.dropFirst(source.path.count + 1))
            let other = copy.appendingPathComponent(relative)
            if (try? fm.destinationOfSymbolicLink(atPath: other.path)) == nil { lost.append(relative) }
        }
        return lost
    }

    /// Adds the copy from Apple's disk image, a mounted toolkit volume, or a folder.
    /// Whatever was added before is replaced only once the new copy has been checked.
    /// Apple's download holds a second disk image (the "evaluation environment") with the
    /// files inside, so one level of disk images inside the first is opened too.
    public func add(from source: URL) async throws -> D3DMetalCopy {
        if source.pathExtension.lowercased() == "dmg" {
            let mount = try await Self.attach(source)
            do {
                let copy = try await add(fromFolderOrInnerImage: mount)
                await Self.detach(mount)
                return copy
            } catch {
                await Self.detach(mount)
                throw error
            }
        }
        return try await add(fromFolderOrInnerImage: source)
    }

    func add(fromFolderOrInnerImage folder: URL) async throws -> D3DMetalCopy {
        if Self.findLib(in: folder) != nil { return try await add(fromFolder: folder) }
        for inner in Self.innerImages(in: folder) {
            let mount = try await Self.attach(inner)
            let found = Self.findLib(in: mount) != nil
            do {
                if found {
                    let copy = try await add(fromFolder: mount)
                    await Self.detach(mount)
                    return copy
                }
            } catch {
                await Self.detach(mount)
                throw error
            }
            await Self.detach(mount)
        }
        return try await add(fromFolder: folder)  // reports what is missing
    }

    /// Disk images at the top of a folder or volume.
    public static func innerImages(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "dmg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func add(fromFolder folder: URL) async throws -> D3DMetalCopy {
        guard let lib = Self.findLib(in: folder) else {
            throw ProcessError("No D3DMetal was found in “\(folder.lastPathComponent)”. Choose Apple’s Game Porting Toolkit disk image, or the volume it opens as.")
        }
        let missing = D3DMetalCopy.problems(inLib: lib)
        guard missing.isEmpty else {
            throw ProcessError("This Game Porting Toolkit is missing " + missing.joined(separator: ", ") + ".")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: copy.root.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staging = copy.root.deletingLastPathComponent()
            .appendingPathComponent(".D3DMetal-adding-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        // ditto keeps symbolic links as links and leaves Apple's signatures untouched.
        let r = try await ProcessRunner.runAsync(
            URL(fileURLWithPath: "/usr/bin/ditto"), [lib.path, staging.appendingPathComponent("lib").path], timeout: 600)
        guard r.succeeded else { throw ProcessError("Copying D3DMetal failed: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))") }
        let lost = Self.lostLinks(source: lib, copy: staging.appendingPathComponent("lib"))
        guard lost.isEmpty else { throw ProcessError("Copying D3DMetal lost its links: " + lost.prefix(3).joined(separator: ", ")) }
        // Apple's licence travels with the copy, so it stays next to what it covers.
        if let licence = Self.licence(near: lib, in: folder) {
            try? fm.copyItem(at: licence, to: staging.appendingPathComponent(licence.lastPathComponent))
        }
        let staged = D3DMetalCopy(root: staging)
        guard staged.isUsable else { throw ProcessError("The copied D3DMetal is incomplete.") }
        try? fm.removeItem(at: copy.root)
        try fm.moveItem(at: staging, to: copy.root)
        return copy
    }

    /// A licence file shipped with the toolkit (a PDF or text whose name says so), if there is one.
    static func licence(near lib: URL, in folder: URL) -> URL? {
        let fm = FileManager.default
        var dir = lib
        while dir.path.count >= folder.path.count {
            if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
               let found = items.first(where: { $0.lastPathComponent.lowercased().contains("licen")
                   && ["pdf", "txt", "rtf", "md"].contains($0.pathExtension.lowercased()) }) {
                return found
            }
            if dir.path == folder.path { break }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    public func remove() throws {
        if FileManager.default.fileExists(atPath: copy.root.path) { try FileManager.default.removeItem(at: copy.root) }
    }

    /// Mounts a disk image read-only, out of sight. Apple's licence prompt is never answered here:
    /// a disk image that asks for it has to be opened in Finder by the person first.
    static func attach(_ dmg: URL) async throws -> URL {
        let r = try await ProcessRunner.runAsync(
            URL(fileURLWithPath: "/usr/bin/hdiutil"),
            ["attach", "-nobrowse", "-readonly", "-noautoopen", "-plist", dmg.path], timeout: 300)
        guard r.succeeded, let data = r.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mount = entities.compactMap({ $0["mount-point"] as? String }).first
        else {
            throw ProcessError("The disk image could not be opened here. Open “\(dmg.lastPathComponent)” in Finder (accepting Apple’s licence if it asks), then choose the volume it opens as.")
        }
        return URL(fileURLWithPath: mount, isDirectory: true)
    }

    static func detach(_ mount: URL) async {
        _ = try? await ProcessRunner.runAsync(URL(fileURLWithPath: "/usr/bin/hdiutil"), ["detach", mount.path, "-quiet"], timeout: 120)
    }
}

extension Diagnostics {
    /// `--d3dmetal status | add <dmg or folder> | remove`.
    public static func d3dmetal(_ arguments: [String], print say: @escaping Say = { print($0) }) async -> Int32 {
        let store = D3DMetalStore()
        switch arguments.first {
        case "add":
            guard arguments.count > 1 else { say("Usage: --d3dmetal add <Game Porting Toolkit .dmg, volume or folder>"); return 64 }
            let source = URL(fileURLWithPath: (arguments[1] as NSString).expandingTildeInPath)
            do {
                let copy = try await store.add(from: source)
                say("Added D3DMetal \(copy.version ?? "(unknown version)") at \(copy.root.path)")
                return 0
            } catch {
                say("FAIL: \(error.localizedDescription)")
                return 1
            }
        case "remove":
            do { try store.remove(); say("Removed \(store.copy.root.path)"); return 0 }
            catch { say("FAIL: \(error.localizedDescription)"); return 1 }
        case "status", nil:
            if let copy = store.current {
                say("D3DMetal \(copy.version ?? "(unknown version)") at \(copy.root.path)")
            } else {
                let missing = D3DMetalCopy.problems(inLib: store.copy.lib)
                say(FileManager.default.fileExists(atPath: store.copy.root.path)
                    ? "D3DMetal at \(store.copy.root.path) is incomplete: missing \(missing.joined(separator: ", "))"
                    : "No D3DMetal added. Download Apple's Game Porting Toolkit and run --d3dmetal add <dmg>.")
            }
            return 0
        default:
            say("Usage: --d3dmetal status | add <dmg or folder> | remove")
            return 64
        }
    }
}
