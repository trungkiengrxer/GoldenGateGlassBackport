// Unit tests for macOS 27.3 NSSegmentedControl sliding pill & liquidLens physics (Sources/SegmentedLens.swift).
// Compiled by tests/run-tests.sh with Spring.swift + SegmentedLens.swift (no SwiftUI).
import AppKit

let ggTrace = false
enum GGFlexDriver { static let synthetic = true }
func ggLog(_ s: String) {}
func ggMakeSegmentLens() -> NSView? { nil }
func ggSegmentMaterialSupported() -> Bool { true }
func ggFeatureLog(_ name: String, _ on: Bool, _ reason: String) {}
func ggCheckMethod(_ feature: String, _ cls: String, _ sel: String, _ enc: String, _ cm: Bool) -> Bool { true }

var bad = 0
func expect(_ c: Bool, _ m: String) { print(c ? "OK  \(m)" : "FAIL \(m)"); if !c { bad += 1 } }

func stepModel(_ m: inout GGSegmentedLensModel, for duration: Double, allowLens: Bool = true) -> Bool {
    var done = false, elapsed = 0.0
    let dt = 1.0 / 120.0
    while elapsed < duration - 1e-9 {
        done = m.step(dt: dt, allowLens: allowLens)
        elapsed += dt
        if done { break }
    }
    return done
}

let seg0 = CGRect(x: 4, y: 4, width: 94, height: 28)    // centerX = 51
let seg2 = CGRect(x: 166, y: 4, width: 85, height: 28)  // centerX = 208.5

// 1. Programmatic slide: critically damped (response 0.35, damping 1.0), zero overshoot, no lift.
do {
    var m = GGSegmentedLensModel()
    m.beginSlide(from: seg0, to: seg2, cornerRadius: 14)
    var maxX = 0.0
    var maxLift = 0.0
    for _ in 0..<240 {
        _ = m.step(dt: 1.0 / 120.0, allowLens: true)
        maxX = max(maxX, m.centerX.value)
        maxLift = max(maxLift, m.lift.value)
    }
    expect(maxX <= Double(seg2.midX) + 0.25, "programmatic slide is critically damped (no overshoot: maxX \(maxX) <= \(seg2.midX))")
    expect(maxLift == 0 && m.lensOpacity == 0, "programmatic slide does not lift glass lens (maxLift \(maxLift))")
    expect(!m.active && abs(m.centerX.value - Double(seg2.midX)) < 0.01 && abs(m.width.value - Double(seg2.width)) < 0.01,
           "programmatic slide settles cleanly to seg2 (x=\(m.centerX.value), w=\(m.width.value))")
}

// 2. Press & hold on another segment: lifts glass lens (spring 0.25/1.0), slides smoothly, crossfades resting pill out.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg2, cornerRadius: 14)
    _ = stepModel(&m, for: 0.15)
    expect(m.lift.value > 0.65 && m.lensOpacity > 0.85, "press 0.15s lifts glass lens (lift \(m.lift.value), op \(m.lensOpacity))")
    expect(m.restingOpacity < 0.15, "resting pill fades out as lens lifts (restingOp \(m.restingOpacity))")
    expect(m.centerX.value > Double(seg0.midX) + 40 && m.centerX.value < Double(seg2.midX),
           "mid-slide centerX smoothly between seg0 and seg2 (\(m.centerX.value))")
    expect(m.liftedFrame.height > seg0.height + 5, "lifted glass frame expands vertically (\(m.liftedFrame.height) > \(seg0.height + 5))")
    // Velocity stretch while moving fast across segments
    expect(m.scaleX > 1.01 && m.scaleX <= 1.15 && m.scaleY < 0.995 && m.scaleY >= 0.85,
           "liquidLens velocity stretch active mid-slide (scaleX \(m.scaleX), scaleY \(m.scaleY))")
    // Release: glides to rest, lowers lens, returns to resting pill
    m.endPress(target: seg2)
    let done = stepModel(&m, for: 2.0)
    expect(done && !m.active && m.lift.value == 0 && m.lensOpacity == 0 && abs(m.scaleX - 1) < 1e-6,
           "release settles cleanly to rest (done=\(done), lift=\(m.lift.value), scaleX=\(m.scaleX))")
}

// 3. Continuous drag tracking across segments with velocity stretch bounded to liquidLens limits.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg0, cornerRadius: 14)
    _ = stepModel(&m, for: 0.15)
    var peakScaleX = 1.0
    for i in 1...20 {
        let targetX = Double(seg0.midX) + Double(i) * 10.0   // 200 pt drag over ~0.16s (~1200 pt/s)
        m.updateDrag(centerX: targetX, width: 85)
        _ = m.step(dt: 1.0 / 120.0, allowLens: true)
        peakScaleX = max(peakScaleX, m.scaleX)
    }
    expect(m.dragging && m.centerX.value > 150, "drag continuously follows pointer (centerX \(m.centerX.value))")
    expect(peakScaleX > 1.02 && peakScaleX <= 1.15, "drag stretch stays within liquidLens bounds (peakScaleX \(peakScaleX))")
    // Hold still after drag: stretch relaxes back to 1.0 while lens stays lifted
    _ = stepModel(&m, for: 1.2)
    expect(abs(m.scaleX - 1.0) < 0.005 && m.lift.value > 0.99, "holding still after drag relaxes stretch to 1 while staying lifted (scaleX \(m.scaleX), lift \(m.lift.value))")
}

// 4. Reduce Transparency (allowLens = false): pill still slides smoothly, but glass lens never lifts.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg2, cornerRadius: 14)
    _ = stepModel(&m, for: 0.25, allowLens: false)
    expect(m.lift.value == 0 && m.lensOpacity == 0 && m.restingOpacity == 1,
           "allowLens=false keeps resting pill opaque and skips glass lift")
    expect(m.centerX.value > Double(seg0.midX) + 80, "allowLens=false still slides pill smoothly (\(m.centerX.value))")
    m.endPress(target: seg2)
    expect(stepModel(&m, for: 2.0, allowLens: false), "allowLens=false settles cleanly on release")
}

// 5. Mid-flight retargeting preserves velocity and smoothly redirects without jumping.
do {
    var m = GGSegmentedLensModel()
    m.beginSlide(from: seg0, to: seg2, cornerRadius: 14)
    _ = stepModel(&m, for: 0.1)
    let midX = m.centerX.value
    let midV = m.centerX.velocity
    m.beginSlide(from: seg2, to: seg0, cornerRadius: 14)   // retarget back to seg0 mid-flight
    expect(abs(m.centerX.value - midX) < 1e-9 && abs(m.centerX.velocity - midV) < 1e-9,
           "mid-flight retarget keeps position and velocity without snapping")
    expect(stepModel(&m, for: 2.0) && abs(m.centerX.value - Double(seg0.midX)) < 0.01,
           "mid-flight retarget settles back to seg0")
}

// 6. Fast click (30ms press -> release) on another segment lingers glass lens while gliding and settles within 0.55s.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg2, cornerRadius: 14, trackWidth: 320)
    _ = stepModel(&m, for: 0.03)
    m.endPress(target: seg2)
    _ = stepModel(&m, for: 0.10)   // t = 0.13s, mid-glide
    // Release retargets the 0.25/1 spring to zero; 27.3 0x19612f41c..430 fades glass opacity with lift (0..1).
    var expected = GGSpring(value: 0, velocity: 0)
    for _ in 0..<4 { expected.step(to: 1, response: 0.25, damping: 1, dt: 1.0 / 120) }
    for _ in 0..<12 { expected.step(to: 0, response: 0.25, damping: 1, dt: 1.0 / 120) }
    expect(abs(m.lift.value - expected.value) < 1e-9 && m.lift.value > 0 && abs(m.lensOpacity - m.lift.value) < 1e-9,
           "fast 30ms click smoothly fades glass lens opacity with lift mid-glide (lift \(m.lift.value), op \(m.lensOpacity))")
    // 27.3 0x196132f4c clamps the unexpanded resting rect inside track bounds, not the expanded glass capsule.
    expect(m.restingFrame.minX >= 0 && m.restingFrame.maxX <= 320,
           "unexpanded resting frame stays clamped inside track bounds [0..320] (frame \(m.restingFrame))")
    let settledFast = stepModel(&m, for: 0.45)
    expect(settledFast && !m.active && m.lift.value == 0,
           "fast click settles cleanly within ~0.55s without stuck tail (settled=\(settledFast))")
}

// DesignLibrary 26C5047e: glass opacity (0x19612f41c..430) and resting pill opacity (0x196130204..218)
// crossfade smoothly with the 0.25/1.0 lift spring (no binary 1.0 plateau or dist<8 delay).
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg2, cornerRadius: 14)
    _ = m.step(dt: 1.0 / 240, allowLens: true)
    expect(m.lift.value > 0 && abs(m.lensOpacity - m.lift.value) < 1e-9 && abs(m.restingOpacity - (1 - m.lift.value)) < 1e-9,
           "rising lift crossfades glass and resting pill smoothly (lift \(m.lift.value), lensOp \(m.lensOpacity), restOp \(m.restingOpacity))")
    m.endPress(target: seg2)
    _ = stepModel(&m, for: 0.09)
    expect(abs(m.lensOpacity - m.lift.value) < 1e-9 && abs(m.restingOpacity - (1 - m.lift.value)) < 1e-9,
           "release crossfades glass out and resting pill in continuously (lift \(m.lift.value), lensOp \(m.lensOpacity), restOp \(m.restingOpacity))")
}

// 26C5047e SwiftUICore movementFlexRange: cursor travel is measured in points per axis.
for (w, h, points, maximum) in [(94.0, 28.0, 2.5, 1.10), (12, 28, 2.5, 1.10), (194, 64, 2.5 + 22.5 * 27 / 33, 1.10 + 0.05 * 27 / 33), (194, 70, 25, 1.15)] {
    var m = GGSegmentedLensModel()
    m.snap(to: CGRect(x: 0, y: 0, width: w, height: h), cornerRadius: h / 2)
    m.lift.value = 1
    // Composer supplies the unexpanded frame to FlexInteraction.
    let width = m.restingFrame.width
    let range = GGSegmentFlex.range(width, progress: min(max((min(width, h) - 37) / 33, 0), 1))
    expect(abs(range.upperBound - min(maximum, (width + points) / width)) < 1e-9,
           "cursor movement range uses lens width \(width), got \(range.upperBound)")
    let over = GGSegmentFlex.softened(1, in: range)
    expect(over > range.upperBound - 1 && over <= range.upperBound - 1 + (range.upperBound - range.lowerBound) / 3 + 1e-9,
           "soft clamp preserves a bounded overshoot at width \(width)")
}

// A delayed callback after tab reload must not rewind the compositor's slide.
do {
    var delayed = GGSegmentedLensModel()
    delayed.beginPress(from: seg0, target: seg2, cornerRadius: 14)
    _ = stepModel(&delayed, for: 0.05)
    delayed.endPress(target: seg2)
    var continuous = delayed
    _ = stepModel(&continuous, for: 0.20)
    _ = delayed.step(dt: 0.20, allowLens: true)
    expect(abs(delayed.centerX.value - continuous.centerX.value) < 1 && abs(delayed.lift.value - continuous.lift.value) < 0.05,
           "200ms tab reload preserves slide and lift progress")
}

// A quick release changes the lift target even if the slide has far to go.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg2, cornerRadius: 14)
    _ = stepModel(&m, for: 4.0 / 120)
    let released = m.lift.value
    m.endPress(target: seg2)
    _ = stepModel(&m, for: 0.10)
    expect(m.lift.value < released && abs(m.lensOpacity - m.lift.value) < 1e-9,
           "release lowers lens lift and opacity together while still sliding (lift \(m.lift.value), op \(m.lensOpacity))")
}

// 26C5047e uses signed changes in speed, so braking must be able to squeeze X and expand Y.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg0, cornerRadius: 14)
    _ = stepModel(&m, for: 0.10)
    m.updateDrag(centerX: seg2.midX, width: seg2.width)
    _ = stepModel(&m, for: 8.0 / 120)
    m.updateDrag(centerX: seg0.midX, width: seg0.width)
    var squeezed = false
    for _ in 0..<90 {
        _ = m.step(dt: 1.0 / 120, allowLens: true)
        if m.scaleX < 1 && m.scaleY > 1 { squeezed = true }
    }
    expect(squeezed, "direction reversal produces horizontal compression and vertical expansion")
}

do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg0, cornerRadius: 14)
    _ = stepModel(&m, for: 1)
    expect(abs(m.liftedFrame.width - 110) < 0.01 && abs(m.liftedFrame.height - 42) < 0.01,
           "28pt reference height expands frame by 16 x 14 before track clipping")
}

// Reference heights include compatibility sizes. The expansion is applied once,
// independently of how much padding the native pill already has.
for (height, dw, dh) in [(13.0, 8.0, 6.0), (16, 10, 8), (20, 12, 10), (24, 14, 12), (36, 20, 16)] {
    var m = GGSegmentedLensModel()
    let rect = CGRect(x: 24, y: 12, width: 80, height: height)
    m.beginPress(from: rect, target: rect, cornerRadius: height / 2)
    _ = stepModel(&m, for: 1)
    expect(abs(m.liftedFrame.width - rect.width - dw) < 0.01 && abs(m.liftedFrame.height - height - dh) < 0.01 &&
           m.liftedFrame.midX == rect.midX && m.liftedFrame.midY == rect.midY,
           "centered expansion at \(height) pt is \(dw) x \(dh)")
}

// Equal movement in opposite directions must have equal scale and opposite drift.
do {
    let size = CGSize(width: 90, height: 28)
    var right = GGSegmentFlex(), left = GGSegmentFlex(), down = GGSegmentFlex()
    for i in 0...6 {
        let x = CGFloat(i * i)
        right.step(center: CGPoint(x: x, y: 0), size: size, tracking: true, dt: 1.0 / 120)
        left.step(center: CGPoint(x: -x, y: 0), size: size, tracking: true, dt: 1.0 / 120)
        down.step(center: CGPoint(x: 0, y: x), size: size, tracking: true, dt: 1.0 / 120)
    }
    expect(right.value.x == left.value.x && right.value.y == left.value.y && right.value.z < 0 &&
           right.value.z == -left.value.z && right.value.w == 0, "mirrored motion reverses drift but not stretch")
    expect(down.value.x < 0 && down.value.y > 0 && down.value.z == 0 && down.value.w < 0,
           "vertical movement drives its own scale and drift")
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg2, cornerRadius: 14)
    _ = stepModel(&m, for: 1)
    expect(abs(m.contentScale - 1.10) < 1e-6, "held content magnification is 1.10 independent of stretch")
    m.reset()
    expect(m.contentScale == 1 && m.scaleX == 1 && m.scaleY == 1, "cancellation clears magnification and flex")
}

// A fast click over a long span must fade the resting pill in smoothly on landing instead of popping 0 -> 1 in one frame.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: CGRect(x: 300, y: 4, width: 72, height: 28), cornerRadius: 14, trackWidth: 385)
    _ = stepModel(&m, for: 0.03)
    m.endPress(target: CGRect(x: 300, y: 4, width: 72, height: 28))
    var prev = m.restingOpacity
    var maxStep = 0.0
    for _ in 0..<120 {
        let done = m.step(dt: 1.0 / 60.0, allowLens: true)
        let cur = done ? 1.0 : m.restingOpacity
        maxStep = max(maxStep, abs(cur - prev))
        prev = cur
        if done { break }
    }
    expect(maxStep < 0.35, "fast click landing fades resting pill without a single-frame pop (maxStep \(maxStep))")
}

// Regression (Defect #2): Release from full lift must fade glass lens opacity smoothly to 0 with no 1.0 plateau or hard pop-off.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg0, cornerRadius: 14, trackWidth: 385)
    _ = stepModel(&m, for: 0.35)
    expect(m.lensOpacity > 0.98, "full hold reaches full glass opacity (\(m.lensOpacity))")
    m.endPress(target: seg0)
    var prev = m.lensOpacity
    var maxDrop = 0.0
    var belowHalf = false
    for _ in 0..<120 {
        let done = m.step(dt: 1.0 / 60.0, allowLens: true)
        let cur = done ? 0.0 : m.lensOpacity
        maxDrop = max(maxDrop, abs(cur - prev))
        if !done && cur < 0.5 && cur > 0.02 { belowHalf = true }
        prev = cur
        if done { break }
    }
    expect(belowHalf && maxDrop < 0.25, "release fades lensOpacity smoothly without 1->0 pop-off (belowHalf=\(belowHalf), maxDrop=\(maxDrop))")
}

// Regression (Defect #7): 27.3 0x196132f4c clamps unexpanded rect to track, so edge-segment liftedFrame stays centered on restingFrame.
do {
    let leftEdge = CGRect(x: 4, y: 4, width: 72, height: 28)
    let rightEdge = CGRect(x: 309, y: 4, width: 72, height: 28)
    for (label, edge) in [("left", leftEdge), ("right", rightEdge)] {
        var m = GGSegmentedLensModel()
        m.beginPress(from: edge, target: edge, cornerRadius: 14, trackWidth: 385)
        _ = stepModel(&m, for: 0.5)
        expect(abs(m.liftedFrame.midX - m.restingFrame.midX) < 0.01,
               "\(label) edge segment lifted lens stays centered on label (liftedMidX \(m.liftedFrame.midX) vs restingMidX \(m.restingFrame.midX))")
    }
}

// Regression (Defect #8): 27.3 0x196132f4c drag tracks pointer 1:1 with zero lag, fixed initial width until release, and zero post-stop overshoot.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg0, cornerRadius: 14, trackWidth: 385)
    _ = stepModel(&m, for: 0.35)
    var maxLag = 0.0
    var widthChanged = false
    for i in 1...15 {
        let targetX = Double(seg0.midX) + Double(i) * 12.0   // 180pt fast drag
        m.updateDrag(centerX: targetX, width: seg0.width)
        _ = m.step(dt: 1.0 / 60.0, allowLens: true)
        maxLag = max(maxLag, abs(m.restingFrame.midX - targetX))
        if abs(m.restingFrame.width - seg0.width) > 0.01 { widthChanged = true }
    }
    let stoppedAt = Double(seg0.midX) + 15.0 * 12.0
    var maxOvershoot = 0.0
    for _ in 0..<20 {
        _ = m.step(dt: 1.0 / 60.0, allowLens: true)
        maxOvershoot = max(maxOvershoot, abs(m.restingFrame.midX - stoppedAt))
    }
    expect(maxLag < 0.5, "continuous drag tracks pointer 1:1 without spring lag (maxLag \(maxLag))")
    expect(!widthChanged, "drag preserves initial segment width until release")
    expect(maxOvershoot < 0.5, "stopping drag does not overshoot or creep past cursor (maxOvershoot \(maxOvershoot))")
}

// Regression (#5): Production updateDrag(translation:) 1:1 tracking, unequal segment widths, track clamping + symmetric overhang, and out-of-bounds reversal/cancel.
do {
    let narrow = CGRect(x: 4, y: 4, width: 60, height: 28)    // midX = 34
    let wide = CGRect(x: 200, y: 4, width: 110, height: 28)   // midX = 255
    var m = GGSegmentedLensModel()
    m.beginPress(from: narrow, target: narrow, cornerRadius: 14, trackMinX: 4, trackMaxX: 310)
    _ = stepModel(&m, for: 0.35)
    // 1:1 translation with unequal target segment: width stays initial (60) during drag.
    m.updateDrag(translation: 150)
    expect(abs(m.restingFrame.midX - (Double(narrow.midX) + 150)) < 1e-9, "updateDrag(translation:) tracks 1:1 with zero lag")
    expect(abs(m.restingFrame.width - 60) < 1e-9, "updateDrag(translation:) preserves initial width across unequal segments")
    // Over-drag far past right track end clamps unexpanded rect to [4, 310] while liftedFrame stays centered on restingFrame.
    m.updateDrag(translation: 500)
    expect(abs(m.restingFrame.maxX - 310) < 1e-9 && abs(m.liftedFrame.midX - m.restingFrame.midX) < 0.01 && m.liftedFrame.maxX > 310,
           "over-drag right clamps unexpanded rect to trackMaxX and overhangs liftedFrame symmetrically")
    // Over-drag far past left track end clamps unexpanded rect to trackMinX and overhangs symmetrically.
    m.updateDrag(translation: -500)
    expect(abs(m.restingFrame.minX - 4) < 1e-9 && abs(m.liftedFrame.midX - m.restingFrame.midX) < 0.01 && m.liftedFrame.minX < 4,
           "over-drag left clamps unexpanded rect to trackMinX and overhangs liftedFrame symmetrically")
    // Release onto wide segment: width animates smoothly from 60 -> 110 and settles even if trackMaxX shifted slightly.
    m.endPress(target: wide)
    _ = stepModel(&m, for: 0.08)
    expect(m.restingFrame.width > 65 && m.restingFrame.width < 108, "release animates width smoothly to wider target (\(m.restingFrame.width))")
    let done = stepModel(&m, for: 1.5)
    expect(done && !m.active && abs(m.restingFrame.width - 110) < 0.01, "unequal-width release settles cleanly to wide target")
}

// Regression (#4): Stale trackMinX/trackMaxX slightly narrower than targetCenterX must not deadlock done.
do {
    var m = GGSegmentedLensModel()
    let seg = CGRect(x: 4, y: 4, width: 60, height: 28)
    m.beginPress(from: seg, target: seg, cornerRadius: 14, trackMinX: 6, trackMaxX: 300)
    _ = stepModel(&m, for: 0.3)
    m.endPress(target: seg)
    let done = stepModel(&m, for: 1.5)
    expect(done && !m.active, "release settles without deadlocking when trackMinX shifts by 2pt")
}

// Regression (#2/#3): Capped per-tick dt (1/30s) during descent fades lensOpacity across multiple frames without 1-frame snap.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg0, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    _ = stepModel(&m, for: 0.35)
    m.endPress(target: seg0)
    var midFrames = 0
    for _ in 0..<40 {
        let done = m.step(dt: 1.0 / 30.0, allowLens: true)
        if !done && m.lensOpacity > 0.05 && m.lensOpacity < 0.90 { midFrames += 1 }
        if done { break }
    }
    expect(midFrames >= 4, "capped 1/30s descent produces multi-frame crossfade without 1-frame pop-off (midFrames=\(midFrames))")
}

// Regression (reviewer #25): stepping with canSettle=false while an external compositor lift animation is active must not call reset() or clear active.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg0, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    _ = stepModel(&m, for: 0.35)
    m.endPress(target: seg0)
    // Simulate a long main-thread tick while activeLift is still driving lift on WindowServer.
    let done = m.step(dt: 0.5, allowLens: true, canSettle: false)
    expect(!done && m.active, "step(canSettle: false) never resets or clears active while external compositor lift owns settlement (done=\(done), active=\(m.active))")
}

// Regression (27.3 0x19612f41c & 0x196130204): restingOpacity + lensOpacity stays 1.0 continuously from t=0
// across far-segment press, fast 30ms click release, and mid-flight press interruption (pill never disappears).
do {
    let segFar = CGRect(x: 309, y: 4, width: 72, height: 28)
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: segFar, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    var maxErr = abs(m.restingOpacity + m.lensOpacity - 1.0)
    var minSum = m.restingOpacity + m.lensOpacity
    for _ in 0..<42 { // 0.35s press at 120 Hz
        _ = m.step(dt: 1.0 / 120.0, allowLens: true)
        let s = m.restingOpacity + m.lensOpacity
        maxErr = max(maxErr, abs(s - 1.0))
        minSum = min(minSum, s)
    }
    expect(maxErr < 1e-9 && minSum > 0.999999,
           "far-segment press maintains continuous restingOpacity+lensOpacity==1 (maxErr=\(maxErr))")

    // Fast 30ms click release + mid-flight re-press interruption.
    var fast = GGSegmentedLensModel()
    fast.beginPress(from: seg0, target: segFar, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    for _ in 0..<4 {
        _ = fast.step(dt: 1.0 / 120.0, allowLens: true)
        maxErr = max(maxErr, abs(fast.restingOpacity + fast.lensOpacity - 1.0))
    }
    fast.endPress(target: segFar)
    for _ in 0..<10 {
        _ = fast.step(dt: 1.0 / 120.0, allowLens: true)
        maxErr = max(maxErr, abs(fast.restingOpacity + fast.lensOpacity - 1.0))
    }
    fast.beginPress(from: segFar, target: seg0, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    for _ in 0..<60 {
        _ = fast.step(dt: 1.0 / 120.0, allowLens: true)
        maxErr = max(maxErr, abs(fast.restingOpacity + fast.lensOpacity - 1.0))
    }
    expect(maxErr < 1e-9, "fast 30ms release and mid-flight re-press preserve restingOpacity+lensOpacity==1 (maxErr=\(maxErr))")
}

// Regression (P1-1): analytic substep sampling on a 110ms stall matches continuous 60fps GGSegmentFlex
// (no double-stepping and no constant-position impulse collapse).
do {
    let segFar = CGRect(x: 309, y: 4, width: 72, height: 28)
    var ref = GGSegmentedLensModel()
    ref.beginPress(from: seg0, target: segFar, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    for _ in 0..<11 { _ = ref.step(dt: 1.0 / 60.0, allowLens: true) }

    var stalled = GGSegmentedLensModel()
    stalled.beginPress(from: seg0, target: segFar, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    for _ in 0..<2 { _ = stalled.step(dt: 1.0 / 60.0, allowLens: true) }
    guard let slide = GGActiveSlide.make(fromX: stalled.centerX.value, toX: stalled.targetCenterX, velocity: stalled.centerX.velocity,
                                         fromW: stalled.width.value, toW: stalled.targetWidth, widthVelocity: stalled.width.velocity, beginTime: 0),
          let lift = GGActiveLift.make(from: stalled.lift.value, to: 1.0, velocity: stalled.lift.velocity, beginTime: 0) else {
        expect(false, "active slide/lift created for stall substep test"); exit(1)
    }
    let stallDt = 0.11
    _ = stalled.step(dt: stallDt, allowLens: true, canSettle: false, stepSlide: false, stepLift: false) { m, elapsed in
        m.centerX.value = slide.toX + slide.offset(at: elapsed)
        m.centerX.velocity = slide.velocity(at: elapsed)
        m.width.value = slide.width(at: elapsed)
        m.width.velocity = slide.widthVelocity(at: elapsed)
        m.lift.value = lift.value(at: elapsed)
        m.lift.velocity = lift.velocity(at: elapsed)
    }
    for _ in 0..<3 { _ = stalled.step(dt: 1.0 / 60.0, allowLens: true) }
    let stalledDriftX = Double(stalled.liftedFrame.midX - stalled.restingFrame.midX)
    let refDriftX = Double(ref.liftedFrame.midX - ref.restingFrame.midX)
    expect(abs(stalled.scaleX - ref.scaleX) < 0.01 && abs(stalledDriftX - refDriftX) < 0.5,
           "analytic substep sampling across 110ms stall matches 60fps flex (scaleX \(stalled.scaleX) vs \(ref.scaleX), driftX \(stalledDriftX) vs \(refDriftX))")
}

// Regression (P1-2): un-clamped sub-pixel drag tremor (0.5pt) preserves centerX.velocity on release;
// clamped edge release zeroes velocity.
do {
    let segFar = CGRect(x: 309, y: 4, width: 72, height: 28)
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: segFar, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    _ = m.step(dt: 1.0 / 60.0, allowLens: true)
    let vBefore = m.centerX.velocity
    m.updateDrag(translation: 0.5)
    m.endPress(target: segFar)
    expect(vBefore > 100 && abs(m.centerX.velocity - vBefore) < 1e-6,
           "un-clamped sub-pixel drag release preserves centerX.velocity (\(m.centerX.velocity) vs \(vBefore))")

    var clamped = GGSegmentedLensModel()
    clamped.beginPress(from: seg0, target: segFar, cornerRadius: 14, trackMinX: 4, trackMaxX: 385)
    _ = clamped.step(dt: 1.0 / 60.0, allowLens: true)
    clamped.updateDrag(translation: -400)
    clamped.endPress(target: seg0)
    expect(clamped.centerX.velocity == 0,
           "clamped edge drag release zeroes centerX.velocity (got \(clamped.centerX.velocity))")
}

// Regression (P1-3): GGActiveSlide handles d0==0 with unequal widths (no NaN) and scaleXAnimation handles delta==0 with vw0!=0.
do {
    if let wOnly = GGActiveSlide.make(fromX: 100, toX: 100, velocity: 0, fromW: 47, toW: 71, widthVelocity: 0, beginTime: 0) {
        let scale = wOnly.scaleXAnimation(nativeWidth: 71)
        expect(wOnly.duration.isFinite && wOnly.duration > 0 && scale != nil,
               "GGActiveSlide.make(d0==0, dw!=0) produces finite duration (\(wOnly.duration)) and scaleXAnimation")
    } else {
        expect(false, "GGActiveSlide.make(d0==0, dw!=0) must return slide")
    }
    if let velOnly = GGActiveSlide.make(fromX: 100, toX: 100, velocity: 0, fromW: 71, toW: 71, widthVelocity: 120, beginTime: 0) {
        let scale = velOnly.scaleXAnimation(nativeWidth: 71)
        let iv = (scale?.initialVelocity).map(Double.init) ?? .nan
        expect(velOnly.duration.isFinite && velOnly.duration > 0 && scale != nil && iv.isFinite,
               "scaleXAnimation handles delta==0 with non-zero widthVelocity (dur=\(velOnly.duration), iv=\(iv))")
    } else {
        expect(false, "GGActiveSlide.make(d0==0, dw==0, vw0!=0) must return slide")
    }
}

print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
exit(bad == 0 ? 0 : 1)
