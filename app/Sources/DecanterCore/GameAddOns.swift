import Foundation

/// One Microsoft installer an add-on runs, pinned by address and SHA-256.
public struct AddOnFile: Sendable, Hashable {
    public var url: URL
    public var fileName: String
    public var sha256: String
    public var size: Int64
    public var arguments: [String]
    /// A program the installer unpacked into the bottle, run afterwards (path inside the bottle folder).
    public var then: (path: String, arguments: [String])?

    public static func == (a: AddOnFile, b: AddOnFile) -> Bool { a.url == b.url && a.sha256 == b.sha256 }
    public func hash(into h: inout Hasher) { h.combine(url); h.combine(sha256) }
}

/// Microsoft runtimes many Windows games expect to find, installed silently into a bottle.
///
/// The files are Microsoft's own redistributables, fetched from Microsoft at the moment they are
/// installed and checked against the SHA-256 recorded here. Decanter does not ship them.
public struct GameAddOn: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var summary: String
    public var files: [AddOnFile]
    /// Files that must be in the bottle afterwards as Microsoft's own, not Wine's placeholders.
    public var proof: [String]
    /// DLLs to load from Microsoft's files first. Wine otherwise keeps using its own copies
    /// of system DLLs even after an installer has put Microsoft's next to them.
    public var nativeDLLs: [String]

    public var downloadSize: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Exit codes that mean the installer did its job: 3010 is "restart needed",
    /// 1638 is "a newer version is already installed".
    public static let successCodes: Set<Int32> = [0, 3010, 1638]

    public static let visualCpp = GameAddOn(
        id: "vcredist",
        title: "Visual C++ 2015–2022",
        summary: "Microsoft’s C++ libraries. Most games made since 2015 need them.",
        files: [
            AddOnFile(
                url: URL(string: "https://download.visualstudio.microsoft.com/download/pr/e9604e21-4b79-4096-a4b3-1b63d4b55b4d/CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B/VC_redist.x64.exe")!,
                fileName: "VC_redist.x64.exe",
                sha256: "cc0ff0eb1dc3f5188ae6300faef32bf5beeba4bdd6e8e445a9184072096b713b",
                size: 25_635_768, arguments: ["/install", "/quiet", "/norestart"]),
            AddOnFile(
                url: URL(string: "https://download.visualstudio.microsoft.com/download/pr/e9604e21-4b79-4096-a4b3-1b63d4b55b4d/0C09F2611660441084CE0DF425C51C11E147E6447963C3690F97E0B25C55ED64/VC_redist.x86.exe")!,
                fileName: "VC_redist.x86.exe",
                sha256: "0c09f2611660441084ce0df425c51c11e147e6447963c3690f97e0b25c55ed64",
                size: 13_953_392, arguments: ["/install", "/quiet", "/norestart"]),
        ],
        proof: [
            "drive_c/windows/system32/msvcp140.dll", "drive_c/windows/system32/vcruntime140.dll",
            "drive_c/windows/system32/vcruntime140_1.dll",
            "drive_c/windows/syswow64/msvcp140.dll", "drive_c/windows/syswow64/vcruntime140.dll",
        ],
        nativeDLLs: ["concrt140", "msvcp140", "msvcp140_1", "msvcp140_2", "msvcp140_atomic_wait",
                     "msvcp140_codecvt_ids", "vcamp140", "vccorlib140", "vcomp140", "vcruntime140",
                     "vcruntime140_1"])

    public static let dotnet = GameAddOn(
        id: "dotnet-desktop",
        title: ".NET Desktop Runtime 8 and 10",
        summary: "For launchers, mod managers and tools written in today’s .NET.",
        files: [
            AddOnFile(
                url: URL(string: "https://builds.dotnet.microsoft.com/dotnet/WindowsDesktop/8.0.34/windowsdesktop-runtime-8.0.34-win-x64.exe")!,
                fileName: "windowsdesktop-runtime-8.0.34-win-x64.exe",
                sha256: "37aa8a02acc1973ddd7e3de993a02007ccef26b48fa35b09d087fa8ab4602795",
                size: 58_431_296, arguments: ["/install", "/quiet", "/norestart"]),
            AddOnFile(
                url: URL(string: "https://builds.dotnet.microsoft.com/dotnet/WindowsDesktop/10.0.15/windowsdesktop-runtime-10.0.15-win-x64.exe")!,
                fileName: "windowsdesktop-runtime-10.0.15-win-x64.exe",
                sha256: "e61b030c1673edfa3c0844502eff83198c46af9e7df70dfc6e2efc5b11ea513a",
                size: 60_066_584, arguments: ["/install", "/quiet", "/norestart"]),
        ],
        proof: [
            "drive_c/Program Files/dotnet/dotnet.exe",
            "drive_c/Program Files/dotnet/shared/Microsoft.WindowsDesktop.App/8.0.34",
            "drive_c/Program Files/dotnet/shared/Microsoft.WindowsDesktop.App/10.0.15",
        ],
        nativeDLLs: [])

    public static let directX = GameAddOn(
        id: "directx-jun2010",
        title: "DirectX extras (June 2010)",
        summary: "Microsoft’s older Direct3D helpers (D3DX 9 to 11). Programs in this bottle then use them instead of Wine’s.",
        files: [
            AddOnFile(
                url: URL(string: "https://download.microsoft.com/download/8/4/A/84A35BF1-DAFE-4AE8-82AF-AD2AE20B6B14/directx_Jun2010_redist.exe")!,
                fileName: "directx_Jun2010_redist.exe",
                sha256: "053f76dcbb28802e23341b6a787e3b0791c0fa5c8d4d011b1044172dbf89c73b",
                size: 100_275_120,
                arguments: ["/Q", #"/T:C:\windows\temp\decanter-directx"#],
                then: ("drive_c/windows/temp/decanter-directx/DXSETUP.exe", ["/silent"])),
        ],
        proof: ["drive_c/windows/system32/d3dx9_43.dll", "drive_c/windows/syswow64/d3dx9_43.dll"],
        nativeDLLs: [])

    public static let all = [visualCpp, dotnet, directX]

    public static func named(_ id: String) -> GameAddOn? { all.first { $0.id == id.lowercased() } }
}

/// Downloads, checks and installs add-ons.
public struct AddOnInstaller: Sendable {
    public typealias Progress = @Sendable (String) -> Void

    public var controller: WineController
    /// Kept between bottles, so a second bottle does not download the same files again.
    public var downloads: URL

    public init(controller: WineController, downloads: URL) {
        self.controller = controller
        self.downloads = downloads
    }

    /// True when the file is one of Wine's own stand-ins rather than Microsoft's DLL.
    public static func isWinePlaceholder(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 256)) ?? Data(), as: UTF8.self)
        return head.contains("Wine builtin DLL") || head.contains("Wine placeholder DLL")
    }

    /// What is still missing for the add-on to count as installed; empty when it is.
    public static func missing(_ addOn: GameAddOn, in bottle: Bottle) -> [String] {
        addOn.proof.filter { path in
            let url = bottle.url.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: url.path) else { return true }
            return url.pathExtension.lowercased() == "dll" && isWinePlaceholder(url)
        }
    }

    /// Installed means Microsoft's files are in the bottle and Wine is told to use them.
    /// Files another installer left behind (a game's or a launcher's) are not enough on their own.
    public static func isInstalled(_ addOn: GameAddOn, in bottle: Bottle) -> Bool {
        let overridden = Set(bottle.settings.dllOverrides
            .filter { $0.mode == .nativeThenBuiltin || $0.mode == .native }
            .map { $0.dll.lowercased() })
        return missing(addOn, in: bottle).isEmpty && addOn.nativeDLLs.allSatisfy { overridden.contains($0.lowercased()) }
    }

    /// The installer file, downloaded now or reused from an earlier download with the same checksum.
    public func fetch(_ file: AddOnFile) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let target = downloads.appendingPathComponent(file.fileName)
        if fm.fileExists(atPath: target.path), (try? EngineInstaller.sha256(of: target)) == file.sha256 { return target }
        guard file.url.scheme == "https" else { throw ProcessError("The address for \(file.fileName) is not secure (https).") }
        let partial = downloads.appendingPathComponent(file.fileName + ".part")
        try? fm.removeItem(at: partial)
        let r = try await ProcessRunner.runAsync(
            URL(fileURLWithPath: "/usr/bin/curl"),
            ["-fL", "--retry", "3", "--silent", "--show-error", "-o", partial.path, file.url.absoluteString],
            timeout: 3600)
        guard r.succeeded else {
            try? fm.removeItem(at: partial)
            throw ProcessError("Downloading \(file.fileName) failed: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let actual = try EngineInstaller.sha256(of: partial)
        guard actual == file.sha256 else {
            try? fm.removeItem(at: partial)
            throw ProcessError("\(file.fileName) did not match its expected checksum, so it was not used.")
        }
        try? fm.removeItem(at: target)
        try fm.moveItem(at: partial, to: target)
        return target
    }

    /// Wine's stand-ins for the add-on's DLLs can carry a version number as high as Microsoft's,
    /// and Windows Installer then leaves them in place and still reports success. They are
    /// removed first; Wine keeps its own copies elsewhere and can always fall back to them.
    /// Only files with Wine's marker are removed, never Microsoft's.
    @discardableResult
    public static func removePlaceholders(for addOn: GameAddOn, in bottle: Bottle) -> [URL] {
        var removed: [URL] = []
        for dll in addOn.nativeDLLs {
            for folder in ["drive_c/windows/system32", "drive_c/windows/syswow64"] {
                let file = bottle.url.appendingPathComponent(folder).appendingPathComponent(dll + ".dll")
                guard FileManager.default.fileExists(atPath: file.path), isWinePlaceholder(file),
                      (try? FileManager.default.removeItem(at: file)) != nil else { continue }
                removed.append(file)
            }
        }
        return removed
    }

    /// Installs the add-on and returns the bottle with it recorded (the caller saves it).
    /// It only counts as installed when Microsoft's files are really in the bottle afterwards.
    public func install(
        _ addOn: GameAddOn, in bottle: Bottle, progress: Progress? = nil, output: WineController.Output? = nil
    ) async throws -> Bottle {
        Self.removePlaceholders(for: addOn, in: bottle)
        for (index, file) in addOn.files.enumerated() {
            let step = addOn.files.count > 1 ? " (\(index + 1) of \(addOn.files.count))" : ""
            progress?("Downloading \(addOn.title)\(step)…")
            let installer = try await fetch(file)
            progress?("Installing \(addOn.title)\(step)…")
            let r = try await controller.run(bottle, [installer.path] + file.arguments, timeout: 1800, output: output)
            guard GameAddOn.successCodes.contains(r.status) else {
                throw ProcessError("The \(addOn.title) installer stopped with code \(r.status).")
            }
            if let then = file.then {
                let program = bottle.url.appendingPathComponent(then.path)
                guard FileManager.default.fileExists(atPath: program.path) else {
                    throw ProcessError("The \(addOn.title) installer did not unpack \(program.lastPathComponent).")
                }
                let r2 = try await controller.run(
                    bottle, [program.path] + then.arguments,
                    workingDirectory: program.deletingLastPathComponent(), timeout: 1800, output: output)
                // What the installer unpacked is only needed while it runs.
                try? FileManager.default.removeItem(at: program.deletingLastPathComponent())
                guard GameAddOn.successCodes.contains(r2.status) else {
                    throw ProcessError("\(program.lastPathComponent) stopped with code \(r2.status).")
                }
            }
        }
        // An installer that believes it already ran (another program's installer put it there,
        // or an earlier try did) copies nothing; its repair mode puts every file back.
        if !Self.missing(addOn, in: bottle).isEmpty {
            for file in addOn.files where file.arguments.first == "/install" {
                progress?("Repairing \(addOn.title)…")
                let installer = try await fetch(file)
                let r = try await controller.run(
                    bottle, [installer.path, "/repair"] + file.arguments.dropFirst(), timeout: 1800, output: output)
                guard GameAddOn.successCodes.contains(r.status) else {
                    throw ProcessError("The \(addOn.title) repair stopped with code \(r.status).")
                }
            }
        }
        let missing = Self.missing(addOn, in: bottle)
        guard missing.isEmpty else {
            throw ProcessError("The \(addOn.title) installer finished, but these are still missing: "
                + missing.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
        }
        var updated = bottle
        updated.settings.addOns = Self.record(addOn, in: updated.settings.addOns)
        updated.settings.dllOverrides = Self.preferNative(addOn.nativeDLLs, in: updated.settings.dllOverrides)
        return updated
    }

    public static func record(_ addOn: GameAddOn, in list: [String]) -> [String] {
        list.contains(addOn.id) ? list : list + [addOn.id]
    }

    /// Adds "Microsoft's first, then Wine's" for each DLL the person has not set themselves.
    public static func preferNative(_ dlls: [String], in overrides: [DLLOverride]) -> [DLLOverride] {
        var result = overrides
        for dll in dlls where !result.contains(where: { $0.dll.caseInsensitiveCompare(dll) == .orderedSame }) {
            result.append(DLLOverride(dll: dll, mode: .nativeThenBuiltin))
        }
        return result
    }
}

/// `--addons list|install <id> --bottle <name>`: game add-ons from the command line.
extension Diagnostics {
    public static func addOns(_ arguments: [String], print say: @escaping Say = { print($0) }) async -> Int32 {
        let action = arguments.first ?? "list"
        let bottleName = arguments.firstIndex(of: "--bottle").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        guard let bottleName, let (store, bottle) = findBottle(bottleName, say: say) else {
            say("Say which bottle: --addons list|install <id> --bottle <name>")
            say("Add-ons: " + GameAddOn.all.map(\.id).joined(separator: ", "))
            return 64
        }
        switch action {
        case "list":
            for a in GameAddOn.all {
                let state = AddOnInstaller.isInstalled(a, in: bottle) ? "installed"
                    : AddOnInstaller.missing(a, in: bottle).isEmpty ? "files present, not in use" : "not installed"
                say("\(a.id)\t\(a.title)\t\(a.downloadSize / 1_048_576) MB\t\(state)")
            }
            return 0
        case "install":
            guard arguments.count > 1, let addOn = GameAddOn.named(arguments[1]) else {
                say("Which add-on? " + GameAddOn.all.map(\.id).joined(separator: ", "))
                return 64
            }
            let installer = AddOnInstaller(
                controller: defaultController(),
                downloads: store.dataRoot.appendingPathComponent("Downloads/AddOns", isDirectory: true))
            do {
                let updated = try await installer.install(addOn, in: bottle, progress: { say($0) }) { _, line in say("  \(line)") }
                try store.save(updated)
                say("\(addOn.title) is installed in “\(bottle.name)”.")
                if !addOn.nativeDLLs.isEmpty {
                    say("Microsoft's copies are now used first for: " + addOn.nativeDLLs.joined(separator: ", "))
                }
                return 0
            } catch {
                say("Could not install \(addOn.title): \(error.localizedDescription)")
                return 1
            }
        default:
            say("Unknown action. Use: --addons list|install <id> --bottle <name>")
            return 64
        }
    }
}
