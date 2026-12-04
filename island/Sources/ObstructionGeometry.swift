import CoreGraphics
import Foundation

/// Shared with the lightweight WindowManager adapter; no AppKit or Island window hosting is loaded there.
@_cdecl("gg_centerhud_legacy_obstruction")
func ggCenterHUDLegacyObstruction(_ displayID: UInt32, _ width: Double, _ height: Double,
                                  _ isMain: Bool, _ output: UnsafeMutablePointer<CGRect>) -> Bool {
    guard displayID != 0, width.isFinite, height.isFinite, width > 0, height > 0 else { return false }
    let descriptor = DisplayDescriptor(displayID: displayID, frame: CGRect(x: 0, y: 0, width: width, height: height),
                                       scale: 1, isMain: isMain)
    guard let metrics = DisplayComponent.displayMetrics(emulate: true, descriptor: descriptor),
          let rect = metrics.legacyObstructionRect else { return false }
    output.pointee = rect
    return true
}

