import Foundation

/// Zoom levels shared by the paged and continuous readers.
public enum ReaderZoomSteps {
    public static let minimum = 1.0
    public static let doubleTap = 2.5
    public static let levels: [Double] = [1, 1.5, 2, 2.5, 3, 4, 5]

    public static func clamped(_ scale: Double, maximum: Double) -> Double {
        guard scale.isFinite else { return minimum }
        return min(max(scale, minimum), max(minimum, maximum))
    }

    /// The next level above the current one, so repeated presses never stall
    /// between two levels after a free pinch.
    public static func zoomIn(from scale: Double, maximum: Double) -> Double {
        clamped(levels.first { $0 > scale + 0.05 } ?? maximum, maximum: maximum)
    }

    public static func zoomOut(from scale: Double, maximum: Double) -> Double {
        clamped(levels.last { $0 < scale - 0.05 } ?? minimum, maximum: maximum)
    }

    /// A mouse wheel or trackpad scroll with a modifier zooms smoothly:
    /// scrolling up enlarges, scrolling down reduces.
    public static func scrolled(_ scale: Double, by delta: Double, maximum: Double) -> Double {
        clamped(scale * exp(delta * 0.01), maximum: maximum)
    }

    public static func isZoomed(_ scale: Double) -> Bool { scale > 1.02 }

    /// Double tap toggles between the fitted page and a readable close-up.
    public static func doubleTapTarget(from scale: Double, maximum: Double) -> Double {
        isZoomed(scale) ? minimum : clamped(doubleTap, maximum: maximum)
    }

    public static func percentage(_ scale: Double) -> Int { Int((scale * 100).rounded()) }
}
