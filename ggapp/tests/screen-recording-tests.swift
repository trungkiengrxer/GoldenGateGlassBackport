import AppKit

private struct Style { var forVideo = true }
private struct ToolbarModel {
    var _style = Style()
    var _showTimerCountdown = true
    var _captureTimeDelay = "5s"
}
@MainActor private final class Toolbar: NSWindowController {
    var viewModel = ToolbarModel()
    init() { super.init(window: NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)) }
    required init?(coder: NSCoder) { nil }
}
@MainActor
private struct Interactive { var toolbar: Toolbar? = Toolbar() }
@MainActor
private struct Delegate { var interactiveSession: Interactive? = Interactive(); var captureDelay = 5.0 }
private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK  " : "FAIL") screenRecording.\(name)")
    if !value { failures += 1 }
}
private final class ToolbarAXNode: NSObject {
    var presses = 0
    @objc func accessibilityRole() -> NSString { "AXButton" }
    @objc func isAccessibilityEnabled() -> Bool { true }
    @objc func accessibilityPerformPress() -> Bool { presses += 1; return true }
}
@main enum ScreenRecordingTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let delegate = Delegate()
        check(ScreenshotNativeState.countdown(delegate) == .countdown(remaining: 5, total: 5), "readsActiveNativeCountdown")
        delegate.interactiveSession?.toolbar?.viewModel._showTimerCountdown = false
        check(ScreenshotNativeState.countdown(delegate) == nil, "configuredDelayIsNotAnActiveCountdown")
        delegate.interactiveSession?.toolbar?.viewModel._showTimerCountdown = true
        delegate.interactiveSession?.toolbar?.viewModel._style.forVideo = false
        check(ScreenshotNativeState.countdown(delegate) == nil, "stillScreenshotDoesNotPublishRecording")
        delegate.interactiveSession?.toolbar?.viewModel._style.forVideo = true
        delegate.interactiveSession?.toolbar?.viewModel._captureTimeDelay = "3s"
        check(ScreenshotNativeState.countdown(delegate) == .countdown(remaining: 3, total: 5), "usesNativeRemainingTime")
        delegate.interactiveSession?.toolbar?.viewModel._captureTimeDelay = "not a countdown"
        check(ScreenshotNativeState.countdown(delegate) == nil, "unknownCountdownTextFailsClosed")
        check(ScreenshotNativeState.recording(elapsed: 42.5) == .recording(elapsed: 42.5), "keepsNativeElapsedTime")
        check(ScreenshotNativeState.recording(elapsed: 0, creationDate: 100, now: 142.5) == .recording(elapsed: 42.5),
              "initialNativeClockUsesActualCreationDate")
        check(ScreenshotNativeState.recording(elapsed: 12, creationDate: 100, now: 142.5) == .recording(elapsed: 12),
              "reportedNativeClockTakesPrecedence")
        check(ScreenshotNativeState.recording(elapsed: 0, creationDate: .nan, now: 142.5) == .recording(elapsed: 0),
              "invalidCreationDateDoesNotInventTime")
        check(ScreenshotNativeState.recording(elapsed: .nan) == nil && ScreenshotNativeState.recording(elapsed: -1) == nil,
              "rejectsInvalidRecordingClock")
        check(ScreenshotNativeState.countdown(NSObject()) == nil, "unknownSchemaFailsClosed")
        delegate.interactiveSession?.toolbar?.viewModel._captureTimeDelay = "3s"
        let cancel = NSButton(title: "Localized Cancel", target: nil, action: nil)
        cancel.setAccessibilityRole(.button)
        let content = delegate.interactiveSession!.toolbar!.window!.contentView!
        content.setAccessibilityChildren([cancel])
        check(ScreenshotNativeState.cancelButton(delegate) === cancel, "countdownCancelUsesNativeToolbarWithoutTouchBar")
        let other = NSButton()
        other.setAccessibilityRole(.button)
        content.setAccessibilityChildren([cancel, other])
        check(ScreenshotNativeState.cancelButton(delegate) == nil, "ambiguousToolbarControlsFailClosed")
        let swiftUINode = ToolbarAXNode()
        content.setAccessibilityChildren([swiftUINode])
        check(ScreenshotNativeState.cancelButton(delegate) === swiftUINode, "swiftUIAccessibilityNodeNeedsNoFormalProtocolConformance")
        check(ScreenshotNativeState.pressCancel(swiftUINode) && swiftUINode.presses == 1, "cancelInvokesValidatedNativePressAction")
        content.setAccessibilityChildren([cancel])
        delegate.interactiveSession?.toolbar?.viewModel._showTimerCountdown = false
        check(ScreenshotNativeState.cancelButton(delegate) == nil, "cancelCannotActivateConfiguredTimer")
        exit(failures == 0 ? 0 : 1)
    }
}
