// Maintained window-free regression for Alarm controls versus the host sensor/privacy obstruction.
import AppKit
import SwiftUI

private var failures = 0
private func check(_ condition: Bool, _ name: String) {
    print("\(condition ? "OK  " : "FAIL") alarmObstruction.\(name)")
    if !condition { failures += 1 }
}

@main enum AlarmObstructionTests {
    @MainActor static func main() {
        for phase in [AlarmPhase.firing, .snoozed] {
            for rtl in [false, true] { for privacy in [false, true] { for adjunct in [false, true] {
                render(phase: phase, rtl: rtl, privacy: privacy, adjunct: adjunct)
            } } }
        }
        registryGeometryChanges()
        print("alarmObstruction: \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor static func registryGeometryChanges() {
        let registry = ActivityRegistry { HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45,
            minimalHeight: 34, expandedMaxWidth: 408, sensorWidth: 59) }
        let client = AlarmActivityClient(registry: registry, sensorHeight: 34, connectBridge: false)
        client.isLocked = { false }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = AlarmSnapshot(id: "fixture", hour: 22, minute: 28, title: "Alarm", phase: .firing,
            allowsSnooze: true, firedDate: date, snoozeDate: nil)
        var geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 520, height: 160), scale: 2)
        client.updateExpandedGeometry(geometry)
        client.apply(snapshot)
        let originalSize = client.view(for: .expanded)!.frame.size
        check(originalSize == AlarmMetrics.expandedSize, "noIndicatorKeepsOriginalSurface")
        let oldSnooze = AlarmMetrics.snoozeFrame(in: originalSize)
        check(client.handlePointer(at: CGPoint(x: oldSnooze.midX, y: oldSnooze.midY), phase: .began), "pressBeforeObstructionChange")
        geometry.privacyIndicatorDiameter = 7
        let center = geometry.privacyIndicatorCenter!
        client.updateExpandedGeometry(geometry)
        let size = client.view(for: .expanded)!.frame.size
        check(size.width == 276 && size.height == originalSize.height, "privacyExtendsSurfaceNotControls")
        check(registry.activities.first?.surfaces[.expanded]?.width == size.width, "registryPublishesResizedSurface")
        check(!client.handlePointer(at: CGPoint(x: oldSnooze.midX, y: oldSnooze.midY), phase: .ended), "geometryChangeCancelsOldPress")
        let snooze = AlarmMetrics.snoozeFrame(in: size)
        check(snooze.size == CGSize(width: 38, height: 38), "nativeControlSizePreserved")
        let point = CGPoint(x: snooze.midX, y: snooze.midY)
        check(registry.activities.first?.interactiveRects[.expanded]?.contains(where: { $0.contains(point) }) == true,
              "resizedHitRegionMatchesControl")
        check(AlarmMetrics.action(at: point, snapshot: snapshot, in: size) == .snooze, "resizedActionUsesActualSurface")
        check(geometry.privacyIndicatorCenter == center, "resizeNeverMovesPrivacyIndicator")
        geometry.privacyIndicatorDiameter = 0
        client.updateExpandedGeometry(geometry)
        check(client.view(for: .expanded)?.frame.size == originalSize && registry.activities.count == 1,
              "indicatorRemovalRestoresSurfaceWithoutNewActivity")
        client.apply(nil)
    }

    @MainActor static func render(phase: AlarmPhase, rtl: Bool, privacy: Bool, adjunct: Bool) {
        let key = "\(phase)-rtl\(rtl)-privacy\(privacy)-adjunct\(adjunct)"
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = AlarmSnapshot(id: "fixture", hour: 22, minute: 28, title: "Alarm", phase: phase,
            allowsSnooze: true, firedDate: date, snoozeDate: date.addingTimeInterval(90))
        let model = AlarmViewModel(snapshot)
        model.now = date
        var geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 520, height: 160), scale: 2)
        geometry.privacyIndicatorDiameter = privacy ? 7 : 0
        model.obstruction = geometry.clientObstruction
        let size = AlarmMetrics.expandedSize(for: snapshot, obstruction: model.obstruction, isRTL: rtl)
        let shape = geometry.expanded(content: size, type: nil, preference: .liveActivity).shape
        let dot = geometry.privacyIndicatorCenter.map {
            CGPoint(x: $0.x - shape.frame.minX, y: shape.frame.maxY - $0.y)
        }
        let content = AlarmExpanded(model: model).environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        let renderer = ImageRenderer(content: content.background(Color.black))
        renderer.scale = 2
        guard let image = renderer.cgImage else { check(false, "renders.\(key)"); return }
        let bitmap = NSBitmapImageRep(cgImage: image)
        check(image.width == Int(size.width * 2) && image.height == Int(size.height * 2), "surfaceSize.\(key)")
        if let dot {
            var coloredUnderDot = 0
            let radius = geometry.privacyIndicatorDiameter / 2
            for y in Int((dot.y - radius) * 2)...Int((dot.y + radius) * 2) {
                for x in Int((dot.x - radius) * 2)...Int((dot.x + radius) * 2) {
                    let point = CGPoint(x: (Double(x) + 0.5) / 2, y: (Double(y) + 0.5) / 2)
                    guard hypot(point.x - dot.x, point.y - dot.y) < radius,
                          let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    // Neither orange content nor the gray dismiss circle may sit under the privacy disk.
                    if max(c.redComponent, c.greenComponent, c.blueComponent) > 0.12 { coloredUnderDot += 1 }
                }
            }
            check(coloredUnderDot == 0, "privacyDiskClear.\(key).coveredPixels=\(coloredUnderDot)")
        }
        let camera = geometry.adjunct(after: shape, content: CGSize(width: 22, height: 22))
        check(!adjunct || camera.frame.minX >= shape.frame.maxX + 8, "adjunctGap.\(key)")
        let scene = ZStack(alignment: .topLeading) {
            Color.black
            Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1)
                .frame(width: size.width, height: size.height)
                .position(x: shape.frame.midX, y: geometry.screen.maxY - shape.frame.midY)
            content.position(x: shape.frame.midX, y: geometry.screen.maxY - shape.frame.midY)
            if adjunct {
                AVModuleMinimal(current: .camera)
                    .frame(width: camera.frame.width, height: camera.frame.height)
                    .position(x: camera.frame.midX, y: geometry.screen.maxY - camera.frame.midY)
                Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1)
                    .frame(width: camera.frame.width, height: camera.frame.height)
                    .position(x: camera.frame.midX, y: geometry.screen.maxY - camera.frame.midY)
            }
            if let center = geometry.privacyIndicatorCenter {
                Circle().fill(Color.green).frame(width: geometry.privacyIndicatorDiameter, height: geometry.privacyIndicatorDiameter)
                    .position(x: center.x, y: geometry.screen.maxY - center.y)
            }
        }.frame(width: 520, height: 160)
        if let directory = ProcessInfo.processInfo.environment["GG_ALARM_OBSTRUCTION_RENDERS"] {
            let sceneRenderer = ImageRenderer(content: scene)
            sceneRenderer.scale = 2
            if let rendered = sceneRenderer.cgImage {
                let data = NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
                try? data?.write(to: URL(fileURLWithPath: directory).appendingPathComponent(key + ".png"))
            }
        }
        let dismiss = AlarmMetrics.dismissFrame(in: size, phase: phase, isRTL: rtl)
        let snooze = phase == .firing ? AlarmMetrics.snoozeFrame(in: size, isRTL: rtl) : nil
        let controls = snooze.map { dismiss.union($0) } ?? dismiss
        let obstruction = geometry.clientObstruction.offsetBy(dx: size.width / 2, dy: 0)
        check(controls.intersection(obstruction).isNull || controls.intersection(obstruction).width == 0,
              "controlsClearHostObstruction.\(key)")
        // Measure actual colored ink separately from control frames; the renderer is the production view.
        var ink = CGRect.null
        let iconX = rtl ? (size.width - 40)...(size.width - 10) : CGFloat(10)...CGFloat(40)
        var iconInk = CGRect.null
        for y in 0..<image.height { for x in 0..<image.width {
            let p = CGPoint(x: (Double(x) + 0.5) / 2, y: (Double(y) + 0.5) / 2)
            guard !controls.contains(p), let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                  c.redComponent > 0.5, c.greenComponent > 0.15, c.blueComponent < 0.15 else { continue }
            let pixel = CGRect(x: p.x - 0.25, y: p.y - 0.25, width: 0.5, height: 0.5)
            if phase == .firing && iconX.contains(p.x) { iconInk = iconInk.union(pixel) }
            else { ink = ink.union(pixel) }
        } }
        print("FRAME \(key) primary=\(shape.frame) dot=\(String(describing: dot)) camera=\(camera.frame) dismiss=\(dismiss) snooze=\(String(describing: snooze)) iconInk=\(iconInk) textInk=\(ink)")
    }
}
