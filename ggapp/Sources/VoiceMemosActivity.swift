// Voice Memos Live Activity client inside GGApp: draws the four Voice Memos views at display refresh rate from
// Voice Memos' own RCActivityWaveformDataProvider and publishes them to GGIsland through IslandActivityKit.
// Uses AppKit/CALayer views backed by VoiceMemosMetrics (VoiceMemosViews.swift) because Voice Memos is a Mac
// Catalyst app that loads iOSSupport/SwiftUI rather than AppKit SwiftUI.NSHostingView.
import AppKit
import Foundation
import QuartzCore

@_silgen_name("gg_vm_recording_time")
private func ggVMRecordingTime(_ processor: AnyObject) -> Double

@_silgen_name("gg_vm_slice_amplitude")
private func ggVMSliceAmplitude(_ provider: AnyObject, _ start: Double, _ end: Double, _ full: UnsafeMutablePointer<ObjCBool>) -> Double

@_silgen_name("gg_vm_stop")
private func ggVMStop()

private let vmActiveNSColor = NSColor(srgbRed: VoiceMemosMetrics.activeRGB.0,
                                      green: VoiceMemosMetrics.activeRGB.1,
                                      blue: VoiceMemosMetrics.activeRGB.2, alpha: 1)
private let vmInactiveCGColor = NSColor.white.withAlphaComponent(VoiceMemosMetrics.inactiveAlpha).cgColor
private let vmStopCGColor = NSColor(srgbRed: 1, green: 0.3504, blue: 0.3462, alpha: 1).cgColor

/// CALayer-backed waveform matching 27.3 RCPlatterWaveformView (continuous horizontal scroll x(idx) inside a
/// clipped active region, plus optional fixed waiting dots after the playhead in expanded mode).
@MainActor private final class VMWaveformLayerView: NSView {
    private let slices: Int
    private let waiting: Int
    private let waveformHeight: CGFloat
    private let scale: CGFloat
    private let preferredSize: CGSize
    private let centered: Bool
    private let activeContainer = CALayer()
    private var activeBars: [CALayer] = []
    private var waitingBars: [CALayer] = []
    private var lastSamples: [(index: Int, level: Double)] = []
    private var lastTime: Double = 0

    init(slices: Int, waiting: Int = 0, waveformHeight: CGFloat, scale: CGFloat = 1, size: CGSize, centered: Bool) {
        self.slices = slices
        self.waiting = waiting
        self.waveformHeight = waveformHeight
        self.scale = scale
        self.preferredSize = size
        self.centered = centered
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        activeContainer.masksToBounds = true
        layer?.addSublayer(activeContainer)

        let w = VoiceMemosMetrics.sliceWidth * scale
        for _ in 0..<(slices + 1) {
            let l = CALayer()
            l.cornerRadius = w / 2
            l.backgroundColor = vmInactiveCGColor
            activeContainer.addSublayer(l)
            activeBars.append(l)
        }
        for _ in 0..<waiting {
            let l = CALayer()
            l.cornerRadius = w / 2
            l.backgroundColor = vmInactiveCGColor
            layer?.addSublayer(l)
            waitingBars.append(l)
        }
        let initial = voiceMemosVisibleSliceIndices(recordingTime: 0, count: slices).map { ($0, 0.0) }
        update(samples: initial, recordingTime: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { preferredSize }

    override func layout() {
        super.layout()
        update(samples: lastSamples, recordingTime: lastTime)
    }

    func update(samples: [(index: Int, level: Double)], recordingTime t: Double) {
        lastSamples = samples
        lastTime = t
        let m = VoiceMemosMetrics.self
        let w = m.sliceWidth * scale
        let p = m.slicePadding * scale
        let step = w + p
        let activeW = CGFloat(slices) * step
        let totalW = CGFloat(slices + waiting) * step
        let startX: CGFloat = centered ? max(0, (bounds.width - totalW) / 2) : 0
        let activeCG = vmActiveNSColor.cgColor
        let dotH = m.sliceHeight(level: 0, maxHeight: waveformHeight, scale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeContainer.frame = CGRect(x: startX, y: 0, width: activeW, height: bounds.height)
        for i in 0..<activeBars.count {
            guard i < samples.count else {
                activeBars[i].isHidden = true
                continue
            }
            let (idx, level) = samples[i]
            let x = m.sliceX(index: idx, recordingTime: t, slices: slices, scale: scale)
            let active = idx >= 0
            let h = active ? min(m.sliceHeight(level: level, maxHeight: waveformHeight, scale: scale),
                                 waveformHeight * m.edgeTaper(x: x, slices: slices, scale: scale))
                           : dotH
            activeBars[i].isHidden = false
            activeBars[i].frame = CGRect(x: x, y: (bounds.height - h) / 2, width: w, height: h)
            activeBars[i].backgroundColor = active ? activeCG : vmInactiveCGColor
        }
        for j in 0..<waitingBars.count {
            let x = startX + activeW + CGFloat(j) * step
            waitingBars[j].frame = CGRect(x: x, y: (bounds.height - dotH) / 2, width: w, height: dotH)
        }
        CATransaction.commit()
    }
}

/// Compact trailing time label matching VoiceMemosCompactTrailing.
@MainActor private final class VMCompactTrailingView: NSView {
    private let sensorHeight: CGFloat
    private let label = NSTextField(labelWithString: "0:00")
    private var lastLength = 4

    init(sensorHeight: CGFloat) {
        self.sensorHeight = sensorHeight
        super.init(frame: CGRect(x: 0, y: 0, width: 32, height: sensorHeight))
        wantsLayer = true
        label.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize,
                                                      weight: .medium)
        label.textColor = vmActiveNSColor
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        addSubview(label)
        sizeLabel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let s = label.fittingSize
        return NSSize(width: ceil(s.width), height: sensorHeight)
    }

    override func layout() {
        super.layout()
        sizeLabel()
    }

    private func sizeLabel() {
        let s = label.fittingSize
        label.frame = CGRect(x: 0, y: (bounds.height - s.height) / 2, width: ceil(s.width), height: ceil(s.height))
    }

    /// Updates the label text; returns true when the character count changed (10:00 / 1:00:00).
    func update(seconds: Int) -> Bool {
        let text = VoiceMemosMetrics.timeText(seconds)
        guard label.stringValue != text else { return false }
        label.stringValue = text
        sizeLabel()
        let grew = text.count != lastLength
        lastLength = text.count
        if grew { invalidateIntrinsicContentSize() }
        return grew
    }
}

/// Expanded view matching VoiceMemosExpanded (292 x 86: 16 active + 7 waiting slices, time label, stop button).
@MainActor private final class VMExpandedView: NSView {
    private let waveform: VMWaveformLayerView
    private let label = NSTextField(labelWithString: "0:00")

    init() {
        let m = VoiceMemosMetrics.self
        self.waveform = VMWaveformLayerView(
            slices: m.compactSlices,
            waiting: m.expandedInactiveSlices,
            waveformHeight: m.expandedWaveformHeight,
            scale: m.expandedSliceScale,
            size: CGSize(width: m.expandedWaveformWidth, height: m.expandedWaveformHeight),
            centered: false
        )
        super.init(frame: CGRect(origin: .zero, size: m.expandedSize))
        wantsLayer = true

        waveform.frame = CGRect(x: m.expandedPadding, y: (m.expandedSize.height - m.expandedWaveformHeight) / 2,
                                width: m.expandedWaveformWidth, height: m.expandedWaveformHeight)
        addSubview(waveform)

        label.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize,
                                                      weight: .medium)
        label.textColor = vmActiveNSColor
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        addSubview(label)

        // Stop button (VoiceMemosStopButton): white ring + continuous red rounded square.
        let stopTopLeft = m.stopButtonFrame(in: m.expandedSize)
        let stopFrame = CGRect(x: stopTopLeft.minX, y: m.expandedSize.height - stopTopLeft.maxY,
                               width: stopTopLeft.width, height: stopTopLeft.height)
        let ring = CAShapeLayer()
        let rInset = (stopFrame.width - m.stopRingDiameter) / 2
        ring.path = CGPath(ellipseIn: stopFrame.insetBy(dx: rInset, dy: rInset), transform: nil)
        ring.strokeColor = NSColor.white.cgColor
        ring.fillColor = nil
        ring.lineWidth = m.stopRingLine
        layer?.addSublayer(ring)

        let sq = CALayer()
        let sInset = (stopFrame.width - m.stopSquareSize) / 2
        sq.frame = stopFrame.insetBy(dx: sInset, dy: sInset)
        sq.backgroundColor = vmStopCGColor
        sq.cornerRadius = m.stopSquareRadius
        sq.cornerCurve = .continuous
        layer?.addSublayer(sq)

        layoutLabel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { VoiceMemosMetrics.expandedSize }

    private func layoutLabel() {
        let m = VoiceMemosMetrics.self
        let s = label.fittingSize
        let stopMinX = m.stopButtonFrame(in: m.expandedSize).minX
        let x = stopMinX - m.timeToStopSpacing - ceil(s.width)
        label.frame = CGRect(x: x, y: (m.expandedSize.height - s.height) / 2, width: ceil(s.width), height: ceil(s.height))
    }

    func update(samples: [(index: Int, level: Double)], recordingTime t: Double, seconds: Int) {
        waveform.update(samples: samples, recordingTime: t)
        let text = VoiceMemosMetrics.timeText(seconds)
        if label.stringValue != text {
            label.stringValue = text
            layoutLabel()
        }
    }
}

@MainActor private final class VoiceMemosLiveController: NSObject {
    static let shared = VoiceMemosLiveController()

    weak var processor: AnyObject?
    var provider: AnyObject?
    var activity: IslandActivity?

    private var compactLeadingView: VMWaveformLayerView?
    private var compactTrailingView: VMCompactTrailingView?
    private var minimalView: VMWaveformLayerView?
    private var expandedView: VMExpandedView?
    private var displayLink: CADisplayLink?
    private var fallbackTimer: Timer?
    private var timeGate = VoiceMemosTimeGate()
    private var finalizedAmplitudes: [Int: Double] = [:]   // 27.3 _updateAmplitudes: fullTimeRangeSampled == true cached
    private var lastSampledTime: Double = -1

    func start(processor: AnyObject, provider: AnyObject) {
        self.processor = processor
        self.provider = provider
        if activity != nil {
            ensureFramePump()
            return
        }
        guard IslandActivityKit.isAvailable else { return }
        let m = VoiceMemosMetrics.self
        let sensorHeight = IslandActivity.hostCompactHeight
        let leading = VMWaveformLayerView(
            slices: m.compactSlices,
            waveformHeight: m.compactWaveformHeight(sensorHeight: sensorHeight),
            size: CGSize(width: m.waveformWidth(slices: m.compactSlices), height: sensorHeight),
            centered: false
        )
        let trailing = VMCompactTrailingView(sensorHeight: sensorHeight)
        let minimal = VMWaveformLayerView(
            slices: m.minimalSlices,
            waveformHeight: m.minimalSize.height,
            size: m.minimalSize,
            centered: true
        )
        let expanded = VMExpandedView()

        let act = IslandActivity(
            kind: "voiceMemos",
            replacesMicrophoneActivity: true,
            compactLeadingView: { leading },
            compactTrailingView: { trailing },
            minimalView: { minimal },
            expandedView: { expanded }
        )
        act.onTap = { variant, p in
            if variant == .expanded && VoiceMemosMetrics.stopButtonFrame(in: VoiceMemosMetrics.expandedSize).contains(p) {
                ggVMStop()
            }
        }
        guard act.start() else { return }
        compactLeadingView = leading
        compactTrailingView = trailing
        minimalView = minimal
        expandedView = expanded
        activity = act
        timeGate = VoiceMemosTimeGate()
        finalizedAmplitudes = [:]
        lastSampledTime = -1
        step(force: true)
        ensureFramePump()
    }

    func end() {
        displayLink?.invalidate()
        displayLink = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        activity?.end(dismissAfter: 0)
        activity = nil
        compactLeadingView = nil
        compactTrailingView = nil
        minimalView = nil
        expandedView = nil
        processor = nil
        provider = nil
        timeGate = VoiceMemosTimeGate()
        finalizedAmplitudes = [:]
        lastSampledTime = -1
    }

    private func ensureFramePump() {
        guard displayLink == nil && fallbackTimer == nil else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let link = screen.displayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else {
            fallbackTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step(force: false) }
            }
        }
    }

    @objc private func tick() {
        step(force: false)
    }

    private func step(force: Bool) {
        guard let proc = processor, let prov = provider else { return }
        let rawT = ggVMRecordingTime(proc)
        let t = rawT.isFinite && rawT > 0 ? rawT : 0
        if t < lastSampledTime {
            finalizedAmplitudes = [:]
        }
        if !force && !timeGate.shouldAccept(t) { return }
        lastSampledTime = t

        let d = VoiceMemosMetrics.sliceDuration
        let compactIndices = voiceMemosVisibleSliceIndices(recordingTime: t, count: VoiceMemosMetrics.compactSlices)
        if let minKeep = compactIndices.first {
            finalizedAmplitudes = finalizedAmplitudes.filter { $0.key >= minKeep - 2 }
        }
        var frameLevels: [Int: Double] = [:]
        func amplitude(for index: Int) -> Double {
            if index < 0 { return 0 }
            if let cached = finalizedAmplitudes[index] { return cached }
            if let seen = frameLevels[index] { return seen }
            var full = ObjCBool(false)
            let raw = ggVMSliceAmplitude(prov, Double(index) * d, Double(index + 1) * d, &full)
            let level = raw.isFinite ? raw : 0
            if full.boolValue { finalizedAmplitudes[index] = level }
            frameLevels[index] = level
            return level
        }
        let compactSamples = compactIndices.map { ($0, amplitude(for: $0)) }
        let minimalSamples = voiceMemosVisibleSliceIndices(recordingTime: t, count: VoiceMemosMetrics.minimalSlices)
            .map { ($0, amplitude(for: $0)) }
        let sec = Int(t)
        compactLeadingView?.update(samples: compactSamples, recordingTime: t)
        minimalView?.update(samples: minimalSamples, recordingTime: t)
        expandedView?.update(samples: compactSamples, recordingTime: t, seconds: sec)
        if compactTrailingView?.update(seconds: sec) == true {
            activity?.refreshSizes()
        }
    }
}

@_cdecl("gg_vm_activity_start")
public func ggVMActivityStart(_ processor: AnyObject, _ provider: AnyObject) {
    MainActor.assumeIsolated {
        VoiceMemosLiveController.shared.start(processor: processor, provider: provider)
    }
}

@_cdecl("gg_vm_activity_end")
public func ggVMActivityEnd() {
    MainActor.assumeIsolated {
        VoiceMemosLiveController.shared.end()
    }
}
