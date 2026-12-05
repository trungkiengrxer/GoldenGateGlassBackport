import AppKit
import QuartzCore
import os

@MainActor private final class ScreenshotStopView: NSView {
    var action: (() -> Void)?
    var enabled = true
    override func accessibilityPerformPress() -> Bool {
        guard enabled else { return false }
        action?()
        return true
    }
}

/// Screenshot owns the native recording clock and session. The host receives only client surfaces.
@MainActor final class ScreenshotActivityView: NSView {
    enum Variant { case leading, trailing, minimal, expanded }
    private let variant: Variant
    private let sensorHeight: CGFloat
    private let dot = CALayer()
    private let progress = CAShapeLayer()
    private let number = NSTextField(labelWithString: "")
    private let duration = NSTextField(labelWithString: "")
    private let title = NSTextField(labelWithString: "Screen Recording")
    private let stop = ScreenshotStopView()
    private let stopRing = CAShapeLayer()
    private let stopSquare = CALayer()
    private var state: ScreenshotState?
    var stopAction: (() -> Void)?
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        if variant == .expanded { return ScreenRecordingMetrics.expandedSize(obstruction: sensorHeight) }
        if variant == .trailing {
            if case .countdown = state { return CGSize(width: max(12, number.fittingSize.width), height: sensorHeight) }
            return CGSize(width: 0, height: sensorHeight)
        }
        return CGSize(width: ScreenRecordingMetrics.frameSize, height: sensorHeight)
    }
    init(variant: Variant, sensorHeight: CGFloat) {
        self.variant = variant
        self.sensorHeight = sensorHeight
        super.init(frame: .zero)
        wantsLayer = true
        dot.backgroundColor = NSColor.systemRed.cgColor
        dot.cornerRadius = ScreenRecordingMetrics.dotSize / 2
        layer?.addSublayer(dot)
        progress.fillColor = NSColor.clear.cgColor
        progress.strokeColor = NSColor.white.cgColor
        progress.lineWidth = 1.5
        layer?.addSublayer(progress)
        for label in [number, duration, title] {
            label.font = ScreenRecordingMetrics.font
            label.textColor = .white
            addSubview(label)
        }
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        duration.font = .monospacedDigitSystemFont(ofSize: ScreenRecordingMetrics.font.pointSize, weight: .medium)
        duration.textColor = .systemRed
        stop.wantsLayer = true
        stop.setAccessibilityElement(true)
        stop.setAccessibilityRole(.button)
        stop.action = { [weak self] in self?.stopAction?() }
        stopRing.fillColor = NSColor.clear.cgColor
        stopRing.strokeColor = NSColor.white.cgColor
        stopRing.lineWidth = ScreenRecordingMetrics.stopRingLine
        stop.layer?.addSublayer(stopRing)
        stopSquare.backgroundColor = NSColor.systemRed.cgColor
        stopSquare.cornerRadius = ScreenRecordingMetrics.stopSquareRadius
        stop.layer?.addSublayer(stopSquare)
        addSubview(stop)
        setAccessibilityIdentifier(variant == .expanded ? "ScreenRecording.ExpandedView" : "ScreenRecording.\(variant)")
        stop.setAccessibilityIdentifier("ScreenRecording.StopButton")
    }
    required init?(coder: NSCoder) { nil }
    func update(_ state: ScreenshotState, pressed: Bool = false) {
        self.state = state
        if case .countdown(let remaining, _) = state { number.stringValue = "\(remaining)" }
        if case .recording(let elapsed) = state {
            let seconds = Int(elapsed)
            duration.stringValue = seconds >= 3600
                ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                : String(format: "%02d:%02d", seconds / 60, seconds % 60)
        }
        let counting: Bool
        if case .countdown = state { counting = true } else { counting = false }
        stop.setAccessibilityLabel(counting ? "Cancel Recording" : "Stop Recording")
        stop.enabled = !pressed
        dot.isHidden = counting || variant == .trailing
        number.isHidden = !counting || variant == .leading || variant == .expanded
        progress.isHidden = !counting || variant == .trailing || variant == .expanded
        duration.isHidden = variant != .expanded || counting
        title.isHidden = variant != .expanded
        stop.isHidden = variant != .expanded
        if counting { dot.removeAnimation(forKey: "recordingFlash") }
        else if dot.animation(forKey: "recordingFlash") == nil {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 1
            animation.toValue = variant == .expanded ? 0.6 : 0.8
            animation.duration = variant == .expanded ? 0.5 : 0.75
            animation.autoreverses = true
            animation.repeatCount = .infinity
            dot.add(animation, forKey: "recordingFlash")
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let m = ScreenRecordingMetrics.self
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let dotSize = m.dotSize
        dot.frame = CGRect(x: (bounds.width - dotSize) / 2, y: (bounds.height - dotSize) / 2, width: dotSize, height: dotSize)
        let numberSize = number.fittingSize
        number.frame = CGRect(x: (bounds.width - numberSize.width) / 2, y: (bounds.height - numberSize.height) / 2,
                              width: numberSize.width, height: numberSize.height)
        progress.frame = bounds
        progress.path = CGPath(ellipseIn: CGRect(x: (bounds.width - 15.5) / 2, y: (bounds.height - 15.5) / 2,
                                                width: 15.5, height: 15.5), transform: nil)
        if case .countdown(let remaining, let total) = state { progress.strokeEnd = CGFloat(remaining) / CGFloat(max(1, total)) }
        if variant == .expanded {
            let size = intrinsicContentSize
            let durationSize = duration.fittingSize
            let baseline = size.height / 2
            duration.frame = CGRect(x: m.labelLeading + dotSize + m.durationSpacing,
                                    y: baseline - duration.font!.ascender, width: durationSize.width, height: durationSize.height)
            dot.frame = CGRect(x: m.labelLeading, y: duration.frame.midY - dotSize / 2, width: dotSize, height: dotSize)
            let titleSize = title.fittingSize
            title.frame = CGRect(x: m.labelLeading, y: (m.textTop(obstruction: sensorHeight) ?? baseline) - 3,
                                 width: titleSize.width, height: titleSize.height)
            stop.frame = m.stopButtonFrame(in: size)
            stopRing.frame = stop.bounds
            stopRing.path = CGPath(ellipseIn: stop.bounds.insetBy(dx: m.stopRingLine / 2, dy: m.stopRingLine / 2), transform: nil)
            stopSquare.frame = CGRect(x: (stop.bounds.width - m.stopSquareSize) / 2, y: (stop.bounds.height - m.stopSquareSize) / 2,
                                      width: m.stopSquareSize, height: m.stopSquareSize)
        }
        CATransaction.commit()
    }
}

@MainActor private final class ScreenshotLiveController {
    static let shared = ScreenshotLiveController()
    private var timer: Timer?
    private var activity: IslandActivity?
    private var views: [ScreenshotActivityView] = []
    private var stopping = false
    private var retryAfter = Date.distantPast
    private var lastDiagnostic = ""
    private let statusItemHider = ScreenshotStatusItemHider()
    private let log = Logger(subsystem: "com.goldengate.ggapp", category: "screen-recording")
    func install() {
        guard timer == nil else { return }
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        step()
    }
    private func step() {
        guard let delegate = NSApp?.delegate,
              String(reflecting: type(of: delegate)) == "screencaptureui.AppDelegate" else { return }
        let snapshot = ScreenshotNativeState.read(delegate)
        let diagnostic: String
        switch snapshot {
        case .recording: diagnostic = "recording"
        case .countdown: diagnostic = "countdown"
        case nil: diagnostic = "idle"
        }
        if diagnostic != lastDiagnostic {
            lastDiagnostic = diagnostic
            log.notice("native state: \(diagnostic, privacy: .public)")
        }
        guard let state = snapshot else {
            if activity != nil { log.notice("native recording activity ended") }
            activity?.end()
            activity = nil
            statusItemHider.update(session: nil, active: false)
            views = []
            stopping = false
            return
        }
        if activity == nil, Date() >= retryAfter, IslandActivityKit.isAvailable {
            let height = IslandActivity.hostCompactHeight
            let leading = ScreenshotActivityView(variant: .leading, sensorHeight: height)
            let trailing = ScreenshotActivityView(variant: .trailing, sensorHeight: height)
            let minimal = ScreenshotActivityView(variant: .minimal, sensorHeight: height)
            let expanded = ScreenshotActivityView(variant: .expanded, sensorHeight: height)
            views = [leading, trailing, minimal, expanded]
            views.forEach { $0.update(state) }
            expanded.stopAction = { [weak self] in self?.stopNative() }
            let next = IslandActivity(kind: "screenRecording", priority: .high,
                compactLeadingView: { leading }, compactTrailingView: { trailing },
                minimalView: { minimal }, expandedView: { expanded })
            let stopFrame = ScreenRecordingMetrics.stopButtonFrame(in: expanded.intrinsicContentSize)
            next.interactiveRects = [.expanded: [stopFrame]]
            next.onTap = { [weak self] variant, point in
                if variant == .expanded, stopFrame.contains(point) { self?.stopNative() }
            }
            if next.start() {
                activity = next
                log.notice("native recording activity started")
            } else { views = []; retryAfter = Date().addingTimeInterval(2) }
        }
        views.forEach { $0.update(state, pressed: stopping) }
        activity?.refreshSizes()
        if case .recording = state, activity != nil {
            statusItemHider.update(session: ScreenshotNativeState.session(delegate), active: true)
        } else {
            statusItemHider.update(session: nil, active: false)
        }
    }
    private func stopNative() {
        guard !stopping, let delegate = NSApp.delegate else { return }
        if let cancel = ScreenshotNativeState.cancelButton(delegate) {
            stopping = ScreenshotNativeState.pressCancel(cancel)
            if stopping { log.notice("cancel requested through native Screenshot control") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.stopping = false }
            return
        }
        guard let session = ScreenshotNativeState.session(delegate),
              (session.value(forKey: "canStopRecording") as? NSNumber)?.boolValue == true else { return }
        stopping = true
        session.perform(NSSelectorFromString("stopRecording"))
        log.notice("stop requested on native Screenshot session")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.stopping = false }
    }
}

@_cdecl("gg_screenshot_activity_install")
public func ggScreenshotActivityInstall() {
    guard Bundle.main.bundleIdentifier == "com.apple.screencaptureui" else { return }
    DispatchQueue.main.async { ScreenshotLiveController.shared.install() }
}
