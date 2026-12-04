// Shared compact semantics: Focus and every existing compact caller use the same root geometry.
import AppKit

@main enum FocusRTLTests {
    static var failures = 0
    static func check(_ value: Bool, _ name: String) {
        print("\(value ? "OK" : "FAIL") compact-rtl.\(name)")
        if !value { failures += 1 }
    }
    static func main() {
        for scale: CGFloat in [1, 2] {
            for widths: (CGFloat, CGFloat?) in [(26, 60), (26, nil), (22, 29), (48, 26)] {
                var geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: scale)
                let ltr = geometry.compact(leading: widths.0, trailing: widths.1)
                let rtl = geometry.compact(leading: widths.0, trailing: widths.1, isRTL: true)
                check(ltr.shape.frame.width == rtl.shape.frame.width, "mirrorPreservesWidth.\(scale).\(widths)")
                check(abs(rtl.leadingX - (2 * geometry.sensor.midX - ltr.leadingX - widths.0)) < 0.001,
                      "leadingActuallyMovesRight.\(scale).\(widths)")
                if let width = widths.1, let left = ltr.trailingX, let right = rtl.trailingX {
                    check(abs(right - (2 * geometry.sensor.midX - left - width)) < 0.001,
                          "trailingActuallyMovesLeft.\(scale).\(widths)")
                } else { check(rtl.trailingX == nil, "noTrailingRemainsAbsent.\(scale)") }
                geometry.privacyIndicatorDiameter = 6
                let withDot = geometry.compact(leading: widths.0, trailing: widths.1, isRTL: true)
                let dot = geometry.privacyIndicatorCenter!
                check(withDot.leadingX >= dot.x + 3 + PrivacyIndicatorMetrics.padding,
                      "physicalRightPrivacyCleared.\(scale).\(widths)")
                check(withDot.leadingX + widths.0 <= withDot.shape.frame.maxX,
                      "rightContentContained.\(scale).\(widths)")
                check(geometry.privacyIndicatorCenter == dot, "RTLDoesNotMoveSystemDot.\(scale).\(widths)")
            }
        }
        print("RESULT failures=\(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
