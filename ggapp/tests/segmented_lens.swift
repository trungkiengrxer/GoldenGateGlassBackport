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
    // Release retargets the 0.25/1 spring to zero, not to a second full lift.
    var expected = GGSpring(value: 0, velocity: 0)
    for _ in 0..<4 { expected.step(to: 1, response: 0.25, damping: 1, dt: 1.0 / 120) }
    for _ in 0..<12 { expected.step(to: 0, response: 0.25, damping: 1, dt: 1.0 / 120) }
    expect(abs(m.lift.value - expected.value) < 1e-9 && m.lift.value > 0 && m.lensOpacity == 1,
           "fast 30ms click still shows lifted glass lens mid-glide (lift \(m.lift.value), op \(m.lensOpacity))")
    expect(m.liftedFrame.minX >= 0 && m.liftedFrame.maxX <= 320,
           "lifted lens stays clamped inside track bounds [0..320] (frame \(m.liftedFrame))")
    let settledFast = stepModel(&m, for: 0.45)
    expect(settledFast && !m.active && m.lift.value == 0,
           "fast click settles cleanly within ~0.55s without stuck tail (settled=\(settledFast))")
}

// DesignLibrary 26C5047e: both presentation gates test progress > 0, not a fade threshold.
do {
    var m = GGSegmentedLensModel()
    m.beginPress(from: seg0, target: seg2, cornerRadius: 14)
    _ = m.step(dt: 1.0 / 240, allowLens: true)
    expect(m.lift.value > 0 && m.lensOpacity > 0 && m.restingOpacity == 0,
           "first positive lift presents glass without a duplicate fill")
    m.endPress(target: seg2)
    _ = stepModel(&m, for: 0.09)
    expect(m.lensOpacity > 0 && m.restingOpacity == 0, "quick release keeps a single moving face")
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
    expect(m.lift.value < released && m.lensOpacity == 1, "release lowers the lens while it is still sliding")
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

print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
exit(bad == 0 ? 0 : 1)
