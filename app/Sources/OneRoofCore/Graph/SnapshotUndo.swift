import Foundation

// LAB-2591 · V2 F0 · The snapshot undo service, for any document that is a value. `GraphEditor` already keeps the
// canvas (graph + layout) this way, with the Graph | YAML toggle on the same stack (F1). This is the same pattern made
// generic, so pages that edit something other than a graph (a scenario on the workbench, a cast, a "Bump all users"
// across recipes) undo the same way: each named edit registers the whole value before it on ONE UndoManager, undo and
// redo restore exact snapshots, an edit that changes nothing registers nothing, and the action names reach the Edit
// menu ("Undo Add probe writes").

public final class SnapshotUndo<Value: Equatable> {
    /// The document now.
    public private(set) var value: Value
    public let undoManager: UndoManager
    /// Steps that can be undone now (counted in `restore`, so an Edit-menu undo keeps it right too).
    public private(set) var depth = 0
    /// Bumped on every change (an edit, an undo, a redo).
    public private(set) var revision = 0
    /// Called after every change.
    public var onChange: ((Value) -> Void)?

    public init(_ value: Value, undoManager: UndoManager? = nil, levels: Int = 200) {
        self.value = value
        let u = undoManager ?? UndoManager()
        // Groups are opened and closed per edit, so the stack behaves the same in tests (no run loop) and in the app.
        u.groupsByEvent = false
        u.levelsOfUndo = levels
        self.undoManager = u
    }

    /// One named edit. A throw changes nothing and registers nothing; an edit that leaves the value equal registers
    /// nothing either. Returns the edit's own result.
    @discardableResult
    public func apply<T>(_ name: String, _ edit: (inout Value) throws -> T) rethrows -> T {
        var v = value
        let r = try edit(&v)
        if v != value { commit(v, name: name) }
        return r
    }

    /// Replace the whole value as one named step (a text edit applied, a file read back).
    public func set(_ name: String, to v: Value) { if v != value { commit(v, name: name) } }

    /// Start again from `v` with an empty stack (a file opened or saved somewhere else).
    public func reset(to v: Value) {
        undoManager.removeAllActions(withTarget: self)
        depth = 0
        value = v; revision += 1
        onChange?(v)
    }

    public var canUndo: Bool { undoManager.canUndo }
    public var canRedo: Bool { undoManager.canRedo }
    /// "Add probe writes", or nil with nothing to undo.
    public var undoName: String? { canUndo ? undoManager.undoActionName : nil }
    public var redoName: String? { canRedo ? undoManager.redoActionName : nil }

    public func undo() { if undoManager.canUndo { undoManager.undo() } }
    public func redo() { if undoManager.canRedo { undoManager.redo() } }

    private func commit(_ next: Value, name: String) {
        let before = value
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { $0.restore(before, name: name) }
        undoManager.setActionName(name)
        undoManager.endUndoGrouping()
        depth = min(depth + 1, undoManager.levelsOfUndo)
        assign(next)
    }

    /// Undo and redo both come through here, each registering the other.
    private func restore(_ v: Value, name: String) {
        if undoManager.isUndoing { depth = max(0, depth - 1) } else if undoManager.isRedoing { depth += 1 }
        let current = value
        undoManager.registerUndo(withTarget: self) { $0.restore(current, name: name) }
        undoManager.setActionName(name)
        assign(v)
    }

    private func assign(_ v: Value) {
        value = v; revision += 1
        onChange?(v)
    }
}
