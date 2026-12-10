import Foundation

/// LAB-2927 · Back / Forward through the sessions you looked at (⌥⌘[ / ⌥⌘], after Rex's Navigate Back/Forward): one
/// history per window, like a browser's. Selecting a session pushes it (dropping anything ahead); Back and Forward move
/// through it without pushing. Kept to 50.
public struct SelectionHistory: Equatable, Sendable {
    public static let limit = 50
    public private(set) var items: [String] = []
    public private(set) var index = -1

    public init() {}

    public mutating func push(_ id: String) {
        if index >= 0, items[index] == id { return }
        if index < items.count - 1 { items.removeSubrange((index + 1)...) }
        items.append(id)
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
        index = items.count - 1
    }

    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index < items.count - 1 }

    /// The session before the current one that still exists (`exists`), or nil.
    public mutating func back(exists: (String) -> Bool = { _ in true }) -> String? {
        var i = index - 1
        while i >= 0, !exists(items[i]) { i -= 1 }
        guard i >= 0 else { return nil }
        index = i
        return items[i]
    }

    public mutating func forward(exists: (String) -> Bool = { _ in true }) -> String? {
        var i = index + 1
        while i < items.count, !exists(items[i]) { i += 1 }
        guard i < items.count else { return nil }
        index = i
        return items[i]
    }
}
