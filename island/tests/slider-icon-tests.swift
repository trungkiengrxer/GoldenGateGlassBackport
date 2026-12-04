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
        func bounds(_ bitmap: NSBitmapImageRep) -> CGRect? {
            var xs: [Int] = [], ys: [Int] = []
            // Exclude the track's center strip, not the icon's whole leading region:
            // this also measures the glyph when SwiftUI mirrors its layout in RTL.
            for y in 0..<bitmap.pixelsHigh where abs(CGFloat(y) + 0.5 - CGFloat(bitmap.pixelsHigh) / 2) > 12 {
                for x in 0..<bitmap.pixelsWide {
                    if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       c.redComponent > 0.8, c.greenComponent > 0.8, c.blueComponent > 0.8 {
                        xs.append(x); ys.append(y)
                    }
                }
            }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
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
                          let a = bounds(actual), let r = bounds(reference) else {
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
