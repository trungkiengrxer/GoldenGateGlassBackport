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
        func iconPixels(_ bitmap: NSBitmapImageRep, direction: LayoutDirection) -> (w: Int, h: Int, pts: [(Int, Int)])? {
            guard let cgImage = bitmap.cgImage else { return nil }
            let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            // Exclude only the track + inflated 18x14 pt capsule thumb knob rectangle (x in track bounds, +-40 px around vertical
            // center at 4x scale), leaving the icon region intact in both LTR and RTL.
            let trackMinX = Int(floor((direction == .leftToRight ? SliderMetrics.leading : SliderMetrics.trailing) * 4)) - 4
            let trackMaxX = w - Int(floor((direction == .leftToRight ? SliderMetrics.trailing : SliderMetrics.leading) * 4)) + 4
            let midY = CGFloat(h) / 2
            var pts: [(Int, Int)] = []
            for y in 0..<h {
                let inTrackY = abs(CGFloat(y) + 0.5 - midY) <= 40
                let rowOffset = y * w * 4
                for x in 0..<w {
                    if inTrackY && x >= trackMinX && x <= trackMaxX { continue }
                    let idx = rowOffset + x * 4
                    if rgba[idx] > 204 && rgba[idx + 1] > 204 && rgba[idx + 2] > 204 {
                        pts.append((x, y))
                    }
                }
            }
            return pts.isEmpty ? nil : (w, h, pts)
        }
        func bounds(_ bitmap: NSBitmapImageRep, direction: LayoutDirection) -> CGRect? {
            guard let px = iconPixels(bitmap, direction: direction) else { return nil }
            var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
            for (x, y) in px.pts {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
            return CGRect(x: CGFloat(minX) / 4, y: CGFloat(minY) / 4,
                          width: CGFloat(maxX - minX + 1) / 4, height: CGFloat(maxY - minY + 1) / 4)
        }
        /// Measure speaker cone leading edge (excluding diagonal slash tip of speaker.slash.fill) and clean un-slashed body edge.
        /// Note: the diagonal slash runs top-left to bottom-right, so the column 2 pt inside the leading edge has a clean
        /// flat bottom in LTR and a clean flat top in RTL.
        func speakerConeMetrics(_ bitmap: NSBitmapImageRep, direction: LayoutDirection) -> (leadingX: CGFloat, cleanY: CGFloat)? {
            guard let px = iconPixels(bitmap, direction: direction) else { return nil }
            let midY = CGFloat(px.h) / 2
            let midRowPts = px.pts.filter { abs(CGFloat($0.1) + 0.5 - midY) <= 20 }
            guard !midRowPts.isEmpty else { return nil }
            let leadingPx = direction == .leftToRight
                ? midRowPts.map(\.0).min()!
                : midRowPts.map(\.0).max()!
            let colOffset = direction == .leftToRight ? 8 : -8
            let sampleCol = leadingPx + colOffset
            let colYs = px.pts.filter { abs($0.0 - sampleCol) <= 2 }.map(\.1)
            guard let bodyTop = colYs.min(), let bodyBot = colYs.max() else { return nil }
            let cleanY = direction == .leftToRight ? CGFloat(bodyBot) / 4 : CGFloat(bodyTop) / 4
            return (leadingX: CGFloat(leadingPx) / 4, cleanY: cleanY)
        }
        check(SliderMetrics.iconSize == 26, "slider.icon.sizeMatches27.3CenterHUD26")
        // Native 27.3: sun.min/max + fill, Alignment.center (0x2b1acf84c), post-scale -0.5 offset (0x2b1ae9a5c).
        // Volume uses leading + fixed typographic baseline (0x2b1ad131c..1324) so speaker.slash.fill does not jump vertically.
        // Scale is applied after the fixed 39 pt frame so variable-width speaker glyphs keep a 0.00 pt leading edge.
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
                var speakerCones: [(symbol: String, leadingX: CGFloat, cleanY: CGFloat)] = []
                var sunCenters: [(symbol: String, midX: CGFloat, midY: CGFloat)] = []
                for (kind, value, symbol) in cases + cases.reversed() {
                    // Reuse the observed production model, as Bootstrap does for level updates.
                    model.kind = kind
                    model.value = value
                    let label = "slider.icon.\(kind).\(value).\(inflated).\(direction)"
                    let refGlyph: AnyView = kind == .volume
                        ? AnyView(Image(systemName: "speaker.wave.1.fill").font(.system(size: 26)).hidden()
                            .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                                Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.white)
                            })
                        : AnyView(Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.white))
                    guard let actual = image(SliderView(model: model).frame(width: size.width, height: size.height)
                        .background(Color.black).environment(\.layoutDirection, direction)),
                          let reference = image(refGlyph
                            .frame(width: 39, alignment: kind == .displayBrightness ? .center : .leading)
                            .scaleEffect(inflated ? 1.1 : 1, anchor: .trailing)
                            .frame(height: size.height)
                            .offset(y: kind == .displayBrightness ? -0.5 : 0)
                            .frame(width: size.width, height: size.height, alignment: .topLeading)
                            .offset(x: 16)
                            .background(Color.black).environment(\.layoutDirection, direction)),
                          let a = bounds(actual, direction: direction), let r = bounds(reference, direction: direction) else {
                        check(false, label + ".renderMissing")
                        continue
                    }
                    // 1/4 pt tolerance allows raster rounding.
                    check(abs(a.midX - r.midX) <= 0.25 && abs(a.midY - r.midY) <= 0.25,
                          label + ".nativeAnchor actual=\(a) native=\(r)")
                    if kind == .volume, let m = speakerConeMetrics(actual, direction: direction),
                       !speakerCones.contains(where: { $0.symbol == symbol }) {
                        speakerCones.append((symbol, m.leadingX, m.cleanY))
                    } else if kind == .displayBrightness,
                              !sunCenters.contains(where: { $0.symbol == symbol }) {
                        sunCenters.append((symbol, a.midX, a.midY))
                    }
                    if let folder = ProcessInfo.processInfo.environment["GG_SLIDER_EVIDENCE"] {
                        let file = "\(kind)-\(value)-\(inflated)-\(direction).png"
                        try? actual.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
                    }
                }
                if speakerCones.count == 4 {
                    let xs = speakerCones.map(\.leadingX)
                    let ys = speakerCones.map(\.cleanY)
                    let dx = xs.max()! - xs.min()!
                    let dy = ys.max()! - ys.min()!
                    check(dx <= 0.25, "slider.icon.speakerInvariantX.\(inflated).\(direction) maxDelta=\(dx) values=\(speakerCones.map { "\($0.symbol):\($0.leadingX)" })")
                    check(dy <= 0.25,
                          "slider.icon.speakerInvariantY.\(inflated).\(direction) maxDelta=\(dy) values=\(speakerCones.map { "\($0.symbol):\($0.cleanY)" })")
                } else {
                    check(false, "slider.icon.speakerInvariant.\(inflated).\(direction).missingCount=\(speakerCones.count)")
                }
                if sunCenters.count == 2 {
                    let dx = abs(sunCenters[0].midX - sunCenters[1].midX)
                    let dy = abs(sunCenters[0].midY - sunCenters[1].midY)
                    check(dx <= 0.25 && dy <= 0.25,
                          "slider.icon.sunInvariant.\(inflated).\(direction) dx=\(dx) dy=\(dy) values=\(sunCenters)")
                } else {
                    check(false, "slider.icon.sunInvariant.\(inflated).\(direction).missingCount=\(sunCenters.count)")
                }
            }
        }
        print("Slider icon tests: \(checks - failures)/\(checks) passed")
        exit(failures == 0 ? 0 : 1)
    }
}
