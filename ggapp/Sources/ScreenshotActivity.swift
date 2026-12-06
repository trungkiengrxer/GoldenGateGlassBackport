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
    private let durationGroup = NSView()
    private let dot = CALayer()
    private let progress = CAShapeLayer()
    private let number = NSTextField(labelWithString: "")
    private let duration = NSTextField(labelWithString: "")
    private let title = NSTextField(labelWithString: "Screen Recording")
    private let stop = ScreenshotStopView()
    private let stopContent = CALayer()
    private let stopRing = CAShapeLayer()
    private let stopSquare = CALayer()
    private var state: ScreenshotState?
    private var lastPressed = false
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
        durationGroup.wantsLayer = true
        dot.backgroundColor = NSColor.systemRed.cgColor
        dot.cornerRadius = ScreenRecordingMetrics.dotSize / 2
        progress.fillColor = NSColor.clear.cgColor
        progress.strokeColor = NSColor.white.cgColor
        progress.lineWidth = 1.5
        layer?.addSublayer(progress)
        for label in [number, duration, title] {
            label.font = ScreenRecordingMetrics.font
            label.textColor = .white
        }
        if variant == .expanded {
            addSubview(durationGroup)
            durationGroup.layer?.addSublayer(dot)
            durationGroup.addSubview(duration)
            addSubview(number)
            addSubview(title)
        } else {
            layer?.addSublayer(dot)
            addSubview(number)
            addSubview(duration)
            addSubview(title)
        }
        switch variant {
        case .minimal: number.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        case .trailing: number.font = .monospacedDigitSystemFont(ofSize: 17, weight: .medium)
        case .leading, .expanded: number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        }
        duration.font = .monospacedDigitSystemFont(ofSize: ScreenRecordingMetrics.font.pointSize, weight: .medium)
        duration.textColor = .systemRed
        stop.wantsLayer = true
        stop.layer?.masksToBounds = false
        stop.setAccessibilityElement(true)
        stop.setAccessibilityRole(.button)
        stop.action = { [weak self] in self?.stopAction?() }
        stopContent.masksToBounds = false
        stopContent.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        stop.layer?.addSublayer(stopContent)
        stopRing.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        stopRing.fillColor = NSColor.clear.cgColor
        stopRing.strokeColor = NSColor.white.cgColor
        stopRing.lineWidth = ScreenRecordingMetrics.stopRingLine
        stopContent.addSublayer(stopRing)
        stopSquare.backgroundColor = NSColor.systemRed.cgColor
        stopSquare.cornerRadius = ScreenRecordingMetrics.stopSquareRadius
        stopContent.addSublayer(stopSquare)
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
        durationGroup.isHidden = variant != .expanded || counting
        dot.isHidden = counting || variant == .trailing
        number.isHidden = !counting || variant == .leading || variant == .expanded
        progress.isHidden = !counting || variant == .trailing || variant == .expanded
        duration.isHidden = variant != .expanded || counting
        title.isHidden = variant != .expanded
        stop.isHidden = variant != .expanded
        let flashTarget: CALayer? = variant == .expanded ? durationGroup.layer : dot
        if counting {
            flashTarget?.removeAnimation(forKey: "recordingFlash")
        } else if let flashTarget, flashTarget.animation(forKey: "recordingFlash") == nil {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 1
            animation.toValue = variant == .expanded ? 0.6 : 0.8
            animation.duration = variant == .expanded ? 0.5 : 0.75
            animation.autoreverses = true
            animation.repeatCount = .infinity
            flashTarget.add(animation, forKey: "recordingFlash")
        }
        if variant == .expanded, pressed != lastPressed {
            lastPressed = pressed
            let makeSpring = { (keyPath: String, from: Any, to: Any) -> CASpringAnimation in
                let response = pressed ? 0.3 : 0.4
                let damping = pressed ? 0.65 : 1.0
                let anim = CASpringAnimation(keyPath: keyPath)
                anim.mass = 1
                anim.stiffness = pow(2 * .pi / response, 2)
                anim.damping = 4 * .pi * damping / response
                anim.fromValue = from
                anim.toValue = to
                anim.duration = anim.settlingDuration
                return anim
            }
            let fromOpacity = stopContent.presentation()?.opacity ?? stopContent.opacity
            let toOpacity: Float = pressed ? 0.65 : 1.0
            stopContent.add(makeSpring("opacity", fromOpacity, toOpacity), forKey: "pressOpacity")
            stopContent.opacity = toOpacity
            let fromScale = (stopContent.presentation()?.value(forKeyPath: "transform.scale.x") as? CGFloat)
                ?? (stopContent.value(forKeyPath: "transform.scale.x") as? CGFloat ?? 1.0)
            let toScale: CGFloat = pressed ? 0.9 : 1.0
            stopContent.add(makeSpring("transform.scale", fromScale, toScale), forKey: "pressScale")
            stopContent.transform = pressed ? CATransform3DMakeScale(0.9, 0.9, 1) : CATransform3DIdentity
            if pressed {
                let trim = CABasicAnimation(keyPath: "strokeStart")
                trim.fromValue = stopRing.presentation()?.strokeStart ?? stopRing.strokeStart
                trim.toValue = 0.1
                trim.duration = 0.2
                trim.timingFunction = CAMediaTimingFunction(name: .easeIn)
                stopRing.add(trim, forKey: "stopTrim")
                stopRing.strokeStart = 0.1
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = -2 * Double.pi
                spin.duration = 1.0
                spin.repeatCount = .infinity
                spin.autoreverses = false
                stopRing.add(spin, forKey: "stopSpin")
            } else {
                stopRing.removeAnimation(forKey: "stopSpin")
                stopRing.removeAnimation(forKey: "stopTrim")
                stopRing.strokeStart = 0
            }
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }
    private func updateLayerScales() {
        let scale = max(window?.backingScaleFactor ?? 0, NSScreen.main?.backingScaleFactor ?? 2)
        for sublayer in [dot, progress, stopContent, stopRing, stopSquare] {
            sublayer.contentsScale = scale
        }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateLayerScales()
    }
    override func layout() {
        super.layout()
        let m = ScreenRecordingMetrics.self
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateLayerScales()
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
            let textInset: CGFloat = 2
            durationGroup.frame = CGRect(x: m.labelLeading, y: baseline - duration.firstBaselineOffsetFromTop,
                                         width: dotSize + m.durationSpacing + durationSize.width, height: durationSize.height)
            dot.frame = CGRect(x: 0, y: (durationSize.height - dotSize) / 2, width: dotSize, height: dotSize)
            duration.frame = CGRect(x: dotSize + m.durationSpacing - textInset, y: 0,
                                    width: durationSize.width, height: durationSize.height)
            let titleSize = title.fittingSize
            let capOffset = title.firstBaselineOffsetFromTop - (title.font?.capHeight ?? 0)
            title.frame = CGRect(x: m.labelLeading - textInset, y: (m.textTop(obstruction: sensorHeight) ?? baseline) - capOffset,
                                 width: titleSize.width, height: titleSize.height)
            stop.frame = m.stopButtonFrame(in: size)
            stopContent.bounds = stop.bounds
            stopContent.position = CGPoint(x: stop.bounds.midX, y: stop.bounds.midY)
            stopRing.bounds = stopContent.bounds
            stopRing.position = CGPoint(x: stopContent.bounds.midX, y: stopContent.bounds.midY)
            stopRing.path = CGPath(ellipseIn: stopContent.bounds, transform: nil)
            stopSquare.frame = CGRect(x: (stopContent.bounds.width - m.stopSquareSize) / 2,
                                      y: (stopContent.bounds.height - m.stopSquareSize) / 2,
                                      width: m.stopSquareSize, height: m.stopSquareSize)
        }
        CATransaction.commit()
    }
}

func shouldHideScreenshotStatusItem(state: ScreenshotState?, hasActivity: Bool, hostMode: ActivityMode) -> Bool {
    guard hasActivity, hostMode != .hidden, case .recording? = state else { return false }
    return true
}

@MainActor private final class ScreenshotLiveController {
    static let shared = ScreenshotLiveController()
    private var timer: Timer?
    private var activity: IslandActivity?
    private var views: [ScreenshotActivityView] = []
    private var stopping = false
    private var expansionTimestamp: Double?
    private var hostMode: ActivityMode = .compact
    private var currentState: ScreenshotState?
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
            currentState = nil
            hostMode = .compact
            statusItemHider.update(session: nil, active: false)
            views = []
            stopping = false
            expansionTimestamp = nil
            return
        }
        currentState = state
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
            next.onModeChange = { [weak self] mode in
                guard let self else { return }
                self.hostMode = mode
                self.expansionTimestamp = mode == .expanded ? CACurrentMediaTime() : nil
                self.syncStatusItem()
            }
            next.onTap = { [weak self] variant, point in
                if variant == .expanded, stopFrame.contains(point) { self?.stopNative() }
            }
            if next.start() {
                activity = next
                hostMode = .compact
                log.notice("native recording activity started")
            } else { views = []; retryAfter = Date().addingTimeInterval(2) }
        }
        views.forEach { $0.update(state, pressed: stopping) }
        activity?.refreshSizes()
        syncStatusItem(delegate: delegate)
    }
    private func syncStatusItem(delegate: AnyObject? = nil) {
        let active = shouldHideScreenshotStatusItem(state: currentState, hasActivity: activity != nil, hostMode: hostMode)
        let session = active ? (delegate ?? NSApp?.delegate).flatMap { ScreenshotNativeState.session($0) } : nil
        statusItemHider.update(session: session, active: active)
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
        if let state = ScreenshotNativeState.read(delegate) {
            views.forEach { $0.update(state, pressed: true) }
        }
        if let ts = expansionTimestamp {
            _ = ScreenshotNativeState.setTrimTimestamp(session, hostTime: ts)
        }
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
