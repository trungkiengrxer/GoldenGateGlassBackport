// Unit tests for macOS 27.3 NSSegmentedControl sliding pill & liquidLens physics (Sources/SegmentedLens.swift).
// Compiled by tests/run-tests.sh with Spring.swift + SegmentedLens.swift (no SwiftUI).
import AppKit

let ggTrace = false
enum GGFlexDriver { static let synthetic = true }
func ggLog(_ s: String) {}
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
    expect(m.lift.value > 0.55 && m.lensOpacity > 0.75,
           "fast 30ms click still shows lifted glass lens mid-glide (lift \(m.lift.value), op \(m.lensOpacity))")
    expect(m.liftedFrame.minX >= 0 && m.liftedFrame.maxX <= 320,
           "lifted lens stays clamped inside track bounds [0..320] (frame \(m.liftedFrame))")
    let settledFast = stepModel(&m, for: 0.45)
    expect(settledFast && !m.active && m.lift.value == 0,
           "fast click settles cleanly within ~0.55s without stuck tail (settled=\(settledFast))")
}

print(bad == 0 ? "TOTAL: all passed" : "TOTAL: some failed")
exit(bad == 0 ? 0 : 1)
