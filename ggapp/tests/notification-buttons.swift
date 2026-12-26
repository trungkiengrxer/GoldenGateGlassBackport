// Permanent regression test for GGNotificationUI.dylib (macOS 27.3 Notification Center glass text buttons).
// Verifies:
//   1. SwiftUI.ButtonStyle protocol descriptor and weak-linked SwiftUI symbol contract on host.
//   2. Fail-closed runtime struct/fieldmd/VWT/offset validation on malformed ButtonStyle layouts.
//   3. Live end-to-end SwiftUI resilient ButtonStyle witness-table patching + x86_64 thunk invocation
//      for both flexible-width (width == nil) and fixed-width (width == 24) buttons.
//   4. Static Mach-O validator on real 26.6 NotificationCenter.x86_64 (when provided) and mutated/corrupt copies.
import AppKit
import Foundation
import SwiftUI

nonisolated(unsafe) var gOriginalMakeBodyCalls = 0
nonisolated(unsafe) var gUnpatchedMakeBodyCalls = 0

struct UnpatchedReferenceStyle: ButtonStyle {
    let height: CGFloat
    let width: CGFloat?
    let cornerRadius: CGFloat
    let padding: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        gUnpatchedMakeBodyCalls += 1
        return configuration.label.frame(width: 77, height: 37)
    }
}

struct ValidNotificationButtonStyle: ButtonStyle {
    let height: CGFloat
    let width: CGFloat?
    let cornerRadius: CGFloat
    let padding: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        gOriginalMakeBodyCalls += 1
        return configuration.label.frame(width: 99, height: 49)
    }
}

struct WrongFieldCountStyle: ButtonStyle {
    let height: CGFloat
    let cornerRadius: CGFloat
    let padding: CGFloat

    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct WrongFieldNameStyle: ButtonStyle {
    let height: CGFloat
    let width: CGFloat?
    let radius: CGFloat
    let padding: CGFloat

    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct WrongFieldOrderStyle: ButtonStyle {
    let width: CGFloat?
    let height: CGFloat
    let cornerRadius: CGFloat
    let padding: CGFloat

    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct WrongFieldTypeStyle: ButtonStyle {
    let height: Float
    let width: CGFloat?
    let cornerRadius: CGFloat
    let padding: CGFloat

    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

@MainActor
private func renderButton<S: ButtonStyle>(title: String, style: S) -> CGSize {
    let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 240, height: 60),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let host = NSHostingView(rootView: Button(title, action: {}).buttonStyle(style))
    host.frame = NSRect(x: 0, y: 0, width: 240, height: 60)
    win.contentView = host
    host.layoutSubtreeIfNeeded()
    let sz = host.fittingSize
    win.orderOut(nil)
    return sz
}

private var gFail = 0
private var gCount = 0

private func expect(_ ok: Bool, _ name: String, _ detail: String = "") {
    gCount += 1
    if ok {
        print("OK  \(name)")
    } else {
        print("FAIL \(name)\(detail.isEmpty ? "" : " (\(detail))")")
        gFail = 1
    }
}

private func reasonString(_ ptr: UnsafePointer<CChar>?) -> String {
    ptr.map { String(cString: $0) } ?? "<null>"
}

@main
@MainActor
struct NotificationButtonsTestMain {
    static func main() {
        _ = NSApplication.shared
        var reason: UnsafePointer<CChar>? = nil

        // 1. Protocol & weak-linked SwiftUI symbol contract on host.
        let protoOK = gg_notif_check_button_style_protocol(&reason)
        expect(protoOK == 1, "SwiftUI.ButtonStyle protocol descriptor and weak SwiftUI symbols pass", reasonString(reason))

        // 2. Fail-closed runtime struct validation on malformed layouts.
        for badType in ["WrongFieldCountStyle", "WrongFieldNameStyle", "WrongFieldOrderStyle", "WrongFieldTypeStyle", "NoSuchStyle"] {
            reason = nil
            let rc = gg_notif_patch_button_style(nil, badType, "NotificationButtonsTest", &reason)
            expect(rc == 0 && reason != nil, "malformed/missing \(badType) fails closed", "rc=\(rc) reason=\(reasonString(reason))")
        }

        // 3. Patch ValidNotificationButtonStyle BEFORE SwiftUI builds its AttributeGraph node (just like at dylib load).
        gUnpatchedMakeBodyCalls = 0
        let unpatchedSize = renderButton(title: "Clear All", style: UnpatchedReferenceStyle(height: 24, width: nil, cornerRadius: 12, padding: 10))
        expect(gUnpatchedMakeBodyCalls > 0 && abs(unpatchedSize.width - 77) < 1 && abs(unpatchedSize.height - 37) < 1,
               "unpatched ButtonStyle invokes original makeBody (77x37)",
               "calls=\(gUnpatchedMakeBodyCalls) size=\(unpatchedSize)")

        reason = nil
        let patchOK = gg_notif_patch_button_style(nil, "ValidNotificationButtonStyle", "NotificationButtonsTest", &reason)
        expect(patchOK == 1, "valid 40B NotificationButtonStyle witness table patches cleanly", reasonString(reason))

        gOriginalMakeBodyCalls = 0
        let textSize = renderButton(title: "Clear All", style: ValidNotificationButtonStyle(height: 24, width: nil, cornerRadius: 12, padding: 10))
        let iconSize = renderButton(title: "X", style: ValidNotificationButtonStyle(height: 24, width: 24, cornerRadius: 12, padding: 0))
        expect(gOriginalMakeBodyCalls == 0, "patched ButtonStyle bypasses original makeBody (49pt) via x86_64 witness thunk", "calls=\(gOriginalMakeBodyCalls) textSize=\(textSize) iconSize=\(iconSize)")
        expect(abs(textSize.height - 24) < 1 && textSize.width > 24, "patched text button (width == nil) renders 24pt height and flexible width", "size=\(textSize)")
        expect(abs(iconSize.height - 24) < 1 && abs(iconSize.width - 24) < 1, "patched icon button (width == 24) renders 24x24 frame", "size=\(iconSize)")

        // 4. Static Mach-O validator on invalid/truncated buffers.
        let tiny = [UInt8](repeating: 0, count: 64)
        let tinyRC: Int32 = tiny.withUnsafeBytes { buf in
            let mh = buf.baseAddress!.assumingMemoryBound(to: mach_header_64.self)
            return gg_notif_validate_macho_image(mh, buf.count, "NotificationButtonStyle", "NotificationCenterApp", &reason)
        }
        expect(tinyRC == 0, "corrupt/truncated Mach-O buffer fails closed", reasonString(reason))

        // 5. Optional retained 26.6 NotificationCenter.x86_64 happy-path + mutated fail-closed checks.
        if CommandLine.arguments.count > 1 {
            let ncPath = CommandLine.arguments[1]
            if let data = try? Data(contentsOf: URL(fileURLWithPath: ncPath)) {
                reason = nil
                let goodRC: Int32 = data.withUnsafeBytes { buf in
                    let mh = buf.baseAddress!.assumingMemoryBound(to: mach_header_64.self)
                    return gg_notif_validate_macho_image(mh, buf.count, "NotificationButtonStyle", "NotificationCenterApp", &reason)
                }
                expect(goodRC == 1, "26.6 NotificationCenter.x86_64 passes static NotificationButtonStyle validator", reasonString(reason))

                // Mutate all occurrences of "cornerRadius\0" (including __swift5_reflstr): must fail closed.
                var mutatedName = data
                let needle = Data("cornerRadius\0".utf8)
                var hits = 0
                var searchStart = mutatedName.startIndex
                while let range = mutatedName.range(of: needle, in: searchStart..<mutatedName.endIndex) {
                    mutatedName[range.lowerBound + 3] = UInt8(ascii: "x")
                    searchStart = range.upperBound
                    hits += 1
                }
                if hits > 0 {
                    reason = nil
                    let badNameRC: Int32 = mutatedName.withUnsafeBytes { buf in
                        let mh = buf.baseAddress!.assumingMemoryBound(to: mach_header_64.self)
                        return gg_notif_validate_macho_image(mh, buf.count, "NotificationButtonStyle", "NotificationCenterApp", &reason)
                    }
                    expect(badNameRC == 0, "mutated NotificationCenter field name fails closed", reasonString(reason))
                } else {
                    expect(false, "locate cornerRadius in NotificationCenter.x86_64", "missing")
                }

                // Mutate struct numFields (offset 0x28c464 + 20) from 4 to 3: must fail closed.
                var mutatedFields = data
                let numFieldsOff = 0x28c464 + 20
                if numFieldsOff + 4 <= mutatedFields.count {
                    mutatedFields[numFieldsOff] = 3
                    reason = nil
                    let badFieldsRC: Int32 = mutatedFields.withUnsafeBytes { buf in
                        let mh = buf.baseAddress!.assumingMemoryBound(to: mach_header_64.self)
                        return gg_notif_validate_macho_image(mh, buf.count, "NotificationButtonStyle", "NotificationCenterApp", &reason)
                    }
                    expect(badFieldsRC == 0, "mutated NotificationCenter numFields fails closed", reasonString(reason))
                }

                // Clear resilient conformance flag (0x251868 + 12, bit 0x20000): must fail closed.
                var mutatedFlags = data
                let cflagsOff = 0x251868 + 12
                if cflagsOff + 4 <= mutatedFlags.count {
                    mutatedFlags[cflagsOff + 2] &= ~0x02
                    reason = nil
                    let badFlagsRC: Int32 = mutatedFlags.withUnsafeBytes { buf in
                        let mh = buf.baseAddress!.assumingMemoryBound(to: mach_header_64.self)
                        return gg_notif_validate_macho_image(mh, buf.count, "NotificationButtonStyle", "NotificationCenterApp", &reason)
                    }
                    expect(badFlagsRC == 0, "non-resilient NotificationCenter conformance fails closed", reasonString(reason))
                }
            } else {
                expect(false, "read NotificationCenter.x86_64", ncPath)
            }
        } else {
            print("SKIP retained NotificationCenter.x86_64 check (apple-bin not present)")
        }

        // 6. Thin NotificationCenter images of the other retained macOS builds.
        for path in CommandLine.arguments.dropFirst(2) {
            let label = URL(fileURLWithPath: path).lastPathComponent
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                expect(false, "read \(label)", path)
                continue
            }
            reason = nil
            let rc: Int32 = data.withUnsafeBytes { buf in
                let mh = buf.baseAddress!.assumingMemoryBound(to: mach_header_64.self)
                return gg_notif_validate_macho_image(mh, buf.count, "NotificationButtonStyle", "NotificationCenterApp", &reason)
            }
            expect(rc == 1, "\(label) passes static NotificationButtonStyle validator", reasonString(reason))
        }

        print(gFail == 0 ? "TOTAL: \(gCount)/\(gCount) passed" : "TOTAL: some failed")
        exit(Int32(gFail))
    }
}
