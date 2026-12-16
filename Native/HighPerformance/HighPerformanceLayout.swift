#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT
import Foundation

/// The viewer and transport resolve the same video target from the frozen
/// viewport. The receiver still checks the exact negotiated dimensions.
struct HighPerformanceLayout: Equatable {
    let id: UUID
    let width, height, scale: Int
    let landscape: Bool
    let mirror: Bool

    init(id: UUID, width: Int, height: Int, scale: Int, landscape: Bool, mirror: Bool = false) {
        self.id = id
        self.width = width
        self.height = height
        self.scale = scale
        self.landscape = landscape
        self.mirror = mirror
    }

    // Only authenticated physical metadata can supply the native size.
    static func pendingMirror() -> Self {
        Self(id: UUID(), width: 0, height: 0, scale: 0, landscape: false, mirror: true)
    }

    var isPendingMirror: Bool { mirror && width == 0 && height == 0 && scale == 0 && !landscape }
    var fitsMirror: Bool {
        mirror && (1...2).contains(scale) && landscape == (width >= height) &&
            (2...5120).contains(width) && (2...5120).contains(height) &&
            width.isMultiple(of: 2) && height.isMultiple(of: 2) && width * height <= DesktopVideoUpdates.nativeMirrorPixels
    }

    /// Compare a pending request to a new capture. Presentation and input
    /// continue to require exact generation identity via Equatable.
    func matchesTarget(_ other: Self) -> Bool {
        mirror == other.mirror && width == other.width && height == other.height &&
            scale == other.scale && landscape == other.landscape
    }

    static func resolve(preset: Int, viewportPixels: CGSize) -> Self? {
        var points = CompanionVNCDesktopSize()
        guard let code = Int32(exactly: preset),
              CompanionVNCDesktopSizeForVideoViewport(code, viewportPixels.width, viewportPixels.height, &points)
        else { return nil }
        return Self(id: UUID(), width: Int(points.width) * 2, height: Int(points.height) * 2, scale: 2,
                    landscape: preset != Int(CompanionVNCDesktopPortrait))
    }

    /// Mirrors RemoteDisplaySize.fixed at the pinned engine revision. Check
    /// the stage again here because a recovered layout may predate this launch.
    var fitsFixedProfile: Bool {
        guard !mirror, scale == 2, landscape ? width >= height : width <= height,
              (1280...5120).contains(width), (960...5120).contains(height),
              width.isMultiple(of: 16), height.isMultiple(of: 8), width * height <= 3840 * 2160 else { return false }
        let points = CompanionVNCDesktopSize(width: UInt16(width / 2), height: UInt16(height / 2))
        return CompanionVNCDesktopSizeValid(points)
    }
}
#endif
