import Foundation
import CoreServices

// LAB-2768 · The badge's idle cost. A project folder watched with FSEvents (file-level events), so a reader that polls
// every 2 s can tell "nothing changed" without walking or `lstat`-ing every file: an idle read is then two `stat`s (the
// run folder's date and nothing else). Any event under the root (a file written in place, saved atomically, added,
// removed or renamed, or FSEvents saying it dropped events and the tree must be rescanned) marks the watch dirty; the
// next read takes the mark (resetting it before it scans, so an event during the scan dirties it again) and does the
// full work once. Events inside skipped folders (`.git`, `.build`, `.worktrees`, …) are ignored.
//
// FSEvents delivers after a short latency (50 ms here), so a watched reader sees an edit up to that much later than
// an unwatched one; at a 2 s poll that is invisible. Tests that write and read in the same breath use the unwatched
// reader (the default), which never trusts anything but the files.

public final class FolderWatch: @unchecked Sendable {
    public let root: String
    let skipped: Set<String>
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "oneroof.folderwatch", qos: .utility)
    private let lock = NSLock()
    private var dirty = true
    /// Events seen since the watch started (tests read it).
    public private(set) var events = 0

    /// Starts watching `root`; nil when FSEvents cannot watch it (then callers fall back to scanning every time).
    public init?(root: String, skipped: Set<String>, latency: Double = 0.05) {
        self.root = (root as NSString).resolvingSymlinksInPath
        self.skipped = skipped
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        let cb: FSEventStreamCallback = { _, info, n, paths, eventFlags, _ in
            guard let info else { return }
            let me = Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue()
            let list = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            var relevant = false
            for i in 0..<n {
                let f = eventFlags[i]
                if f & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0 {
                    relevant = true; break
                }
                if !me.ignored(String(cString: list[i])) { relevant = true; break }
            }
            if relevant { me.mark(n) }
        }
        guard let s = FSEventStreamCreate(nil, cb, &ctx, [self.root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return nil }
        FSEventStreamSetDispatchQueue(s, queue)
        guard FSEventStreamStart(s) else { FSEventStreamInvalidate(s); FSEventStreamRelease(s); return nil }
        stream = s
    }

    deinit {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
    }

    /// True for a path inside a skipped folder (or the `.DS_Store` Finder writes).
    func ignored(_ path: String) -> Bool {
        let rel = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
        return rel.split(separator: "/").contains { skipped.contains(String($0)) }
    }

    func mark(_ n: Int) { lock.lock(); dirty = true; events += n; lock.unlock() }

    /// Whether anything changed since the last call, and resets the mark (call it before scanning).
    public func take() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let d = dirty
        dirty = false
        return d
    }

    /// Marks the watch dirty by hand (the reader's periodic safety rescan).
    public func invalidate() { mark(0) }
}
