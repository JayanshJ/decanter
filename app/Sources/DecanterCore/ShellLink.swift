import Foundation

/// The parts of a Windows shortcut (.lnk) file that matter for starting a program.
/// Follows the published Shell Link binary file format.
public struct ShellLink: Equatable, Sendable {
    public var targetPath: String?
    public var relativePath: String?
    public var workingDirectory: String?
    public var arguments: String?
    public var description: String?
    public var iconLocation: String?

    public init(
        targetPath: String? = nil, relativePath: String? = nil, workingDirectory: String? = nil,
        arguments: String? = nil, description: String? = nil, iconLocation: String? = nil
    ) {
        self.targetPath = targetPath
        self.relativePath = relativePath
        self.workingDirectory = workingDirectory
        self.arguments = arguments
        self.description = description
        self.iconLocation = iconLocation
    }

    struct Flags: OptionSet {
        let rawValue: UInt32
        static let hasTargetIDList = Flags(rawValue: 1 << 0)
        static let hasLinkInfo = Flags(rawValue: 1 << 1)
        static let hasName = Flags(rawValue: 1 << 2)
        static let hasRelativePath = Flags(rawValue: 1 << 3)
        static let hasWorkingDir = Flags(rawValue: 1 << 4)
        static let hasArguments = Flags(rawValue: 1 << 5)
        static let hasIconLocation = Flags(rawValue: 1 << 6)
        static let isUnicode = Flags(rawValue: 1 << 7)
    }

    static let headerSize: UInt32 = 0x4C
    static let linkCLSID: [UInt8] = [
        0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46,
    ]

    public enum ParseError: Error, Equatable { case notAShortcut, truncated }

    public static func parse(contentsOf url: URL) throws -> ShellLink {
        try parse(Data(contentsOf: url))
    }

    public static func parse(_ data: Data) throws -> ShellLink {
        var r = Reader(bytes: [UInt8](data))
        guard try r.u32() == headerSize else { throw ParseError.notAShortcut }
        guard try r.bytes(16) == linkCLSID else { throw ParseError.notAShortcut }
        let flags = Flags(rawValue: try r.u32())
        r.offset = Int(headerSize)

        if flags.contains(.hasTargetIDList) {
            let size = Int(try r.u16())
            try r.skip(size)
        }

        var link = ShellLink()
        if flags.contains(.hasLinkInfo) {
            let start = r.offset
            let size = Int(try r.u32())
            let infoHeaderSize = try r.u32()
            let infoFlags = try r.u32()
            _ = try r.u32() // volume ID offset
            let localBaseOffset = Int(try r.u32())
            _ = try r.u32() // common network relative link offset
            let suffixOffset = Int(try r.u32())
            var unicodeBase: Int?
            var unicodeSuffix: Int?
            if infoHeaderSize >= 0x24 {
                unicodeBase = Int(try r.u32())
                unicodeSuffix = Int(try r.u32())
            }
            if infoFlags & 1 != 0 { // VolumeIDAndLocalBasePath
                var base: String?
                if let ub = unicodeBase, ub > 0 { base = r.utf16CString(at: start + ub) }
                if base == nil || base?.isEmpty == true { base = r.ansiCString(at: start + localBaseOffset) }
                var suffix: String?
                if let us = unicodeSuffix, us > 0 { suffix = r.utf16CString(at: start + us) }
                if suffix == nil, suffixOffset > 0 { suffix = r.ansiCString(at: start + suffixOffset) }
                if let base, !base.isEmpty {
                    link.targetPath = base + (suffix ?? "")
                }
            }
            r.offset = start + size
        }

        let unicode = flags.contains(.isUnicode)
        if flags.contains(.hasName) { link.description = try r.countedString(unicode: unicode) }
        if flags.contains(.hasRelativePath) { link.relativePath = try r.countedString(unicode: unicode) }
        if flags.contains(.hasWorkingDir) { link.workingDirectory = try r.countedString(unicode: unicode) }
        if flags.contains(.hasArguments) { link.arguments = try r.countedString(unicode: unicode) }
        if flags.contains(.hasIconLocation) { link.iconLocation = try r.countedString(unicode: unicode) }
        return link
    }

    /// Writes a minimal shortcut (LinkInfo with a local path plus string data). Used by tests.
    public func encoded() -> Data {
        var flags: Flags = [.isUnicode]
        if targetPath != nil { flags.insert(.hasLinkInfo) }
        if description != nil { flags.insert(.hasName) }
        if relativePath != nil { flags.insert(.hasRelativePath) }
        if workingDirectory != nil { flags.insert(.hasWorkingDir) }
        if arguments != nil { flags.insert(.hasArguments) }
        if iconLocation != nil { flags.insert(.hasIconLocation) }

        var w = Writer()
        w.u32(Self.headerSize)
        w.bytes(Self.linkCLSID)
        w.u32(flags.rawValue)
        w.u32(0x20) // file attributes: archive
        w.bytes([UInt8](repeating: 0, count: 24)) // three FILETIMEs
        w.u32(0); w.u32(0); w.u32(1) // size, icon index, show normal
        w.u16(0); w.u16(0); w.u32(0); w.u32(0) // hotkey + reserved
        precondition(w.data.count == Int(Self.headerSize))

        if let targetPath {
            let volume: [UInt8] = { var v = Writer(); v.u32(0x10); v.u32(3); v.u32(0); v.u32(0x10); return v.data }()
            let headerLen = 0x1C
            let volumeOffset = headerLen
            let baseOffset = volumeOffset + volume.count
            let base = Array(targetPath.utf8) + [0]
            let suffixOffset = baseOffset + base.count
            let suffix: [UInt8] = [0]
            let total = suffixOffset + suffix.count
            w.u32(UInt32(total)); w.u32(UInt32(headerLen)); w.u32(1)
            w.u32(UInt32(volumeOffset)); w.u32(UInt32(baseOffset)); w.u32(0); w.u32(UInt32(suffixOffset))
            w.bytes(volume); w.bytes(base); w.bytes(suffix)
        }
        for s in [description, relativePath, workingDirectory, arguments, iconLocation] {
            guard let s else { continue }
            let units = Array(s.utf16)
            w.u16(UInt16(units.count))
            units.forEach { w.u16($0) }
        }
        return Data(w.data)
    }
}

private struct Reader {
    let bytes: [UInt8]
    var offset = 0

    mutating func u16() throws -> UInt16 {
        guard offset + 2 <= bytes.count else { throw ShellLink.ParseError.truncated }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    mutating func u32() throws -> UInt32 {
        guard offset + 4 <= bytes.count else { throw ShellLink.ParseError.truncated }
        defer { offset += 4 }
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << (8 * UInt32($1)) }
    }

    mutating func bytes(_ n: Int) throws -> [UInt8] {
        guard offset + n <= bytes.count else { throw ShellLink.ParseError.truncated }
        defer { offset += n }
        return Array(bytes[offset..<offset + n])
    }

    mutating func skip(_ n: Int) throws {
        guard offset + n <= bytes.count else { throw ShellLink.ParseError.truncated }
        offset += n
    }

    func ansiCString(at index: Int) -> String? {
        guard index >= 0, index < bytes.count else { return nil }
        var end = index
        while end < bytes.count, bytes[end] != 0 { end += 1 }
        let slice = Array(bytes[index..<end])
        return String(bytes: slice, encoding: .utf8) ?? String(bytes: slice, encoding: .windowsCP1252)
    }

    func utf16CString(at index: Int) -> String? {
        guard index >= 0, index + 1 < bytes.count else { return nil }
        var units: [UInt16] = []
        var i = index
        while i + 1 < bytes.count {
            let u = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
            if u == 0 { break }
            units.append(u)
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    mutating func countedString(unicode: Bool) throws -> String {
        let count = Int(try u16())
        if unicode {
            var units: [UInt16] = []
            units.reserveCapacity(count)
            for _ in 0..<count { units.append(try u16()) }
            return Self.untilNull(String(decoding: units, as: UTF16.self))
        }
        let raw = try bytes(count)
        return Self.untilNull(String(bytes: raw, encoding: .windowsCP1252) ?? String(decoding: raw, as: UTF8.self))
    }

    /// Some installers write a string's terminating null inside the counted text, or write an
    /// "empty" string as one null character. Nothing after a null is part of the value.
    static func untilNull(_ s: String) -> String {
        guard let end = s.unicodeScalars.firstIndex(of: "\u{0}") else { return s }
        return String(s.unicodeScalars[..<end])
    }
}

private struct Writer {
    var data: [UInt8] = []
    mutating func u16(_ v: UInt16) { data += [UInt8(v & 0xFF), UInt8(v >> 8)] }
    mutating func u32(_ v: UInt32) { for i in 0..<4 { data.append(UInt8((v >> (8 * UInt32(i))) & 0xFF)) } }
    mutating func bytes(_ b: [UInt8]) { data += b }
}
