import Foundation

/// LAB-3103 · labels on a scatter chart that do not sit on each other. Each label wants to sit just above its point;
/// when it would cross a label already placed, it moves up a line, then down below its point, a line at a time, until it
/// is clear (or after a few tries, where it is least crowded). Pure, so it is unit-tested.
public enum ChartLabels {
    public struct Box: Equatable, Sendable {
        public var x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
        func crosses(_ o: Box) -> Bool { x < o.x + o.width && o.x < x + width && y < o.y + o.height && o.y < y + height }
    }

    /// `points`: each label's anchor (its point, x and y) and its size. Returns each label's top-left, in order.
    /// Labels are placed left to right (then top to bottom), so the result does not depend on the input order.
    public static func place(_ points: [(x: Double, y: Double, width: Double, height: Double)], gap: Double = 3,
                             maxX: Double = .infinity) -> [(x: Double, y: Double)] {
        var out = [(x: Double, y: Double)](repeating: (0, 0), count: points.count)
        var placed: [Box] = []
        let order = points.indices.sorted { (points[$0].x, points[$0].y) < (points[$1].x, points[$1].y) }
        for i in order {
            let p = points[i]
            let x = min(p.x + 6, maxX - p.width)
            let above = p.y - p.height - gap
            // Candidate rows: above the point, one line higher, below the point, one line lower, two lines higher…
            let rows = [above, above - p.height, p.y + gap + 4, p.y + gap + 4 + p.height, above - 2 * p.height, p.y + gap + 4 + 2 * p.height]
            let pick = rows.first { y in !placed.contains { $0.crosses(Box(x: x, y: y, width: p.width, height: p.height)) } }
                ?? rows.min { a, b in
                    placed.filter { $0.crosses(Box(x: x, y: a, width: p.width, height: p.height)) }.count
                        < placed.filter { $0.crosses(Box(x: x, y: b, width: p.width, height: p.height)) }.count
                } ?? above
            placed.append(Box(x: x, y: pick, width: p.width, height: p.height))
            out[i] = (x, pick)
        }
        return out
    }
}
