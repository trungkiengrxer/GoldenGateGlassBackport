// Native Focus expanded layout checks, rendered off-screen. No panel or screenshot capture.
import AppKit
import SwiftUI

@main enum FocusLayoutTests {
    static var failures = 0
    static func check(_ value: Bool, _ name: String) {
        print("\(value ? "OK" : "FAIL") focus-layout.\(name)")
        if !value { failures += 1 }
    }
    @MainActor static func main() {
        let m = FocusExpandedMetrics.self
        check(m.buttonSize == 32 && m.iconSize == 16 && m.spacing == 9 && m.maxTextWidth == 85, "nativeConstants")
        for obstruction: CGFloat in [0, 59, 160] {
            let size = m.size(leading: CGSize(width: 76, height: 32), trailing: CGSize(width: 24, height: 15),
                              obstruction: obstruction)
            check(size == CGSize(width: 152 + obstruction + 19, height: 50), "balancedWings.\(obstruction)")
            let tall = m.size(leading: CGSize(width: 80, height: 48), trailing: CGSize(width: 85, height: 17),
                              obstruction: obstruction)
            check(tall == CGSize(width: 170 + obstruction + 19, height: 66), "intrinsicHeightNotFixed50.\(obstruction)")
            let ltr = m.buttonFrame(in: size, isRTL: false), rtl = m.buttonFrame(in: size, isRTL: true)
            check(ltr == CGRect(x: 9.5, y: 9, width: 32, height: 32), "full32PointTarget.\(obstruction)")
            check(rtl.minX == size.width - ltr.maxX && rtl.size == ltr.size && rtl.minY == ltr.minY,
                  "semanticButtonMirror.\(obstruction)")
            check(ltr.contains(CGPoint(x: ltr.minX + 0.1, y: ltr.midY))
                  && !ltr.contains(CGPoint(x: ltr.minX - 0.1, y: ltr.midY)), "buttonNotWholeLeadingWing.\(obstruction)")
        }
        for (name, state, direction) in [
            ("Work", "On", LayoutDirection.leftToRight),
            ("A very long customized Focus activity name", "Ein", .leftToRight),
            ("التركيز للعمل والاجتماعات", "تشغيل", .rightToLeft),
            ("Tập trung làm việc và cuộc họp", "Bật", .leftToRight)
        ] {
            let activity = FocusActivity(identifier: "test.layout", name: name, symbol: "moon.fill", colorName: "systemIndigoColor")
            let view = FocusExpanded(activity: activity, isOn: true, obstruction: 59, stateText: state)
                .environment(\.layoutDirection, direction)
                .environment(\.colorScheme, .dark)
                .background(Color.black)
            let hostedView = NSHostingView(rootView: view)
            let fitting = hostedView.fittingSize
            check(hostedView.window == nil && fitting.width.isFinite && fitting.height.isFinite,
                  "hostFittingWithoutWindow.\(name)")
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            guard let image = renderer.cgImage else { check(false, "render.\(name)"); continue }
            let minimumWidth = 142, maximumWidth = 330 // obstruction59 + insets19 + two measured wings32...126.
            check(image.width > minimumWidth && image.width <= maximumWidth, "measuredBoundedWidth.\(name)")
            check(image.height >= 50 && image.height < 100, "boundedTwoLineHeight.\(name)")
            check(abs(fitting.width - CGFloat(image.width)) <= 1 && abs(fitting.height - CGFloat(image.height)) <= 1,
                  "hostFittingMatchesRenderedGeometry.\(name)")
            print("GEOMETRY name=\(name) rtl=\(direction == .rightToLeft) fitting=\(fitting) pixels=\(image.width)x\(image.height)")
            let size = CGSize(width: image.width, height: image.height)
            let button = m.buttonFrame(in: size, isRTL: direction == .rightToLeft)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let sampleY = Int(button.minY + 2)
            let buttonPixel = bitmap.colorAt(x: Int(button.midX), y: sampleY)?.usingColorSpace(.sRGB)
            let oppositePixel = bitmap.colorAt(x: Int(size.width - button.midX), y: sampleY)?.usingColorSpace(.sRGB)
            check(buttonPixel.map { min($0.redComponent, $0.greenComponent, $0.blueComponent) > 0.8 } == true,
                  "renderedButtonMatchesPhysicalHitFrame.\(name)")
            check(oppositePixel.map { max($0.redComponent, $0.greenComponent, $0.blueComponent) < 0.2 } == true,
                  "noDoubleRTLMirror.\(name)")
            if let directory = ProcessInfo.processInfo.environment["ISLAND_BUILD"],
               let png = bitmap.representation(using: .png, properties: [:]) {
                let tag = direction == .rightToLeft ? "rtl" : (name == "Work" ? "short" : "long")
                try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("focus-expanded-\(tag).png"))
            }
        }
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let activity = FocusActivity(identifier: "test.wide", name: "A very long customized Focus activity name",
                                         symbol: "moon.fill", colorName: "systemIndigoColor")
            let renderer = ImageRenderer(content: FocusExpanded(activity: activity, isOn: true, obstruction: 160, stateText: "On")
                .frame(width: 408).environment(\.layoutDirection, direction).background(Color.black))
            renderer.scale = 1
            guard let image = renderer.cgImage else { check(false, "clampedSurfaceRenders"); continue }
            let bitmap = NSBitmapImageRep(cgImage: image)
            var covered = 0
            for y in 9..<(image.height - 9) {
                for x in 124..<284 {
                    if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       max(c.redComponent, c.greenComponent, c.blueComponent) > 0.12 { covered += 1 }
                }
            }
            check(covered == 0, "maximumHostWidthKeepsObstructionClear.\(direction).pixels=\(covered)")
            let target = m.buttonFrame(in: CGSize(width: image.width, height: image.height), isRTL: direction == .rightToLeft)
            let pixel = bitmap.colorAt(x: Int(target.midX), y: Int(target.minY + 2))?.usingColorSpace(.sRGB)
            check(pixel.map { min($0.redComponent, $0.greenComponent, $0.blueComponent) > 0.8 } == true,
                  "maximumHostWidthButtonMatchesHitFrame.\(direction)")
        }
        var controller = IslandController()
        let work = FocusActivity(identifier: "test.work", name: "Work", symbol: "moon.fill", colorName: "systemIndigoColor")
        check(!controller.toggleFocusExpansion(now: 0), "noActivityCannotExpand")
        _ = controller.handle(.focus(work), now: 0)
        check(!controller.focusExpanded, "arrivalCompact")
        controller.setHovering(true, now: 1)
        check(!controller.focusExpanded, "hoverDoesNotExpand")
        check(controller.toggleFocusExpansion(now: 1) && controller.focusExpanded, "tapExpands")
        check(controller.presentation == .focus(work, isOn: true), "compactTapDoesNotToggleFocus")
        _ = controller.handle(.focus(nil), now: 2)
        check(controller.focusExpanded && controller.presentation == .focus(work, isOn: false), "offEchoKeepsExpandedIdentity")
        _ = controller.handle(.focus(work), now: 2.1)
        check(controller.focusExpanded, "onEchoKeepsExpandedIdentity")
        check(controller.toggleFocusExpansion(now: 3) && !controller.focusExpanded, "tapCollapses")
        _ = controller.toggleFocusExpansion(now: 3.1)
        let other = FocusActivity(identifier: "test.sleep", name: "Sleep", symbol: "bed.double.fill", colorName: "systemMintColor")
        _ = controller.handle(.focus(other), now: 3.2)
        check(!controller.focusExpanded, "replacementStartsCompact")
        _ = controller.toggleFocusExpansion(now: 3.3)
        controller.setHovering(false, now: 4)
        controller.tick(now: 4.51)
        check(controller.presentation == nil && !controller.focusExpanded, "expiryClearsExpansion")
        _ = controller.handle(.focus(work), now: 5)
        _ = controller.toggleFocusExpansion(now: 5.1)
        _ = controller.handle(.level(.volume, value: 0.5, fadeMs: 1000), now: 6)
        check(!controller.focusExpanded, "differentBannerClearsExpansion")
        var displays = MultiDisplayController()
        let primary = DisplayDescriptor(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            scale: 1, millimeters: CGSize(width: 527, height: 296), isMain: true, hasHardwareAperture: false)
        let secondary = DisplayDescriptor(displayID: 2, frame: CGRect(x: 1920, y: 0, width: 1728, height: 1117),
            scale: 2, millimeters: CGSize(width: 344, height: 222), isMain: false,
            hasHardwareAperture: true, hardwareEnabled: true, hardwareMaximumCornerRadius: 27)
        _ = displays.updateDisplays([primary, secondary])
        displays.updateController(for: 2) { _ = $0.handle(.focus(work), now: 10) }
        displays.updateController(for: 2) { _ = $0.toggleFocusExpansion(now: 11) }
        check(displays.controller(for: 2)?.focusExpanded == true && displays.controller(for: 1)?.presentation == nil,
              "secondaryExpansionIsPerDisplay")
        displays.updateController(for: 2) { $0.setHovering(true, now: 12) }
        check(displays.nearestDeadline == nil, "hoverHeldBannerDoesNotScheduleExpiredDeadlineLoop")
        displays.updateController(for: 2) { $0.setHovering(false, now: 13) }
        check(displays.nearestDeadline == 13.5, "hoverLeaveSchedulesSingleIdleDeadline")
        let removed = displays.updateDisplays([primary])
        check(removed.removed == [2] && displays.controller(for: 2) == nil, "displayRemovalDropsExpandedController")
        _ = displays.updateDisplays([primary, secondary])
        check(displays.controller(for: 2)?.focusExpanded == false && displays.controller(for: 2)?.presentation == nil,
              "reconnectedDisplayCannotReuseOldExpandedState")
        print("RESULT failures=\(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
