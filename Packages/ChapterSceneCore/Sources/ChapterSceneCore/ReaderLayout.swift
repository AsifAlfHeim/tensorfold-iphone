import Foundation

public struct SceneRect: Equatable, Sendable {
    public var x, y, width, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
}

public enum SceneReaderArrangement: String, Sendable {
    /// Picture above the words.
    case stacked
    /// Picture left, words right.
    case sideBySide = "side-by-side"
    /// Half open like a book: one column on each side of the upright fold.
    case book
    /// Half open standing on a table: picture on the upright half, words and controls on the flat half.
    case tabletop
}

/// Where the picture and the words go, from the live window alone. Rects are in window coordinates.
public struct SceneReaderLayout: Equatable, Sendable {
    public var arrangement: SceneReaderArrangement
    public var scene: SceneRect
    public var text: SceneRect

    public static func resolve(width: Double, height: Double, top: Double = 0, leading: Double = 0,
                               bottom: Double = 0, trailing: Double = 0, isHalfOpen: Bool) -> SceneReaderLayout {
        let safe = SceneRect(x: leading, y: top, width: width - leading - trailing, height: height - top - bottom)
        let wide = width > height
        func columns(at split: Double, _ arrangement: SceneReaderArrangement) -> SceneReaderLayout {
            SceneReaderLayout(
                arrangement: arrangement,
                scene: SceneRect(x: safe.x, y: safe.y, width: split - safe.x, height: safe.height),
                text: SceneRect(x: split, y: safe.y, width: safe.maxX - split, height: safe.height))
        }
        func rows(at split: Double, _ arrangement: SceneReaderArrangement) -> SceneReaderLayout {
            SceneReaderLayout(
                arrangement: arrangement,
                scene: SceneRect(x: safe.x, y: safe.y, width: safe.width, height: split - safe.y),
                text: SceneRect(x: safe.x, y: split, width: safe.width, height: safe.maxY - split))
        }
        // The fold is at the middle of the window, not of the safe area.
        if isHalfOpen { return wide ? columns(at: width / 2, .book) : rows(at: height / 2, .tabletop) }
        if wide { return columns(at: safe.x + min(safe.height, safe.width * 0.55).rounded(), .sideBySide) }
        return rows(at: safe.y + min(safe.width, safe.height * 0.5).rounded(), .stacked)
    }
}
