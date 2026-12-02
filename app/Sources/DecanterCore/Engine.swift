import CryptoKit
import Foundation

/// How Direct3D is turned into something the Mac can draw.
public enum GraphicsMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Wine's own Direct3D (OpenGL). Fine for old and simple programs.
    case wineDefault = "wine"
    /// Direct3D 10/11 translated straight to Metal by DXMT. The choice for most games.
    case dxmt
    /// Direct3D 10/11 translated to Vulkan by DXVK, then to Metal by MoltenVK.
    case dxvk
    /// Direct3D 11 and 12 translated to Metal by Apple's D3DMetal, from the person's own copy of
    /// the Game Porting Toolkit. 64-bit programs only.
    case d3dmetal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wineDefault: "Wine’s own"
        case .dxmt: "DXMT (Direct3D 10/11 to Metal)"
        case .dxvk: "DXVK (Direct3D 10/11 to Vulkan)"
        case .d3dmetal: "D3DMetal (Direct3D 11/12 to Metal, Apple)"
        }
    }

    public var summary: String {
        switch self {
        case .wineDefault: "Wine’s built-in Direct3D. Good for older and simple programs."
        case .dxmt: "Draws Direct3D 10 and 11 games with Metal. The usual choice for games."
        case .dxvk: "An alternative for programs that show a black or empty window with Metal."
        case .d3dmetal: "Apple’s translator from your Game Porting Toolkit, for DirectX 11 and 12 games. 32-bit programs in the bottle use DXMT."
        }
    }
}

/// An installed engine: a Wine build plus the libraries and graphics layers that go with it.
public struct Engine: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var root: URL

    public init(id: String, name: String, root: URL) {
        self.id = id
        self.name = name
        self.root = root.standardizedFileURL
    }

    public var wineRoot: URL { root.appendingPathComponent("engine", isDirectory: true) }
    public var frameworks: URL { root.appendingPathComponent("frameworks", isDirectory: true) }
    public var runtime: WineRuntime { WineRuntime(root: wineRoot, source: .engine) }

    /// The folder Wine searches before its own DLLs for this graphics mode. D3DMetal is not part
    /// of the engine: it comes from the person's own copy, when one has been added.
    public func overlay(for mode: GraphicsMode, d3dmetal: D3DMetalCopy? = D3DMetalStore().current) -> URL? {
        let folder: URL
        switch mode {
        case .wineDefault: return nil
        case .d3dmetal: guard let d3dmetal else { return nil }; folder = d3dmetal.wineFolder
        case .dxmt: folder = root.appendingPathComponent("renderers/dxmt/wine", isDirectory: true)
        case .dxvk: folder = frameworks.appendingPathComponent("renderer/dxvk/wine", isDirectory: true)
        }
        return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
    }

    public func supports(_ mode: GraphicsMode, d3dmetal: D3DMetalCopy? = D3DMetalStore().current) -> Bool {
        mode == .wineDefault || overlay(for: mode, d3dmetal: d3dmetal) != nil
    }

    public var supportedGraphics: [GraphicsMode] {
        let copy = D3DMetalStore().current
        return GraphicsMode.allCases.filter { supports($0, d3dmetal: copy) }
    }

    /// What every program on this engine needs to find its libraries.
    public func environment() -> [String: String] {
        let f = frameworks.path
        return [
            "DYLD_FALLBACK_FRAMEWORK_PATH": f,
            "DYLD_FALLBACK_LIBRARY_PATH": "\(f):\(f)/GStreamer.framework/Versions/1.0/lib",
            "GST_PLUGIN_PATH": "\(f)/GStreamer.framework/Versions/1.0/lib/gstreamer-1.0",
            // Launchers draw their sign-in page from a second process; DXMT only allows that when asked.
            "DXMT_ALLOW_CROSS_PROCESS_SWAPCHAIN": "1",
        ]
    }
}

/// Where engines are kept. They are large and shared by every bottle, so they stay in the
/// app's normal data folder even when `DECANTER_DATA_ROOT` moves the bottles elsewhere.
public struct EngineStore: Sendable {
    public let enginesFolder: URL

    public init(enginesFolder: URL = EngineStore.defaultFolder()) {
        self.enginesFolder = enginesFolder.standardizedFileURL
    }

    public static func defaultFolder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let custom = environment[AppInfo.enginesRootEnvironmentKey], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(AppInfo.name, isDirectory: true)
            .appendingPathComponent("Engines", isDirectory: true)
    }

    struct Record: Codable {
        var id: String
        var name: String?
    }

    public func folder(for id: String) -> URL { enginesFolder.appendingPathComponent(id, isDirectory: true) }

    public func engine(id: String?) -> Engine? {
        guard let id, !id.isEmpty, !id.contains("/"), !id.hasPrefix(".") else { return nil }
        return load(folder(for: id))
    }

    public func installed() -> [Engine] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: enginesFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return [] }
        return items.compactMap(load).sorted { $0.id < $1.id }
    }

    /// The engine a Wine folder belongs to, if it is one of ours.
    public func engine(containing wineRoot: URL) -> Engine? {
        let path = wineRoot.resolvingSymlinksInPath().standardizedFileURL.path
        return installed().first { $0.wineRoot.resolvingSymlinksInPath().standardizedFileURL.path == path }
    }

    func load(_ folder: URL) -> Engine? {
        let wine = folder.appendingPathComponent("engine", isDirectory: true)
        guard WineRuntime.isRuntime(wine) else { return nil }
        let record = (try? Data(contentsOf: folder.appendingPathComponent("engine.json")))
            .flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
        let id = folder.lastPathComponent
        let known = EngineCatalog.descriptor(id: id)?.name
        return Engine(id: id, name: known ?? record?.name ?? id, root: folder)
    }
}

/// One download that an engine is assembled from.
public struct EnginePart: Sendable, Hashable {
    public var name: String
    public var url: URL
    /// The SHA-256 the download must have. A file that does not match is deleted, never unpacked.
    public var sha256: String
    public var size: Int64
    public var fileName: String
    /// The folder or file inside the archive that is kept.
    public var subpath: String
    /// Where it goes inside the engine folder.
    public var destination: String
    public var license: String
    public var madeBy: String
}

public struct EngineDescriptor: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String
    public var parts: [EnginePart]
    /// Paths inside the engine folder that are deleted after unpacking.
    public var remove: [String]
    /// Anything whose file name contains one of these (any letter case) is deleted too, and the
    /// install fails if one is still there afterwards. Used to keep Apple's D3DMetal out.
    public var forbiddenNames: [String] = []

    public var downloadSize: Int64 { parts.reduce(0) { $0 + $1.size } }
}

public enum EngineCatalog {
    /// Wine 11 built from the publicly released CrossOver 26.3 Wine source (LGPL), with DXMT.
    /// The part list and hashes are the ones the open-source Highball project publishes for its
    /// engine `x64-crossover26.3-r35`. Apple's D3DMetal, which the library pack also carries, is
    /// under Apple's own licence and is removed after unpacking.
    public static let gaming = EngineDescriptor(
        id: "wine11-cx26.3-r35",
        name: "Gaming engine (Wine 11 with DXMT)",
        summary: "Wine 11 with the DXMT and DXVK graphics layers, for Direct3D 10 and 11 games.",
        parts: [
            EnginePart(
                name: "Wine 11",
                url: URL(string: "https://github.com/gauthierpiarrette/highball-engine/releases/download/engine-wine-11.0-20261114T185735Z-fiber-mirror-switch/engine-wine-11.0-20261114T185735Z-fiber-mirror-switch.tar.gz")!,
                sha256: "ee1609f037b77d9a1896f3444c7d939ce91f39c81ffa729fdf4d6bdddb34af89",
                size: 335_457_194, fileName: "wine.tar.gz", subpath: "engine", destination: "engine",
                license: "LGPL-2.1 or later",
                madeBy: "Wine and CodeWeavers (source), built by the Highball project"),
            EnginePart(
                name: "Libraries",
                url: URL(string: "https://github.com/Sikarugir-App/Template/releases/download/v1.0/Template-1.0.11.tar.xz")!,
                sha256: "9fa15479e7ff6abd99c1d07be285fb95f41fc6991586502427152b1f7d6ccb8a",
                size: 84_533_420, fileName: "libraries.tar.xz",
                subpath: "Template-1.0.11.app/Contents/Frameworks", destination: "frameworks",
                license: "Mixed open-source licences (GStreamer LGPL, MoltenVK Apache-2.0, DXVK zlib and others)",
                madeBy: "The Sikarugir project"),
            EnginePart(
                name: "DXMT",
                url: URL(string: "https://github.com/gauthierpiarrette/highball-engine/releases/download/dxmt-highball-20260930T161516Z-a444716/dxmt-highball-20260930T161516Z-a444716.tar.gz")!,
                sha256: "96feaf5d98d3c6cdc3edea9503e2891d435df8d5bfdf7d3f6998a56ec62bbd58",
                size: 18_923_969, fileName: "dxmt.tar.gz", subpath: "highball", destination: "renderers/dxmt/wine",
                license: "MIT",
                madeBy: "Feifan He (DXMT), with the Highball project’s changes"),
            EnginePart(
                name: "MoltenVK",
                url: URL(string: "https://github.com/gauthierpiarrette/highball/releases/download/engine-components/moltenvk-1.4.2-shadow-import-1-linear-fallback-1-shadow-readback-1-device-memory-cap-1-cache-drawid-present-1-lenient-interfaces-1-x86_64.tar.gz")!,
                sha256: "662d7c064ad51bbb20b96b3f13415462cfa89a2deb8a57cf651d068bbfbcdf69",
                size: 1_736_604, fileName: "moltenvk.tar.gz", subpath: "libMoltenVK.dylib",
                destination: "frameworks/libMoltenVK.dylib",
                license: "Apache-2.0",
                madeBy: "The Khronos Group (MoltenVK), built by the Highball project"),
        ],
        remove: ["frameworks/renderer/d3dmetal", "frameworks/renderer/apple_gptk"],
        forbiddenNames: ["d3dmetal", "gptk", "libd3dshared"])

    public static let all = [gaming]

    public static func descriptor(id: String) -> EngineDescriptor? { all.first { $0.id == id } }
}

public enum EngineError: Error, LocalizedError, Sendable, Equatable {
    case downloadFailed(String, String)
    case hashMismatch(part: String, expected: String, actual: String)
    case unpackFailed(String, String)
    case missingContent(String, String)
    case unwantedContent(String)

    public var errorDescription: String? {
        switch self {
        case .downloadFailed(let part, let why): "Downloading \(part) failed: \(why)"
        case .hashMismatch(let part, let expected, let actual):
            "\(part) did not match its expected checksum, so it was deleted and nothing was installed. Expected \(expected), got \(actual)."
        case .unpackFailed(let part, let why): "Unpacking \(part) failed: \(why)"
        case .missingContent(let part, let path): "\(part) did not contain “\(path)”."
        case .unwantedContent(let name): "The engine still contained “\(name)”, which Decanter does not keep, so nothing was installed."
        }
    }
}

/// Downloads an engine's parts, checks every checksum, and only then puts the engine in place.
public struct EngineInstaller: Sendable {
    public typealias Progress = @Sendable (Double, String) -> Void

    public init() {}

    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Files and folders under `root` whose name contains one of `names`, outermost first.
    public static func forbiddenItems(in root: URL, names: [String]) -> [URL] {
        guard !names.isEmpty, let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil, options: []) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent.lowercased()
            if names.contains(where: { name.contains($0.lowercased()) }) {
                found.append(url)
                walker.skipDescendants()
            }
        }
        return found
    }

    /// Installs the engine and returns it. An engine that is already there is returned as is.
    public func install(
        _ descriptor: EngineDescriptor, into store: EngineStore, progress: Progress? = nil
    ) async throws -> Engine {
        if let existing = store.engine(id: descriptor.id) { return existing }
        let fm = FileManager.default
        let work = store.enginesFolder.appendingPathComponent(".installing-\(descriptor.id)", isDirectory: true)
        let staging = work.appendingPathComponent("engine-root", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        let total = max(descriptor.downloadSize, 1)
        var done: Int64 = 0
        for part in descriptor.parts {
            let file = work.appendingPathComponent(part.fileName)
            let megabytes = part.size / 1_048_576
            // A finished download from an earlier try is reused if it still has the right checksum.
            let alreadyGood = fm.fileExists(atPath: file.path) && (try? Self.sha256(of: file)) == part.sha256
            if !alreadyGood {
                try? fm.removeItem(at: file)
                let base = done
                let watcher = Task.detached {
                    while !Task.isCancelled {
                        let got = Self.fileSize(file)
                        progress?(0.9 * Double(base + got) / Double(total), "Downloading \(part.name) (\(megabytes) MB)")
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                }
                let result = try await ProcessRunner.runAsync(
                    URL(fileURLWithPath: "/usr/bin/curl"),
                    ["-fL", "--retry", "3", "--silent", "--show-error", "-o", file.path, part.url.absoluteString],
                    timeout: 3600)
                watcher.cancel()
                guard result.succeeded else {
                    try? fm.removeItem(at: file)
                    throw EngineError.downloadFailed(part.name, result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            progress?(0.9 * Double(done + part.size) / Double(total), "Checking \(part.name)")
            let actual = try Self.sha256(of: file)
            guard actual == part.sha256 else {
                try? fm.removeItem(at: file)
                throw EngineError.hashMismatch(part: part.name, expected: part.sha256, actual: actual)
            }
            done += part.size
        }

        for (index, part) in descriptor.parts.enumerated() {
            progress?(0.9 + 0.09 * Double(index) / Double(descriptor.parts.count), "Unpacking \(part.name)")
            let scratch = work.appendingPathComponent("unpack-\(index)", isDirectory: true)
            try? fm.removeItem(at: scratch)
            try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
            let r = try await ProcessRunner.runAsync(
                URL(fileURLWithPath: "/usr/bin/tar"),
                ["-xf", work.appendingPathComponent(part.fileName).path, "-C", scratch.path], timeout: 1800)
            guard r.succeeded else {
                throw EngineError.unpackFailed(part.name, r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let source = scratch.appendingPathComponent(part.subpath)
            guard fm.fileExists(atPath: source.path) else { throw EngineError.missingContent(part.name, part.subpath) }
            let target = staging.appendingPathComponent(part.destination)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: source, to: target)
            try? fm.removeItem(at: scratch)
        }
        for path in descriptor.remove {
            try? fm.removeItem(at: staging.appendingPathComponent(path))
        }
        for found in Self.forbiddenItems(in: staging, names: descriptor.forbiddenNames) {
            try? fm.removeItem(at: found)
        }
        if let left = Self.forbiddenItems(in: staging, names: descriptor.forbiddenNames).first {
            throw EngineError.unwantedContent(left.lastPathComponent)
        }

        let record = EngineStore.Record(id: descriptor.id, name: descriptor.name)
        try JSONEncoder.decanter.encode(record).write(to: staging.appendingPathComponent("engine.json"))
        guard WineRuntime.isRuntime(staging.appendingPathComponent("engine")) else {
            throw EngineError.missingContent(descriptor.name, "engine/bin/wine")
        }

        progress?(0.99, "Finishing")
        let final = store.folder(for: descriptor.id)
        try? fm.removeItem(at: final)
        try fm.moveItem(at: staging, to: final)
        try? fm.removeItem(at: work)
        guard let engine = store.engine(id: descriptor.id) else {
            throw EngineError.missingContent(descriptor.name, "engine/bin/wine")
        }
        progress?(1.0, "Engine is ready")
        return engine
    }
}
