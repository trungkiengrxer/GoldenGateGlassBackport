import AppKit

private var failures = 0
private func check(_ value: Bool, _ name: String) {
    print("\(value ? "OK  " : "FAIL") screenRecordingRender.\(name)")
    if !value { failures += 1 }
}
@main enum ScreenshotRenderTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let expanded = ScreenshotActivityView(variant: .expanded, sensorHeight: 34)
        expanded.update(.recording(elapsed: 42))
        expanded.frame.size = expanded.intrinsicContentSize
        expanded.layoutSubtreeIfNeeded()
        check(expanded.intrinsicContentSize == ScreenRecordingMetrics.expandedSize(obstruction: 34), "nativeExpandedDimensions")
        check(expanded.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "00:42" }, "rendersNativeElapsedClock")
        check(!expanded.subviews.contains { $0 is NSButton }, "remoteStopAvoidsModalMouseTracking")
        let trailing = ScreenshotActivityView(variant: .trailing, sensorHeight: 34)
        trailing.update(.countdown(remaining: 3, total: 5))
        check(trailing.intrinsicContentSize.width > 0, "countdownHasCompactTrailingNumber")
        trailing.update(.recording(elapsed: 42))
        check(trailing.intrinsicContentSize.width == 0, "recordingHasNoCompactTrailingIcon")
        let minimal = ScreenshotActivityView(variant: .minimal, sensorHeight: 34)
        check(minimal.intrinsicContentSize.width == 17, "minimalMatchesNativeWidth")
        exit(failures == 0 ? 0 : 1)
    }
}
