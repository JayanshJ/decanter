import Foundation

/// Which stream a line of output came from.
public enum OutputStream: String, Sendable {
    case stdout, stderr, info
}

/// The result of a finished command.
public struct ProcessResult: Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool

    public var succeeded: Bool { status == 0 && !timedOut }
}

public struct ProcessError: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// A thread-safe byte buffer that splits output into lines as it arrives.
final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var all = Data()
    private var pending = Data()
    private let onLine: (@Sendable (String) -> Void)?

    init(onLine: (@Sendable (String) -> Void)?) {
        self.onLine = onLine
    }

    func append(_ data: Data) {
        var lines: [String] = []
        lock.lock()
        all.append(data)
        pending.append(data)
        while let nl = pending.firstIndex(of: 0x0A) {
            let lineData = pending[pending.startIndex..<nl]
            pending.removeSubrange(pending.startIndex...nl)
            lines.append(Self.decode(lineData))
        }
        lock.unlock()
        if let onLine { lines.forEach(onLine) }
    }

    /// Emits whatever is left without a trailing newline.
    func flush() {
        lock.lock()
        let rest = pending
        pending.removeAll()
        lock.unlock()
        if !rest.isEmpty, let onLine { onLine(Self.decode(rest)) }
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: all, as: UTF8.self)
    }

    private static func decode(_ data: Data) -> String {
        var s = String(decoding: data, as: UTF8.self)
        while s.hasSuffix("\r") { s.removeLast() }
        return s
    }
}

/// A one-shot signal that can be waited on from any thread.
final class ExitSignal: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var fired = false

    func fire() {
        lock.lock()
        fired = true
        let w = waiters
        waiters.removeAll()
        lock.unlock()
        semaphore.signal()
        w.forEach { $0.resume() }
    }

    /// Can be called any number of times, from any number of threads.
    func wait(timeout: TimeInterval?) -> Bool {
        lock.lock()
        let done = fired
        lock.unlock()
        if done { return true }
        let ok: Bool
        if let timeout {
            ok = semaphore.wait(timeout: .now() + timeout) == .success
        } else {
            semaphore.wait()
            ok = true
        }
        // Pass the signal on so the next waiter wakes too.
        if ok { semaphore.signal() }
        return ok
    }

    func waitAsync() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if fired {
                lock.unlock()
                c.resume()
            } else {
                waiters.append(c)
                lock.unlock()
            }
        }
    }
}

/// A running child process with live output.
///
/// Wine's helper processes (wineserver, services) can inherit the output pipes and outlive the
/// program, so completion is decided by the process exiting, never by the pipes reaching their end.
public final class RunningProcess: @unchecked Sendable, Identifiable {
    public let id = UUID()
    public let executable: URL
    public let arguments: [String]
    public let startDate = Date()

    private let process = Process()
    private let outPipe = Pipe()
    private let errPipe = Pipe()
    private let out: LineCollector
    private let err: LineCollector
    private let exitSignal = ExitSignal()
    private let lock = NSLock()
    private var _status: Int32?

    /// - Parameter onOutput: called on a background thread for every line.
    public init(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        workingDirectory: URL? = nil,
        onOutput: (@Sendable (OutputStream, String) -> Void)? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        var outHandler: (@Sendable (String) -> Void)?
        var errHandler: (@Sendable (String) -> Void)?
        if let onOutput {
            outHandler = { line in onOutput(.stdout, line) }
            errHandler = { line in onOutput(.stderr, line) }
        }
        out = LineCollector(onLine: outHandler)
        err = LineCollector(onLine: errHandler)
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        if let workingDirectory { process.currentDirectoryURL = workingDirectory }
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
    }

    public var processIdentifier: Int32 { process.processIdentifier }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return _status == nil && process.isRunning
    }

    public var exitStatus: Int32? {
        lock.lock(); defer { lock.unlock() }
        return _status
    }

    public func start() throws {
        let out = self.out, err = self.err
        outPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { out.append(d) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { err.append(d) }
        }
        process.terminationHandler = { [weak self] p in
            guard let self else { return }
            // Give the readers a moment to pick up the last bytes, then stop reading.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) {
                self.outPipe.fileHandleForReading.readabilityHandler = nil
                self.errPipe.fileHandleForReading.readabilityHandler = nil
                self.out.flush()
                self.err.flush()
                self.lock.lock()
                self._status = p.terminationStatus
                self.lock.unlock()
                self.exitSignal.fire()
            }
        }
        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            throw ProcessError("Could not start \(executable.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Asks the process to stop (SIGTERM), then forces it (SIGKILL) if it is still there.
    public func terminate(grace: TimeInterval = 3) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [weak self] in
            if self?.process.isRunning == true { kill(pid, SIGKILL) }
        }
    }

    /// Blocks until the process exits or the timeout passes. Returns false on timeout.
    @discardableResult
    public func wait(timeout: TimeInterval? = nil) -> Bool {
        exitSignal.wait(timeout: timeout)
    }

    public func waitAsync() async -> Int32 {
        await exitSignal.waitAsync()
        return exitStatus ?? -1
    }

    public var stdoutText: String { out.text }
    public var stderrText: String { err.text }
}

public enum ProcessRunner {
    /// Runs a command to completion, with a timeout after which it is killed.
    public static func run(
        _ executable: URL,
        _ arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        workingDirectory: URL? = nil,
        timeout: TimeInterval = 120,
        onOutput: (@Sendable (OutputStream, String) -> Void)? = nil
    ) throws -> ProcessResult {
        let p = RunningProcess(
            executable: executable, arguments: arguments, environment: environment,
            workingDirectory: workingDirectory, onOutput: onOutput)
        try p.start()
        var timedOut = false
        if !p.wait(timeout: timeout) {
            timedOut = true
            p.terminate(grace: 2)
            _ = p.wait(timeout: 5)
        }
        return ProcessResult(
            status: p.exitStatus ?? -1, stdout: p.stdoutText, stderr: p.stderrText, timedOut: timedOut)
    }

    /// The same, off the calling thread.
    public static func runAsync(
        _ executable: URL,
        _ arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        workingDirectory: URL? = nil,
        timeout: TimeInterval = 120,
        onOutput: (@Sendable (OutputStream, String) -> Void)? = nil
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    c.resume(returning: try run(
                        executable, arguments, environment: environment,
                        workingDirectory: workingDirectory, timeout: timeout, onOutput: onOutput))
                } catch {
                    c.resume(throwing: error)
                }
            }
        }
    }
}
