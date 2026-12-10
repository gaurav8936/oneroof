import Darwin
import Foundation
import OneRoofCore

/// LAB-2923 · what happens in sessions, as a stream (after Rex's `rex events`): one JSON line per event in
/// `<roofd>/events.jsonl`, appended by the holders (started, status, program, exited) and the daemon (ports). `roof
/// events` follows it; scripts react instead of polling.
///
/// Loops get the ones worth starting a run for (`session.exited`, `session.blocked`, `session.done`, `session.port`)
/// as ordinary loop events (`<loops>/.events/…json`, `LoopTrigger.onEvent`), only while Settings › Allow scheduled
/// runs is on (roofd's scheduler config), so a test daemon never writes into the owner's loops folder.
enum Events {
    static var path: String { Paths.dir + "/events.jsonl" }
    /// Touched by `roof events` while it follows the stream: the daemon scans ports only while someone listens
    /// (or loops may want them).
    static var watchPath: String { Paths.dir + "/events.watch" }
    static let maxBytes = 4 << 20, keepBytes = 1 << 20
    /// Loop events, named as loops know them (`Loops.knownEvents`).
    static let loopKinds: Set<String> = ["session.exited", "session.blocked", "session.done", "session.port"]

    static func emit(_ kind: String, session: String, _ fields: [String: Any] = [:], at: Date = Date()) {
        var o = fields
        o["kind"] = kind
        o["session"] = session
        o["at"] = (at.timeIntervalSince1970 * 1000).rounded() / 1000
        guard var line = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        line.append(0x0A)
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }   // one write: lines never interleave
        close(fd)
        if loopKinds.contains(kind) { fireLoop(kind, session: session, fields) }
    }

    /// The loops folder when scheduled runs are allowed; nil otherwise (or in tests: ROOFD_LOOP_EVENTS=0).
    static func loopsRoot() -> String? {
        guard ProcessInfo.processInfo.environment["ROOFD_LOOP_EVENTS"] != "0",
              let c = Scheduler.config(), c.enabled else { return nil }
        if let p = c.projects { Workspace.configure(root: p, shared: c.shared) }
        return LoopStore.defaultRoot   // the path only: never load (or run) loops from here
    }

    private static func fireLoop(_ kind: String, session: String, _ fields: [String: Any]) {
        guard let root = loopsRoot() else { return }
        var detail = ["session": session] as [String: Any]
        detail.merge(fields) { a, _ in a }
        let text = (try? JSONSerialization.data(withJSONObject: detail, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
        _ = try? LoopEvents.fire(kind, root: root, detail: text)
    }

    /// Keep the file small: past 4 MB, keep its last 1 MB (whole lines). Run by the daemon.
    static func trim() {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), let size = a[.size] as? Int, size > maxBytes,
              let h = FileHandle(forReadingAtPath: path) else { return }
        h.seek(toFileOffset: UInt64(size - keepBytes))
        var tail = h.readDataToEndOfFile()
        try? h.close()
        if let nl = tail.firstIndex(of: 0x0A) { tail = tail.subdata(in: tail.index(after: nl)..<tail.endIndex) }
        let tmp = path + ".tmp"
        if FileManager.default.createFile(atPath: tmp, contents: tail, attributes: [.posixPermissions: 0o600]) {
            rename(tmp, path)
        }
    }

    /// Someone follows the stream right now (touched within 30 s), or loops may want port events.
    static func wanted() -> Bool {
        if let a = try? FileManager.default.attributesOfItem(atPath: watchPath), let m = a[.modificationDate] as? Date,
           Date().timeIntervalSince(m) < 30 { return true }
        return loopsRoot() != nil
    }

    // MARK: Ports (daemon, every 3 s while wanted)

    /// Last seen listening ports per session.
    static var ports: [String: Set<Int>] = [:]

    /// One `ps` and one `lsof` for every session: a port that starts listening is `session.port`, one that stops
    /// `session.port.closed`.
    static func scanPorts(sessions: [(id: String, pid: Int32)]) {
        guard !sessions.isEmpty else { ports = [:]; return }
        let tree = processTree()
        let listening = listeningByPid()
        var now: [String: Set<Int>] = [:]
        for s in sessions where s.pid > 0 {
            var pids: Set<Int32> = [s.pid], queue = [s.pid]
            while let p = queue.popLast() { for c in tree[p] ?? [] where !pids.contains(c) { pids.insert(c); queue.append(c) } }
            now[s.id] = pids.reduce(into: Set<Int>()) { $0.formUnion(listening[$1] ?? []) }
        }
        for (id, set) in now {
            let before = ports[id] ?? []
            for p in set.subtracting(before).sorted() { emit("session.port", session: id, ["port": p, "url": "http://localhost:\(p)"]) }
            for p in before.subtracting(set).sorted() { emit("session.port.closed", session: id, ["port": p]) }
        }
        ports = now
    }

    static func processTree() -> [Int32: [Int32]] {
        var children: [Int32: [Int32]] = [:]
        for line in (SessionCtl.shell("/bin/ps", ["-axo", "pid=,ppid="]) ?? "").split(separator: "\n") {
            let f = line.split(separator: " ").compactMap { Int32($0) }
            if f.count == 2 { children[f[1], default: []].append(f[0]) }
        }
        return children
    }

    /// pid → TCP ports it listens on (`lsof -F pn`: a `p<pid>` line, then `n<addr>:<port>` lines).
    static func listeningByPid() -> [Int32: Set<Int>] {
        var out: [Int32: Set<Int>] = [:]
        var pid: Int32 = 0
        for line in (SessionCtl.shell("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pn"]) ?? "").split(separator: "\n") {
            if line.hasPrefix("p") { pid = Int32(line.dropFirst()) ?? 0 }
            else if line.hasPrefix("n"), let colon = line.lastIndex(of: ":"), let port = Int(line[line.index(after: colon)...]) {
                out[pid, default: []].insert(port)
            }
        }
        return out
    }
}
