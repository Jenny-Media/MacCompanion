import Foundation

/// Compile against the pinned engine's own fixed-size function and the
/// viewer's size header. No copy of the engine implementation is needed.
@main enum FixedSizeParity {
    static func main() {
        let minAxis = Int(CompanionVNCDesktopMinAxis)
        let maxAxis = Int(CompanionVNCDesktopMaxAxis)
        var accepted = 0, declined = 0
        let id = UUID()
        for w in minAxis...maxAxis {
            for h in minAxis...maxAxis {
                let points = CompanionVNCDesktopSize(width: UInt16(w), height: UInt16(h))
                guard CompanionVNCDesktopSizeValid(points) else { continue }
                let request = HighPerformanceLayout(id: id, width: 2 * w, height: 2 * h,
                                                    scale: 2, landscape: w >= h)
                let fixed = RemoteDisplaySize.fixed(pointSize: CGSize(width: w, height: h))
                let exact = fixed.map {
                    $0.pointWidth == points.width && $0.pointHeight == points.height &&
                        Int($0.pixelWidth) == request.width && Int($0.pixelHeight) == request.height
                } ?? false
                precondition(request.fitsFixedProfile == exact, "Size mismatch at \(w) × \(h) points")
                let preset = w >= h ? Int(CompanionVNCDesktopMatchDevice) : Int(CompanionVNCDesktopPortrait)
                let raw = CGSize(width: w * 2, height: h * 2)
                guard let result = HighPerformanceLayout.resolve(preset: preset, viewportPixels: raw),
                      result.fitsFixedProfile, result.landscape == request.landscape,
                      let coded = RemoteDisplaySize.fixed(pointSize: CGSize(width: result.width / 2, height: result.height / 2)),
                      Int(coded.pixelWidth) == result.width, Int(coded.pixelHeight) == result.height,
                      let again = HighPerformanceLayout.resolve(preset: preset,
                          viewportPixels: CGSize(width: result.width, height: result.height)),
                      again.width == result.width, again.height == result.height else {
                    fatalError("Unrepresentable or unstable layout at \(w) × \(h) points")
                }
                if exact {
                    precondition(result.width == request.width && result.height == request.height)
                } else if w < 640 {
                    precondition(result.width == 1280)
                    let proportional = min(3328.0, 1280.0 * Double(h) / Double(w))
                    precondition(abs(Double(result.height) - proportional) <= 4)
                } else {
                    precondition(abs(result.width - request.width) == 8 && result.height == request.height)
                }
                if exact { accepted += 1 } else { declined += 1 }
            }
        }
        precondition(accepted > 0 && declined > 0)
        print("Fixed-size comparison passed for \(accepted + declined) sizes. \(accepted) unchanged, \(declined) adapted.")
    }
}
