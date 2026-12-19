// Window-free production slider rendering. Run: island/tests/slider-icon.sh
import AppKit
import SwiftUI

@main struct SliderIconTests {
    @MainActor static func main() {
        var failures = 0
        var checks = 0
        func check(_ pass: Bool, _ name: String) {
            checks += 1
            if !pass { failures += 1 }
            print("\(pass ? "OK  " : "FAIL") \(name)")
        }
        func image<V: View>(_ view: V) -> NSBitmapImageRep? {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 4
            return renderer.cgImage.map(NSBitmapImageRep.init(cgImage:))
        }
        func bounds(_ bitmap: NSBitmapImageRep, direction: LayoutDirection) -> CGRect? {
            guard let cgImage = bitmap.cgImage else { return nil }
            let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            // Exclude only the track + inflated 16 pt thumb knob rectangle (x in track bounds, +-40 px around vertical
            // center at 4x scale), leaving the icon region intact in both LTR and RTL.
            let trackMinX = Int(floor((direction == .leftToRight ? SliderMetrics.leading : SliderMetrics.trailing) * 4)) - 4
            let trackMaxX = w - Int(floor((direction == .leftToRight ? SliderMetrics.trailing : SliderMetrics.leading) * 4)) + 4
            let midY = CGFloat(h) / 2
            var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
            for y in 0..<h {
                let inTrackY = abs(CGFloat(y) + 0.5 - midY) <= 40
                let rowOffset = y * w * 4
                for x in 0..<w {
                    if inTrackY && x >= trackMinX && x <= trackMaxX { continue }
                    let idx = rowOffset + x * 4
                    if rgba[idx] > 204 && rgba[idx + 1] > 204 && rgba[idx + 2] > 204 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
            guard minX <= maxX, minY <= maxY else { return nil }
            return CGRect(x: CGFloat(minX) / 4, y: CGFloat(minY) / 4,
                          width: CGFloat(maxX - minX + 1) / 4, height: CGFloat(maxY - minY + 1) / 4)
        }
        // Native 27.3: sun.min/max + fill, Alignment.center (0x2b1acf84c).
        // Volume uses leading + firstTextLineCenter (0x2b1ad131c..1324); the width-only
        // frame leaves vertical sizing intrinsic, then an outer frame centers vertically.
        let cases: [(LevelKind, Double, String)] = [
            (.displayBrightness, 0, "sun.min.fill"), (.displayBrightness, 0.125, "sun.min.fill"),
            (.displayBrightness, 0.332, "sun.min.fill"), (.displayBrightness, 0.333, "sun.max.fill"),
            (.displayBrightness, 0.5, "sun.max.fill"), (.displayBrightness, 0.75, "sun.max.fill"),
            (.displayBrightness, 1, "sun.max.fill"),
            (.volume, 0, "speaker.slash.fill"), (.volume, 0.125, "speaker.wave.1.fill"),
            (.volume, 0.5, "speaker.wave.2.fill"), (.volume, 1, "speaker.wave.3.fill")
        ]
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            for inflated in [false, true] {
                let size = inflated ? CGSize(width: 321, height: 93) : CGSize(width: 309, height: 79)
                let model = SliderModel(kind: .displayBrightness, value: 0.5)
                model.inflated = inflated
                for (kind, value, symbol) in cases + cases.reversed() {
                    // Reuse the observed production model, as Bootstrap does for level updates.
                    model.kind = kind
                    model.value = value
                    let label = "slider.icon.\(kind).\(value).\(inflated).\(direction)"
                    guard let actual = image(SliderView(model: model).frame(width: size.width, height: size.height)
                        .background(Color.black).environment(\.layoutDirection, direction)),
                          let reference = image(Image(systemName: symbol).font(.system(size: 27))
                            .foregroundStyle(.white)
                            .scaleEffect(inflated ? 1.1 : 1, anchor: .trailing)
                            .frame(width: 39, alignment: kind == .displayBrightness ? .center : .leading)
                            .frame(height: size.height)
                            .offset(y: kind == .displayBrightness ? -0.5 : 0)
                            .frame(width: size.width, height: size.height, alignment: .topLeading)
                            .offset(x: 16)
                            .background(Color.black).environment(\.layoutDirection, direction)),
                          let a = bounds(actual, direction: direction), let r = bounds(reference, direction: direction) else {
                        check(false, label + ".renderMissing")
                        continue
                    }
                    // 1/4 pt tolerance allows raster rounding and native's post-scale -0.5 offset.
                    check(abs(a.midX - r.midX) <= 0.25 && abs(a.midY - r.midY) <= 0.25,
                          label + ".nativeAnchor actual=\(a) native=\(r)")
                    if let folder = ProcessInfo.processInfo.environment["GG_SLIDER_EVIDENCE"] {
                        let file = "\(kind)-\(value)-\(inflated)-\(direction).png"
                        try? actual.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
                    }
                }
            }
        }
        print("Slider icon tests: \(checks - failures)/\(checks) passed")
        exit(failures == 0 ? 0 : 1)
    }
}
