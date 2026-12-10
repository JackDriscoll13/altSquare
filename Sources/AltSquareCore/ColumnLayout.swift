import CoreGraphics
import Foundation

/// The editable form of a layout: columns side by side, each either whole or split into a top and a
/// bottom zone. Whatever is done to it, its zones tile the screen with no gaps and no overlaps.
public struct ColumnLayout: Equatable, Sendable {
    public struct Column: Equatable, Sendable {
        /// Share of the screen's width, `0...1`. All columns' widths add up to 1.
        public var width: CGFloat
        /// Share of the screen's height taken by the top zone, or nil when the column is one zone.
        public var split: CGFloat?

        public init(width: CGFloat, split: CGFloat? = nil) {
            self.width = width
            self.split = split
        }
    }

    public private(set) var columns: [Column]

    /// Zones are chosen with the keys 1–9, so a layout never has more than nine.
    public static let maxZones = 9
    /// The narrowest a column, and the shortest a zone, can be made.
    public static let minimumFraction: CGFloat = 0.1

    private static let tolerance: CGFloat = 0.0001

    /// Reads a layout's zones as columns. Nil when the zones are not columns of one or two zones
    /// that fill the screen, which no layout made by altSquare is.
    public init?(zones: [LayoutZone]) {
        let ordered = zones.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        var columns: [Column] = []
        var nextX: CGFloat = 0
        var index = 0
        while index < ordered.count {
            let first = ordered[index]
            guard abs(first.x - nextX) < Self.tolerance, abs(first.y) < Self.tolerance, first.width > 0 else {
                return nil
            }
            if abs(first.height - 1) < Self.tolerance {
                columns.append(Column(width: first.width))
                index += 1
            } else {
                guard index + 1 < ordered.count else { return nil }
                let second = ordered[index + 1]
                guard abs(second.x - first.x) < Self.tolerance,
                      abs(second.width - first.width) < Self.tolerance,
                      abs(second.y - first.height) < Self.tolerance,
                      abs(second.y + second.height - 1) < Self.tolerance,
                      first.height > 0
                else { return nil }
                columns.append(Column(width: first.width, split: first.height))
                index += 2
            }
            nextX = first.x + first.width
        }
        guard !columns.isEmpty, abs(nextX - 1) < Self.tolerance else { return nil }
        self.columns = columns
    }

    public var zoneCount: Int {
        columns.reduce(0) { $0 + ($1.split == nil ? 1 : 2) }
    }

    /// The left edge of every column, then 1: `edges[i]...edges[i + 1]` is column `i`.
    public var edges: [CGFloat] {
        var result: [CGFloat] = [0]
        for column in columns.dropLast() {
            result.append(result[result.count - 1] + column.width)
        }
        result.append(1)
        return result
    }

    public func columnIndex(atX x: CGFloat) -> Int {
        let edges = self.edges
        for index in columns.indices where x < edges[index + 1] {
            return index
        }
        return columns.count - 1
    }

    public var widestColumnIndex: Int {
        var best = 0
        for index in columns.indices where columns[index].width > columns[best].width + Self.tolerance {
            best = index
        }
        return best
    }

    /// The zones in number order: reading order, so the top row left to right, then the bottom
    /// zones of split columns left to right (the same order as the built-in Quadrants).
    public var zones: [LayoutZone] {
        let edges = self.edges
        var tops: [(column: Int, rect: CGRect, part: String)] = []
        var bottoms: [(column: Int, rect: CGRect, part: String)] = []
        for (index, column) in columns.enumerated() {
            let x = edges[index]
            let width = edges[index + 1] - x
            if let split = column.split {
                tops.append((index, CGRect(x: x, y: 0, width: width, height: split), " Top"))
                bottoms.append((index, CGRect(x: x, y: split, width: width, height: 1 - split), " Bottom"))
            } else {
                tops.append((index, CGRect(x: x, y: 0, width: width, height: 1), ""))
            }
        }
        return (tops + bottoms).enumerated().map { index, item in
            LayoutZone(
                id: "zone\(index + 1)",
                index: index,
                displayName: columns.count == 1 && item.part.isEmpty
                    ? "Whole Screen"
                    : "Column \(item.column + 1)\(item.part)",
                symbolName: "rectangle",
                x: item.rect.minX,
                y: item.rect.minY,
                width: item.rect.width,
                height: item.rect.height
            )
        }
    }

    // MARK: - Editing

    /// Moves the line between column `index` and the one to its right to `x` (`0...1` across the
    /// screen), keeping both columns at least `minimumFraction` wide.
    public mutating func moveDivider(_ index: Int, to x: CGFloat) {
        guard index >= 0, index + 1 < columns.count else { return }
        let edges = self.edges
        let lower = edges[index] + Self.minimumFraction
        let upper = edges[index + 2] - Self.minimumFraction
        guard lower <= upper else { return }
        let position = min(max(Self.snapped(x), lower), upper)
        columns[index].width = position - edges[index]
        columns[index + 1].width = edges[index + 2] - position
    }

    /// Moves the line between a split column's top and bottom zones to `y` (`0...1` down the screen).
    public mutating func moveSplit(inColumn index: Int, to y: CGFloat) {
        guard columns.indices.contains(index), columns[index].split != nil else { return }
        columns[index].split = min(max(Self.snapped(y), Self.minimumFraction), 1 - Self.minimumFraction)
    }

    public func canDivideColumn(_ index: Int) -> Bool {
        columns.indices.contains(index)
            && zoneCount < Self.maxZones
            && columns[index].width >= Self.minimumFraction * 2 - Self.tolerance
    }

    /// Cuts a column into two columns of half its width. The new, right-hand one is a single zone.
    @discardableResult
    public mutating func divideColumn(_ index: Int) -> Bool {
        guard canDivideColumn(index) else { return false }
        let half = columns[index].width / 2
        columns[index].width = half
        columns.insert(Column(width: half), at: index + 1)
        return true
    }

    public func canRemoveColumn(_ index: Int) -> Bool {
        columns.indices.contains(index) && columns.count > 1
    }

    /// Removes a column; the column to its left (or to its right, for the first column) takes its width.
    @discardableResult
    public mutating func removeColumn(_ index: Int) -> Bool {
        guard canRemoveColumn(index) else { return false }
        let width = columns[index].width
        columns.remove(at: index)
        columns[max(0, index - 1)].width += width
        return true
    }

    public func canToggleSplit(inColumn index: Int) -> Bool {
        columns.indices.contains(index) && (columns[index].split != nil || zoneCount < Self.maxZones)
    }

    /// Splits a whole column into equal top and bottom zones, or joins a split column back into one.
    @discardableResult
    public mutating func toggleSplit(inColumn index: Int) -> Bool {
        guard canToggleSplit(inColumn: index) else { return false }
        columns[index].split = columns[index].split == nil ? 0.5 : nil
        return true
    }

    /// Lines land on whole percents, and exactly on a third when within a percent of one.
    static func snapped(_ value: CGFloat) -> CGFloat {
        for third in [CGFloat(1) / 3, CGFloat(2) / 3] where abs(value - third) < 0.01 {
            return third
        }
        return (value * 100).rounded() / 100
    }
}
