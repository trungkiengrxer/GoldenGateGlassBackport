// Permanent regression test for DesignLibrary MacGlassButton.glass GOT trampolines (FlexGlassButton.m + Flex.swift).
// Exercises real SwiftUI buttons (.glass, .glassProminent, .glass(.clear), disabled variants), non-MacGlassButton
// callers, GOT slot state, and fail-closed behavior in isolated processes.
import AppKit
import Darwin
import MachO
import SwiftUI

let mode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "enabled-regular"
var failures = 0
func check(_ cond: Bool, _ msg: String) {
    print(cond ? "OK  \(msg)" : "FAIL \(msg)")
    if !cond { failures += 1 }
}

typealias DebugFn = @convention(c) () -> UnsafePointer<CChar>
func flexEntries() -> Int {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_flex_debug") else { return -1 }
    let fn = unsafeBitCast(sym, to: DebugFn.self)
    let json = String(cString: fn())
    guard let data = json.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
          let entries = obj["entries"] else { return -1 }
    return Int(entries)
}

func countDesignLibraryGOT(pointingTo target: UnsafeMutableRawPointer?) -> Int {
    guard let target else { return 0 }
    var count = 0
    for i in 0..<_dyld_image_count() {
        guard let cName = _dyld_get_image_name(i),
              String(cString: cName).hasSuffix("/DesignLibrary"),
              let hdr = _dyld_get_image_header(i) else { continue }
        var size: UInt = 0
        guard let stubs = getsectiondata(
            UnsafeRawPointer(hdr).assumingMemoryBound(to: mach_header_64.self),
            "__TEXT", "__stubs", &size
        ) else { continue }
        var k: UInt = 0
        while k + 6 <= size {
            if stubs[Int(k)] == 0xff && stubs[Int(k + 1)] == 0x25 {
                var rel: Int32 = 0
                memcpy(&rel, stubs.advanced(by: Int(k + 2)), 4)
                let slotAddr = stubs.advanced(by: Int(k + 6) + Int(rel))
                var slotVal: UnsafeMutableRawPointer?
                memcpy(&slotVal, slotAddr, MemoryLayout<UnsafeMutableRawPointer?>.size)
                if slotVal == target { count += 1 }
            }
            k += 6
        }
    }
    return count
}

typealias GlassGetter = @convention(thin) () -> _Glass
func callTrampolineAsOtherCaller(_ symbol: String) -> String? {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol) else { return nil }
    let fn = unsafeBitCast(sym, to: GlassGetter.self)
    return fn().debugDescription
}

struct RegularButtonView: View {
    var body: some View {
        Button("Regular") {}.buttonStyle(.glass).frame(width: 180, height: 60)
    }
}

struct ProminentButtonView: View {
    var body: some View {
        Button("Prominent") {}.buttonStyle(.glassProminent).frame(width: 180, height: 60)
    }
}

struct ClearButtonView: View {
    var body: some View {
        Button("Clear") {}.buttonStyle(.glass(.clear)).frame(width: 180, height: 60)
    }
}

struct DisabledButtonsView: View {
    var body: some View {
        VStack(spacing: 8) {
            Button("Disabled Regular") {}.buttonStyle(.glass).disabled(true)
            Button("Disabled Prominent") {}.buttonStyle(.glassProminent).disabled(true)
            Button("Disabled Clear") {}.buttonStyle(.glass(.clear)).disabled(true)
        }.frame(width: 220, height: 140)
    }
}

struct NonButtonView: View {
    @State var text = ""
    var body: some View {
        VStack(spacing: 8) {
            TextField("Search", text: $text).textFieldStyle(.roundedBorder)
            Text("Plain").padding(8).glassEffect(.regular)
        }.frame(width: 220, height: 120)
    }
}

let regTramp = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_glass_regular")
let clrTramp = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_glass_clear")

if mode == "got-off" {
    let nReg = countDesignLibraryGOT(pointingTo: regTramp)
    let nClr = countDesignLibraryGOT(pointingTo: clrTramp)
    check(nReg == 0 && nClr == 0, "fail-closed / disabled leaves DesignLibrary GOT untouched (reg=\(nReg), clear=\(nClr))")
    if let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "gg_flex_glass_button_install") {
        typealias InstallFn = @convention(c) (Int, Int) -> Bool
        let install = unsafeBitCast(sym, to: InstallFn.self)
        check(!install(73, 8), "oversized _Glass (73B > 72B) fails closed")
        check(!install(41, 32), "overaligned _Glass (32B > 16B) fails closed")
        let nRegAfter = countDesignLibraryGOT(pointingTo: regTramp)
        let nClrAfter = countDesignLibraryGOT(pointingTo: clrTramp)
        check(nRegAfter == 0 && nClrAfter == 0, "failed _Glass size/align guard leaves GOT untouched")
    }
    exit(failures == 0 ? 0 : 1)
}

if mode == "non-button-callers" {
    let nReg = countDesignLibraryGOT(pointingTo: regTramp)
    let nClr = countDesignLibraryGOT(pointingTo: clrTramp)
    check(nReg == 1, "DesignLibrary _Glass.regular GOT slot points to gg_glass_regular (got \(nReg))")
    check(nClr == 1, "DesignLibrary _Glass.clear GOT slot points to gg_glass_clear (got \(nClr))")

    let regDesc = callTrampolineAsOtherCaller("gg_glass_regular") ?? ""
    check(!regDesc.isEmpty && !regDesc.contains("supportsFlexInteraction"),
          "non-MacGlassButton caller to _Glass.regular stays non-interactive (\(regDesc))")
    let clrDesc = callTrampolineAsOtherCaller("gg_glass_clear") ?? ""
    check(!clrDesc.isEmpty && !clrDesc.contains("supportsFlexInteraction"),
          "non-MacGlassButton caller to _Glass.clear stays non-interactive (\(clrDesc))")
    exit(failures == 0 ? 0 : 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(
    contentRect: NSRect(x: -2000, y: -2000, width: 240, height: 160),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
)

let rootView: AnyView
let expectedEntries: Int
switch mode {
case "enabled-regular":
    rootView = AnyView(RegularButtonView()); expectedEntries = 1
case "enabled-prominent":
    rootView = AnyView(ProminentButtonView()); expectedEntries = 1
case "enabled-clear":
    rootView = AnyView(ClearButtonView()); expectedEntries = 1
case "disabled-all":
    rootView = AnyView(DisabledButtonsView()); expectedEntries = 0
case "non-button-ui":
    rootView = AnyView(NonButtonView()); expectedEntries = 0
case "off-regular":
    rootView = AnyView(RegularButtonView()); expectedEntries = 0
default:
    print("FAIL unknown mode \(mode)"); exit(1)
}

let hosting = NSHostingView(rootView: rootView)
window.contentView = hosting
window.orderBack(nil)
hosting.layoutSubtreeIfNeeded()

DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
    let entries = flexEntries()
    check(entries == expectedEntries, "\(mode): expected \(expectedEntries) interactive glass entries, got \(entries)")
    window.close()
    exit(failures == 0 ? 0 : 1)
}

app.run()
