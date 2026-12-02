import Foundation

/// What the Direct3D 11 test program reported.
public struct GraphicsReport: Sendable, Equatable {
    public enum Layer: String, Sendable, Equatable {
        case dxmt = "DXMT (Metal)"
        case dxvk = "DXVK (Vulkan)"
        case d3dmetal = "D3DMetal (Apple)"
        case wine = "Wine’s own"
        case other = "Another layer"
        case unknown = "Unknown"
    }

    /// The graphics card the program was told it has, e.g. "Apple M4".
    public var adapter: String?
    public var layer: Layer
    /// True when the drawn pixels read back exactly right.
    public var pixelsCorrect: Bool
    /// The step that failed, if one did.
    public var failure: String?
    public var output: String

    public var passed: Bool { pixelsCorrect && failure == nil }

    public var summary: String {
        var parts: [String] = []
        parts.append(passed ? "drawing is correct" : "drawing failed\(failure.map { " at \($0)" } ?? "")")
        parts.append("layer: \(layer.rawValue)")
        if let adapter { parts.append("graphics card seen by Windows: \(adapter)") }
        return parts.joined(separator: ", ")
    }
}

/// A tiny Windows program that draws with Direct3D 11 offscreen and reads the result back.
/// It tells real translation to Metal apart from Wine's fallback, which also "starts".
public enum GraphicsProbe {
    /// `libraries` is the macOS loader's list of what it loaded (`DYLD_PRINT_LIBRARIES`), asked
    /// for only when D3DMetal is tried: Apple's framework appearing there is the proof it drew.
    public static func parse(_ output: String, libraries: String = "") -> GraphicsReport {
        var adapter: String?
        var loaded: [String: Bool] = [:]
        var pixels = false
        var failure: String?
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("adapter = ") {
                let rest = line.dropFirst("adapter = ".count)
                adapter = (rest.range(of: " (vendor").map { String(rest[..<$0.lowerBound]) } ?? String(rest))
            } else if line.hasPrefix("module ") {
                let parts = line.dropFirst("module ".count).components(separatedBy: " = ")
                if parts.count == 2 { loaded[parts[0].lowercased()] = !parts[1].contains("(not loaded)") }
            } else if line == "RESULT pixels correct" {
                pixels = true
            } else if line.hasPrefix("FAIL ") {
                failure = String(line.dropFirst(5))
            }
        }
        let layer: GraphicsReport.Layer
        if loaded["winemetal.dll"] == true { layer = .dxmt }
        else if loaded["vulkan-1.dll"] == true { layer = .dxvk }
        else if loaded["wined3d.dll"] == true { layer = .wine }
        else if libraries.contains("/D3DMetal.framework/") { layer = .d3dmetal }
        else if loaded["d3d11.dll"] == true { layer = .other }
        else { layer = .unknown }
        return GraphicsReport(adapter: adapter, layer: layer, pixelsCorrect: pixels, failure: failure, output: output)
    }

    /// Writes the embedded test program into a folder and returns its path.
    public static func writeProgram(to folder: URL) throws -> URL {
        guard let data = Data(base64Encoded: GraphicsProbeData.base64, options: .ignoreUnknownCharacters) else {
            throw ProcessError("The built-in graphics test program is damaged.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("d3d11probe.exe")
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Runs the test in a bottle with the given graphics mode (nil follows the bottle).
    public static func run(
        controller: WineController, bottle: Bottle, graphics: GraphicsMode? = nil
    ) async throws -> GraphicsReport {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(AppInfo.name)-GraphicsTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = try writeProgram(to: folder)
        let apple = (graphics ?? bottle.settings.graphics) == .d3dmetal
        let r = try await controller.run(bottle, [program.path], timeout: 180, graphics: graphics,
                                         extraEnvironment: apple ? ["DYLD_PRINT_LIBRARIES": "1"] : [:])
        var report = parse(r.stdout, libraries: apple ? r.stderr : "")
        if r.timedOut { report.failure = "the test took too long" }
        else if report.failure == nil && !report.pixelsCorrect && r.status != 0 {
            report.failure = "the test program stopped with exit code \(r.status)"
        }
        return report
    }
}
