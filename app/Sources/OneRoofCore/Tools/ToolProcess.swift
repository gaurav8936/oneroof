import Foundation
import CryptoKit

// 2.2.0 · Tools: one small process runner with stdin, a time limit and a PATH a GUI app also has (the app starts with
// launchd's short PATH, so python3, gh and sqlite3 from Homebrew would not be found otherwise).

public enum ToolProcess {
    public struct Output: Sendable, Equatable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
        public var timedOut: Bool
        public var ms: Double
    }

    public static let searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// The full path of an executable on `searchPath` (nil when none).
    public static func which(_ name: String) -> String? {
        if name.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: name) ? name : nil }
        for d in searchPath.split(separator: ":") {
            let p = "\(d)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    /// Run `argv` (argv[0] a path or a name on `searchPath`) with `stdin`, in `cwd`, for at most `timeout` seconds.
    public static func run(_ argv: [String], stdin: String? = nil, cwd: String? = nil, timeout: TimeInterval = 20,
                           environment: [String: String] = [:]) -> Output {
        let t0 = Date()
        guard let first = argv.first else { return Output(status: 127, stdout: "", stderr: "no command", timedOut: false, ms: 0) }
        // A script without its executable bit still runs through its interpreter (python3 for .py).
        let exe = which(first) ?? first
        if !FileManager.default.isExecutableFile(atPath: exe), first.hasSuffix(".py"), let py = which("python3") {
            return runResolved(py, argv, stdin: stdin, cwd: cwd, timeout: timeout, environment: environment, t0: t0)
        }
        return runResolved(exe, Array(argv.dropFirst()), stdin: stdin, cwd: cwd, timeout: timeout, environment: environment, t0: t0)
    }

    static func runResolved(_ exe: String, _ args: [String], stdin: String?, cwd: String?, timeout: TimeInterval,
                            environment: [String: String], t0: Date) -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath + ":" + (env["PATH"] ?? "")
        for (k, v) in environment { env[k] = v }
        p.environment = env
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = inp
        let outBuf = Buffer(), errBuf = Buffer()
        out.fileHandleForReading.readabilityHandler = { h in outBuf.append(h.availableData) }
        err.fileHandleForReading.readabilityHandler = { h in errBuf.append(h.availableData) }
        do { try p.run() } catch {
            return Output(status: 127, stdout: "", stderr: "could not start \(exe): \(error.localizedDescription)", timedOut: false, ms: Date().timeIntervalSince(t0) * 1000)
        }
        if let stdin { inp.fileHandleForWriting.write(Data(stdin.utf8)) }
        try? inp.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(timeout)
        var timedOut = false
        while p.isRunning {
            if Date() > deadline { timedOut = true; p.terminate(); break }
            usleep(5_000)
        }
        p.waitUntilExit()
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        outBuf.append(out.fileHandleForReading.readDataToEndOfFile())
        errBuf.append(err.fileHandleForReading.readDataToEndOfFile())
        return Output(status: p.terminationStatus, stdout: outBuf.string, stderr: errBuf.string, timedOut: timedOut,
                      ms: Date().timeIntervalSince(t0) * 1000)
    }

    final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
        var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
    }

    /// The last line of `text` that parses as a JSON object (tools may log before their answer).
    public static func lastJSONObject(_ text: String) -> JSONValue? {
        if let whole = try? JSONValue(data: Data(text.utf8)), case .object = whole { return whole }
        for line in text.split(separator: "\n").reversed() {
            if let v = try? JSONValue(data: Data(line.utf8)), case .object = v { return v }
        }
        return nil
    }

    public static func sha256(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
}
