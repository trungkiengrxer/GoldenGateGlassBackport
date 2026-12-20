// Window-free tests for the AirDrop compact views (island/Sources/AirDropViews.swift).
// Expected values are computed by hand from docs/RE-27-BEHAVIOR.md section 21 (27.3 AirDropUI and its
// airdrop-progress.ca package). Own executable (own @main) so it needs no hook in tests.swift.
import AppKit
import Darwin
import Foundation
import SwiftUI
import notify

private var failures = 0
private func ok(_ c: Bool, _ name: String) { print(c ? "OK   airdrop.\(name)" : "FAIL airdrop.\(name)"); if !c { failures += 1 } }
private func near(_ a: Double, _ b: Double, _ eps: Double = 0.001) -> Bool { abs(a - b) <= eps }

@main enum AirDropTests {
    static func main() {
        sizes()
        ring()
        count()
        colors()
        transfersBridge()
        receiveCorrelation()
        askRequest()
        MainActor.assumeIsolated { renders(); expanded(); animation(); askRequestViews() }
        exit(failures == 0 ? 0 : 1)
    }

    /// airdrop-progress.ca state transitions: CASpringAnimation mass 2, stiffness 300, damping 50 (main.caml).
    /// AirDropSystemApertureProgress wraps Button(action: cancel) ONLY when expanded == true (0x10009fe2c);
    /// compact trailing (expanded == false, 0x1000a0164) has no Button and clicking compact expands.
    @MainActor static func animation() {
        ok(M.stateSpring == .interpolatingSpring(mass: 2, stiffness: 300, damping: 50), "stateSpring")
        // To compact-done / zoom-done (main.caml): `saving` (#7) scale 1 -> 2.405 on a damping-20 spring; check (#6)
        // blur 37.5 -> 0, line 25.4 -> 29.1 (zoom 26), blue (0.04465, 0.6083, 1.002) -> 0.9726; stop button blur 0 -> 25.
        ok(M.checkSpring == .interpolatingSpring(mass: 2, stiffness: 300, damping: 20), "checkSpring")
        ok(near(M.checkStartScale, 1 / 2.405) && M.checkAnchor == UnitPoint(x: 75.672157287597 / 150, y: 75.299247741699 / 150),
           "checkScale")
        ok(near(M.checkBlurRatio, 37.5 * 0.175 * 2.405 / 3 / 50) && near(M.checkStartLineRatio, 25.4 * 0.175 * 2.405 / 3 / 50)
           && M.checkBlueRGB == (0.04465, 0.6083, 1.002), "checkStart")
        ok(near(M.stopBlurRatio, 25.0 / 3 / 50), "stopBlur")
        var tapped = 0
        let e = AirDropExpandedProgress(progress: half, subtitle: nil, onCancel: { tapped += 1 })
        e.onCancel?()
        ok(tapped == 1 && AirDropExpandedProgress(progress: half, subtitle: nil).onCancel == nil, "cancelHook")
        // Compact click NEVER cancels (even if user clicks the trailing ring): expands when unlocked, ignores when locked.
        ok(airDropClickAction(expanded: false, onExpandedRing: true, allowsExpansion: true, allowsCancel: true) == .expand,
           "compactClickExpands")
        ok(airDropClickAction(expanded: false, onExpandedRing: true, allowsExpansion: false, allowsCancel: true) == .none,
           "compactClickBlockedOnLock")
        // Expanded click: ring cancels when allowed; outside ring collapses.
        ok(airDropClickAction(expanded: true, onExpandedRing: true, allowsExpansion: true, allowsCancel: true) == .cancel,
           "expandedRingCancels")
        ok(airDropClickAction(expanded: true, onExpandedRing: true, allowsExpansion: true, allowsCancel: false) == .none,
           "expandedRingBlockedOnLock")
        ok(airDropClickAction(expanded: true, onExpandedRing: false, allowsExpansion: true, allowsCancel: true) == .collapse,
           "expandedOutsideCollapses")
        let r = ImageRenderer(content: AirDropCompactTrailing(progress: half).frame(height: 34))
        r.scale = 1
        ok(r.cgImage.map { $0.width == 24 && $0.height == 34 } ?? false, "compactTrailingSize")
    }

    typealias M = AirDropMetrics
    static let half = AirDropProgress(fraction: 0.5, itemCount: 1, isFinished: false)

    /// Leading 2 + 18 + 2 (0x1000899d4), trailing 2 + 20 + 2 (0x10008a3c4, 0x10008a590).
    static func sizes() {
        ok(M.compactLeadingSize(sensorHeight: 34) == CGSize(width: 22, height: 34), "leadingSize")
        ok(M.compactTrailingSize(sensorHeight: 34) == CGSize(width: 24, height: 34), "trailingSize")
        ok(M.iconSize == 18 && M.ringSize == 20 && M.padding == 2, "constants")
        // Private symbol on 26.6: imageWithPrivateSystemSymbolName (systemSymbolName returns nil).
        let sel = NSSelectorFromString("imageWithPrivateSystemSymbolName:")
        ok(NSImage.perform(sel, with: M.symbol)?.takeUnretainedValue() is NSImage, "privateSymbolExists")
    }

    /// strokeStart = 0.999 - max(fraction, 0.01) (0x1000395d8); root 50: diameter 43.8, line 15.6 * 0.366 = 5.71,
    /// compact-done line 10.6 * 0.366 = 3.88.
    static func ring() {
        ok(near(M.strokeStart(0.5), 0.499) && near(M.strokeStart(0), 0.989) && M.strokeStart(1) == 0, "strokeStart")
        ok(near(M.diameterRatio, 0.876) && near(M.lineRatio(done: false), 0.1142) && near(M.lineRatio(done: true), 0.0776),
           "ringRatios")
        // Check mark: first point (15.242, 26.069), last (33.847, 16.553) of 50, y down.
        ok(near(M.checkPoints.first!.x, 15.242 / 50) && near(M.checkPoints.last!.y, 16.553 / 50) && M.checkPoints.count == 6,
           "checkPoints")
        ok(near(M.checkLineRatio, 4.0825 / 50), "checkLine")
        // currentMicaState 0x1000a128c: compact-done when fractionCompleted >= 1 (0x1000a1448), not on a finished flag.
        ok(M.isDone(AirDropProgress(fraction: 1, itemCount: 1, isFinished: false))
           && !M.isDone(AirDropProgress(fraction: 0.99, itemCount: 1, isFinished: false)), "doneAtFullFraction")
        // The count overlay (0x1000a035c) has no state check: it stays over the compact-done check mark.
        ok(M.showsCount(AirDropProgress(fraction: 1, itemCount: 3, isFinished: true)), "countKeptWhenDone")
    }

    /// Count overlay when itemCount >= 2 (0x1000a035c), frame 0.6 s (0x1000a0528).
    static func count() {
        ok(!M.showsCount(half) && M.showsCount(AirDropProgress(fraction: 0.5, itemCount: 2, isFinished: false)), "showsCount")
        ok(M.countText(12) == "12", "countText")
        ok(M.countFrame == 12, "countFrame")
    }

    static func colors() {
        ok(M.iconRGB == (0.043, 0.608, 1.0), "iconColor")
        ok(M.trackRGB == (-0.07883, 0.1984, 0.433), "trackColor")
        ok(M.fillRGB(done: false) == (0.04583, 0.6083, 1.002) && M.fillRGB(done: true) == (1, 1, 1), "fillColor")
        ok(M.checkWhite == 0.9726, "checkColor")
    }

    @MainActor static func renders() {
        func image<V: View>(_ v: V, scale: CGFloat = 1) -> CGImage? {
            let r = ImageRenderer(content: v)
            r.scale = scale
            return r.cgImage
        }
        func size(_ i: CGImage?) -> String { i.map { "\($0.width)x\($0.height)" } ?? "nil" }
        let lead = image(AirDropCompactLeading().frame(height: 34))
        ok(size(lead) == "22x34", "renders.leading (\(size(lead)))")
        // Minimal = the compactLeading closure (0x10008df5c -> 0x100089994): icon 18 + padding 2, no ring, no session
        // input, so primary and adjunct draw the same 22 x H.
        let minimal = image(AirDropMinimal().frame(height: 34))
        ok(size(minimal) == "22x34" && M.minimalSize(sensorHeight: 34) == CGSize(width: 22, height: 34)
           && M.minimalSize(sensorHeight: 34).width <= 45, "renders.minimal (\(size(minimal)))")
        ok(minimal?.dataProvider?.data == lead?.dataProvider?.data && minimal != nil, "renders.minimalIsLeadingIcon")
        let trail = image(AirDropCompactTrailing(progress: half).frame(height: 34))
        ok(size(trail) == "24x34", "renders.trailing (\(size(trail)))")
        let many = image(AirDropCompactTrailing(progress: AirDropProgress(fraction: 0.3, itemCount: 3, isFinished: false)).frame(height: 34))
        ok(size(many) == "24x34", "renders.trailingCount (\(size(many)))")

        // Fill grows clockwise from 12 o'clock [I]: at 25 % the ring is blue at 1:30 and track-coloured at 9 o'clock.
        func pixel(_ i: CGImage, _ x: Int, _ y: Int) -> (Double, Double, Double, Double)? {
            // colorAt uses a top-left origin.
            guard let c = NSBitmapImageRep(cgImage: i).colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
            return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
        }
        let s = 10.0, r = 20 * M.diameterRatio / 2 * s, c = 10 * s   // ring alone, 20 pt at 10x: centre line radius
        func at(_ img: CGImage?, deg: Double) -> (Double, Double, Double, Double)? {
            img.flatMap { pixel($0, Int(c + r * sin(deg * .pi / 180)), Int(c - r * cos(deg * .pi / 180))) }
        }
        let quarter = image(AirDropRing(progress: AirDropProgress(fraction: 0.25, itemCount: 1, isFinished: false)), scale: s)
        let blue = at(quarter, deg: 45), track = at(quarter, deg: 270)
        ok(blue.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false, "ring.fillAt45 \(String(describing: blue))")
        ok(track.map { $0.2 > 0.3 && $0.2 < 0.6 && $0.1 < 0.35 } ?? false, "ring.trackAt270 \(String(describing: track))")
        let done = image(AirDropRing(progress: AirDropProgress(fraction: 1, itemCount: 1, isFinished: false)), scale: s)
        let white = at(done, deg: 200)
        ok(white.map { $0.0 > 0.9 && $0.1 > 0.9 && $0.2 > 0.9 } ?? false, "ring.doneWhite \(String(describing: white))")
    }

    /// Expanded rows (RE-27-BEHAVIOR 21.2.1 - 21.2.4): width 274 for a single in-flight or received transfer
    /// (0x1000891b8), ProgressView insets (11, 16, 11, 11) / minHeight 60 / ring 38, ReadyForOpen padding 16 / icon 32 x 27.
    @MainActor static func expanded() {
        ok(M.expandedWidth == 274, "expanded.width")
        ok(M.progressInsets == EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 11) && M.progressMinHeight == 60
           && M.expandedRingSize == 38 && M.progressSpacing == 8, "expanded.progressMetrics")
        // zoom: line 13.1, zoom-done 7.7, check 26 (x 0.175 x 2.405 / 3), stop 48 x 1.05 / 3 corner 13 x 1.05 / 3; over 50.
        ok(near(M.zoomLineRatio(done: false), 0.0959) && near(M.zoomLineRatio(done: true), 0.0564), "expanded.zoomLines")
        ok(near(M.zoomCheckLineRatio, 3.6475 / 50) && near(M.stopSideRatio, 16.8 / 50) && near(M.stopCornerRatio, 4.55 / 50),
           "expanded.zoomShapes")
        ok(M.readyPadding == 16 && M.readyOuterSpacing == 16 && M.readyIconSize == CGSize(width: 32, height: 27)
           && M.readySpacing == 12 && M.readyContentSpacing == 8 && M.readyButtonSpacing == 8
           && M.readyForOpenDuration == 7.0,
           "expanded.readyMetrics")
        ok(M.progressTitle == "AirDrop", "expanded.title")
        ok(M.openTitle(language: "en") == "Open" && M.openTitle(language: "vi") == "Mở", "expanded.openTitle")

        func image<V: View>(_ v: V, scale: CGFloat = 1) -> CGImage? {
            let r = ImageRenderer(content: v)
            r.scale = scale
            return r.cgImage
        }
        func pixel(_ i: CGImage?, _ x: Double, _ y: Double) -> (Double, Double, Double, Double)? {
            guard let i, let c = NSBitmapImageRep(cgImage: i).colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB) else { return nil }
            return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
        }
        func nonBlackPixels(_ i: CGImage?, in rect: CGRect, scale: CGFloat = 1) -> Int {
            guard let i else { return -1 }
            let rep = NSBitmapImageRep(cgImage: i)
            let x0 = max(0, Int(floor(rect.minX * scale))), x1 = min(i.width, Int(ceil(rect.maxX * scale)))
            let y0 = max(0, Int(floor(rect.minY * scale))), y1 = min(i.height, Int(ceil(rect.maxY * scale)))
            var count = 0
            for y in y0..<y1 {
                for x in x0..<x1 {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    if c.redComponent > 0.02 || c.greenComponent > 0.02 || c.blueComponent > 0.02 { count += 1 }
                }
            }
            return count
        }
        func size(_ i: CGImage?) -> CGSize? { i.map { CGSize(width: $0.width, height: $0.height) } }

        // Sizes: width 274, height from content; without obstruction height == 60, and with 59x34 camera obstruction
        // AirDropProgressView passes ObstructionClearingSubtitleTop (0x1000361d8) using CTLine glyph bounds
        // (0x100047b8c..0x100048fe0), so single-line subtitle already sits below y = 34 -> 274 x 60 (.shortPill, r = 30).
        let subFont = NSFont.preferredFont(forTextStyle: .subheadline)
        let subGlyphH = M.glyphTopOffset(text: "Receiving a photo", font: subFont)
        ok(subGlyphH.map { $0 > 6 && $0 < 11 } ?? false
           && M.glyphTopOffset(text: "", font: subFont) == nil
           && M.glyphTopOffset(text: "   ", font: subFont) == nil,
           "expanded.glyphTopOffset (\(String(describing: subGlyphH)))")
        let p = AirDropProgress(fraction: 0.25, itemCount: 1, isFinished: false)
        let notch = CGRect(x: -29.5, y: 0, width: 59, height: 34)
        let tallNotch = CGRect(x: -29.5, y: 0, width: 59, height: 50)
        let cameraInCard = CGRect(x: (274 - 59) / 2, y: 0, width: 59, height: 34)
        let ps = M.expandedProgressSize(progress: p, subtitle: "12 MB of 40 MB", obstruction: .zero)
        ok(ps == CGSize(width: 274, height: 60), "expanded.progressSize (\(ps))")
        let pr = size(image(AirDropExpandedProgress(progress: p, subtitle: "12 MB of 40 MB", obstruction: .zero)))
        ok(pr == CGSize(width: 274, height: ceil(ps.height)), "expanded.progressRenders (\(String(describing: pr)))")
        let psNotch = M.expandedProgressSize(progress: p, subtitle: "12 MB of 40 MB", obstruction: notch)
        let psPhotoNotch = M.expandedProgressSize(progress: p, subtitle: "Receiving a photo", obstruction: notch)
        let geom = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1)
        let notchExpanded = geom.expanded(content: psNotch, type: nil, preference: .liveActivity)
        ok(psNotch == CGSize(width: 274, height: 60) && psPhotoNotch == CGSize(width: 274, height: 60)
           && notchExpanded.type == .shortPill && notchExpanded.shape.cornerRadius == 30,
           "expanded.progressNotchShortPill60 (\(psNotch), \(psPhotoNotch), type=\(notchExpanded.type), r=\(notchExpanded.shape.cornerRadius))")
        let psTallNotch = M.expandedProgressSize(progress: p, subtitle: "12 MB of 40 MB", obstruction: tallNotch)
        ok(psTallNotch.width == 274 && psTallNotch.height > ps.height,
           "expanded.progressLowersForTallObstruction (\(ps.height) -> \(psTallNotch.height))")
        let progressNotchShot = image(AirDropExpandedProgress(progress: p, subtitle: "12 MB of 40 MB", obstruction: notch).background(Color.black))
        ok(nonBlackPixels(progressNotchShot, in: cameraInCard) == 0,
           "expanded.progressClearsCamera (\(nonBlackPixels(progressNotchShot, in: cameraInCard)))")

        let rs = M.expandedReadyForOpenSize(title: "Received photo.jpg", subtitle: "From Kien")
        ok(rs.width == 274 && rs.height >= 16 + 27 + 8 + 16 + 16, "expanded.readySize (\(rs))")
        let rr = size(image(AirDropExpandedReadyForOpen(title: "Received photo.jpg", subtitle: "From Kien", onOpen: {})))
        ok(rr == CGSize(width: 274, height: ceil(rs.height)), "expanded.readyRenders (\(String(describing: rr)))")
        let readyShot = image(AirDropExpandedReadyForOpen(title: "Received photo.jpg", subtitle: "From Kien", onOpen: {}).background(Color.black))
        ok(nonBlackPixels(readyShot, in: cameraInCard) == 0,
           "expanded.readyClearsCamera (\(nonBlackPixels(readyShot, in: cameraInCard)))")

        // Title: environment(\.lineLimit, 1) + truncationMode(.tail) (21.2.3), so a long received name stays on one line
        // and the card keeps the one-line height.
        let short = M.expandedReadyForOpenSize(title: "Received", subtitle: "From Unknown")
        let long = M.expandedReadyForOpenSize(title: "Received GG 2.MOV", subtitle: "From Unknown")
        let longer = M.expandedReadyForOpenSize(title: "Received " + String(repeating: "Holiday video ", count: 6), subtitle: "From Unknown")
        ok(long.height == short.height && longer.height == short.height,
           "expanded.readyTitleOneLine (\(short.height), \(long.height), \(longer.height))")
        // The ReadyForOpen subtitle (.sender) has no line limit: it wraps.
        let wrap = M.expandedReadyForOpenSize(title: "Received", subtitle: "From " + String(repeating: "Somebody ", count: 8))
        ok(wrap.height > short.height, "expanded.readySubtitleWraps (\(wrap.height))")
        // ProgressView subtitle: LineConfiguration lineLimit 2 (21.2.3); title one line.
        let one = M.expandedProgressSize(progress: p, subtitle: "12 MB", obstruction: .zero)
        let two = M.expandedProgressSize(progress: p, subtitle: String(repeating: "12 MB of 40 MB ", count: 4), obstruction: .zero)
        let many = M.expandedProgressSize(progress: p, subtitle: String(repeating: "12 MB of 40 MB ", count: 12), obstruction: .zero)
        ok(two.height > one.height && many.height == two.height, "expanded.progressSubtitleTwoLines (\(one.height), \(two.height), \(many.height))")

        // Open button in 27.3 Jindo ReadyForOpen: full-width (.fillingFullSize via ViewThatFits) at the bottom of the
        // VStack(leading, 16).padding(16), spanning x: 16..258 and touching y = rs.height - 16.
        let b = M.openButtonFrame(in: rs)
        ok(near(b.minX, 16) && near(b.maxX, 274 - 16) && near(b.maxY, rs.height - 16) && near(b.height, M.openButtonSize().height),
           "expanded.openButtonFrame (\(b))")
        let readyBtnPx = readyShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(b.minX + 12), y: Int(b.midY)) }
            .map { (Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent), Double($0.alphaComponent)) }
        ok(readyBtnPx.map { near($0.0, 0.302, 0.03) && near($0.2, 0.302, 0.03) && $0.3 > 0.99 } ?? false,
           "expanded.openButtonFrameHitsCapsule \(String(describing: readyBtnPx))")

        // AirDropUIButtonStyle(.jindoDefault, .hugging), RE-27-BEHAVIOR 21.2.5: body font, padding (10, 16, 10, 16),
        // lineLimit 1, minimumScaleFactor 0.7, Capsule sRGB gray 0.302, white label, pressed opacity 0.8.
        ok(M.openButtonInsets == EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16) && M.openButtonMinScale == 0.7
           && M.openButtonGray == 0.302 && M.openButtonPressedOpacity == 0.8, "expanded.openButtonStyle")
        let body = NSFont.preferredFont(forTextStyle: .body)
        ok(M.openButtonFont.pointSize == body.pointSize && M.openButtonFont.fontName == body.fontName, "expanded.openButtonFont")
        let tw = ceil(("Open" as NSString).size(withAttributes: [.font: body]).width)
        let os = M.openButtonSize(language: "en")
        ok(os.width == tw + 32 && os.height >= 20 + body.pointSize, "expanded.openButtonSize (\(os))")
        // Natural hugging size at 1x matches openButtonSize; fillingFullSize spans the proposed width.
        let fit = NSHostingView(rootView: AirDropOpenButton(title: "Open", action: {})).fittingSize
        ok(fit == os, "expanded.openButtonRenders (\(fit))")
        let bs = 4.0
        let bshot = image(AirDropOpenButton(title: "Open", action: {}), scale: bs)
        // Top centre of the capsule (sRGB gray 0.302 = byte 77); the label sits in the vertical middle. The image is
        // already sRGB, so read the raw components (usingColorSpace(.sRGB) on calibrated RGB shifts 0.302 to 0.375).
        let fillPx = bshot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(os.width / 2 * bs), y: Int(2 * bs)) }
            .map { (Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent), Double($0.alphaComponent)) }
        ok(fillPx.map { near($0.0, 0.302, 0.02) && near($0.2, 0.302, 0.02) && $0.3 > 0.99 } ?? false,
           "expanded.openButtonFill \(String(describing: fillPx))")

        // Ring 38 at the right: blue fill at 1:30 for 25 %, blue stop square in the centre; zoom-done is white.
        let s = 4.0, cx = (274 - 11 - 19) * s, cy = ps.height / 2 * s, rad = 19 * M.diameterRatio * s
        let shot = image(AirDropExpandedProgress(progress: p, subtitle: "12 MB of 40 MB", obstruction: .zero).background(Color.black), scale: s)
        let fill = pixel(shot, cx + rad * sin(.pi / 4), cy - rad * cos(.pi / 4)), stop = pixel(shot, cx, cy)
        ok(fill.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false, "expanded.ringFill \(String(describing: fill))")
        ok(stop.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false, "expanded.stopSquare \(String(describing: stop))")
        let done = AirDropProgress(fraction: 1, itemCount: 1, isFinished: true)
        let dh = M.expandedProgressSize(progress: done, subtitle: nil, obstruction: .zero).height
        let dshot = image(AirDropExpandedProgress(progress: done, subtitle: nil, obstruction: .zero).background(Color.black), scale: s)
        let white = pixel(dshot, cx - rad, dh / 2 * s)
        ok(white.map { $0.0 > 0.9 && $0.1 > 0.9 && $0.2 > 0.9 } ?? false, "expanded.zoomDoneWhite \(String(describing: white))")

        // Cancel hit rect (only expanded wraps Button(action: cancel), 0x10009fe2c).
        let er = M.expandedRingFrame(in: ps)
        ok(er == CGRect(x: 274 - 11 - 38, y: (ps.height - 38) / 2, width: 38, height: 38), "expanded.ringFrame (\(er))")
        let mid = pixel(shot, er.midX * s, er.midY * s)
        ok(mid.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false, "expanded.ringFrameOnStop \(String(describing: mid))")
        // Expanded ring hit rect stays centered at standard 34 pt notch (shift = 0) and tracks deeper obstruction shifts.
        let erNotch = M.expandedRingFrame(in: psNotch, contentHeight: ps.height)
        ok(erNotch == er, "expanded.ringFrameUnshiftedAt34ptNotch (\(er.minY) -> \(erNotch.minY))")
        let notchShot4x = image(AirDropExpandedProgress(progress: p, subtitle: "12 MB of 40 MB", obstruction: notch).background(Color.black), scale: s)
        let notchMid = pixel(notchShot4x, erNotch.midX * s, erNotch.midY * s)
        ok(notchMid.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false, "expanded.ringFrameNotchOnStop \(String(describing: notchMid))")
        let erTall = M.expandedRingFrame(in: psTallNotch, contentHeight: ps.height)
        ok(erTall.minY > er.minY, "expanded.ringFrameTracksTallObstruction (\(er.minY) -> \(erTall.minY))")
        let tallShot4x = image(AirDropExpandedProgress(progress: p, subtitle: "12 MB of 40 MB", obstruction: tallNotch).background(Color.black), scale: s)
        let tallMid = pixel(tallShot4x, erTall.midX * s, erTall.midY * s)
        ok(tallMid.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false, "expanded.ringFrameTallNotchOnStop \(String(describing: tallMid))")

        // Sender resolution priority and ReadyForOpen Show in Finder + Open dual buttons.
        ok(airDropSenderName(composite: "Alice", computer: "Alice Mac", first: "Al") == "Alice", "senderPriorityComposite")
        ok(airDropSenderName(composite: "  ", computer: "Alice Mac", first: "Al") == "Alice Mac", "senderFallbackComputer")
        ok(airDropSenderName(composite: nil, computer: nil, first: "Alice") == "Alice", "senderFallbackFirst")
        ok(airDropSenderName(composite: nil, computer: " ", first: nil) == nil, "senderEmptyIsNil")
        ok(airDropReadyText(fileName: "a.png", sender: "Minh", language: "vi") == ("Đã nhận “a.png”", "Từ Minh"), "readyTextWithSenderVi")

        ok(M.showInFinderTitle(language: "en") == "Show in Finder"
           && M.showInFinderTitle(language: "vi") == "Hiển thị trong Finder", "showInFinderTitles")
        let dualSize = M.expandedReadyForOpenSize(title: "Received photo.jpg", subtitle: "From Kien", hasShowInFinder: true)
        let dualFrames = M.readyButtonFrames(in: dualSize, hasShowInFinder: true)
        let dualShot = image(AirDropExpandedReadyForOpen(title: "Received photo.jpg", subtitle: "From Kien",
                                                         onShowInFinder: {}, onOpen: {}).background(Color.black))
        ok(nonBlackPixels(dualShot, in: cameraInCard) == 0, "expanded.dualClearsCamera")
        if let sf = dualFrames.showInFinder {
            ok(near(sf.minX, 16) && near(dualFrames.open.maxX, 274 - 16)
               && near(sf.maxX + M.readyButtonSpacing, dualFrames.open.minX)
               && sf.width > dualFrames.open.width && near(sf.maxY, dualSize.height - 16),
               "expanded.dualButtonGeometry (\(sf), \(dualFrames.open))")
            let pxSF = dualShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(sf.minX + 12), y: Int(sf.midY)) }
                .map { (Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent), Double($0.alphaComponent)) }
            let pxOpen = dualShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(dualFrames.open.minX + 12), y: Int(dualFrames.open.midY)) }
                .map { (Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent), Double($0.alphaComponent)) }
            ok(pxSF.map { near($0.0, 0.302, 0.03) && near($0.2, 0.302, 0.03) && $0.3 > 0.99 } ?? false,
               "expanded.dualShowInFinderCapsule \(String(describing: pxSF))")
            ok(pxOpen.map { near($0.0, 0.302, 0.03) && near($0.2, 0.302, 0.03) && $0.3 > 0.99 } ?? false,
               "expanded.dualOpenCapsule \(String(describing: pxOpen))")
        } else {
            ok(false, "expanded.dualShowInFinderRectMissing")
        }

        // Task 1: AirDropCancelledFailedView (width 234, minHeight 60, padding (11, 16, 11, 16), clears TitleTop via CTLine glyph height).
        ok(M.cancelledFailedWidth == 234 && M.cancelledFailedDuration == 2.5
           && M.cancelledFailedInsets == EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16), "cancelledFailed.metrics")
        ok(M.terminalTitle(.cancelled, language: "en") == "Cancelled"
           && M.terminalTitle(.failed, language: "en") == "Failed"
           && M.terminalTitle(.declined, language: "en") == "Declined"
           && M.terminalTitle(.cancelled, language: "vi") == "Đã hủy"
           && M.terminalTitle(.failed, language: "vi") == "Thất bại"
           && M.terminalTitle(.declined, language: "vi") == "Đã từ chối",
           "cancelledFailed.titles")
        let cfSize = M.cancelledFailedSize(terminalState: .failed, obstruction: .zero, language: "en")
        ok(cfSize == CGSize(width: 234, height: 60), "cancelledFailed.size (\(cfSize))")
        let cfNotch = M.cancelledFailedSize(terminalState: .cancelled, obstruction: notch, language: "en")
        // Clears TitleTop using CTLine glyph height (~9.2 pt, shift ~17 pt -> ~77 pt), strictly less than old 14 pt clearance (82 pt).
        ok(cfNotch.width == 234 && cfNotch.height > cfSize.height && cfNotch.height < 80,
           "cancelledFailed.lowersForObstructionTitleTop (\(cfSize.height) -> \(cfNotch.height))")
        let cfCameraInCard = CGRect(x: (234 - 59) / 2, y: 0, width: 59, height: 34)
        let cfShot = image(AirDropCancelledFailedView(terminalState: .declined, obstruction: notch, language: "en").background(Color.black))
        ok(nonBlackPixels(cfShot, in: cfCameraInCard) == 0, "cancelledFailed.clearsCamera")

        // Task 2: ReadyForOpen 70x70 preview thumbnail (corner radius 11 pt, rendered when unlocked and non-nil, hidden when locked).
        ok(M.readyPreviewSize == 70 && M.readyPreviewCornerRadius == 11, "readyPreview.metric")
        let redThumb = NSImage(size: NSSize(width: 70, height: 70), flipped: false) { rect in
            NSColor(srgbRed: 1, green: 0.1, blue: 0.1, alpha: 1).setFill()
            rect.fill()
            return true
        }
        let thumbSize = M.expandedReadyForOpenSize(title: "Received photo.jpg", subtitle: "From Kien",
                                                   hasShowInFinder: true, previewImage: redThumb, isLocked: false)
        let thumbShot = image(AirDropReadyView(title: "Received photo.jpg", subtitle: "From Kien",
                                               previewImage: redThumb, isLocked: false,
                                               onShowInFinder: {}, onOpen: {}).background(Color.black))
        let thumbPx = pixel(thumbShot, 274 - 16 - 35, 16 + 35)
        ok(thumbSize.width == 274 && (thumbPx.map { $0.0 > 0.8 && $0.1 < 0.3 && $0.2 < 0.3 } ?? false),
           "readyPreview.rendersTrailing70x70 \(String(describing: thumbPx))")
        ok(nonBlackPixels(thumbShot, in: cameraInCard) == 0, "readyPreview.clearsCamera")
        let lockedThumbShot = image(AirDropReadyView(title: "Received photo.jpg", subtitle: "From Kien",
                                                     previewImage: redThumb, isLocked: true,
                                                     onShowInFinder: {}, onOpen: {}).background(Color.black))
        let lockedPx = pixel(lockedThumbShot, 274 - 16 - 35, 16 + 35)
        ok(lockedPx.map { $0.0 < 0.2 } ?? true, "readyPreview.hiddenWhenLocked \(String(describing: lockedPx))")

        // Task 3: ReadyForOpen .hugging fallback & asymmetric localized button hit-test rects (VI + long labels).
        let viSize = M.expandedReadyForOpenSize(title: "Đã nhận ảnh.jpg", subtitle: "Từ Kiên",
                                                hasShowInFinder: true, language: "vi")
        let viFrames = M.readyButtonFrames(in: viSize, hasShowInFinder: true, language: "vi", isRTL: false)
        let viShot = image(AirDropReadyView(title: "Đã nhận ảnh.jpg", subtitle: "Từ Kiên", language: "vi",
                                            onShowInFinder: {}, onOpen: {}).background(Color.black))
        if let viSF = viFrames.showInFinder {
            // Non-50/50 check: Show in Finder in Vietnamese is wider than half (234/2 = 117), so x=155 hits showInFinder.
            ok(viSF.width > 140 && viSF.contains(CGPoint(x: 155, y: viSF.midY)) && !viFrames.open.contains(CGPoint(x: 155, y: viSF.midY)),
               "readyButtons.viAsymmetricRects (\(viSF), \(viFrames.open))")
            let pxViSF = viShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(viSF.midX), y: Int(viSF.minY + 3)) }
            let pxViOpen = viShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(viFrames.open.midX), y: Int(viFrames.open.minY + 3)) }
            ok((pxViSF.map { near(Double($0.redComponent), 0.302, 0.04) } ?? false)
               && (pxViOpen.map { near(Double($0.redComponent), 0.302, 0.04) } ?? false),
               "readyButtons.viHitsCapsules")
        } else {
            ok(false, "readyButtons.viMissingShowInFinder")
        }
        let longShow = "Show in Finder Very Long Label Here"
        let hugSize = M.expandedReadyForOpenSize(title: "Received photo.jpg", subtitle: "From Kien",
                                                 hasShowInFinder: true, language: "en",
                                                 showInFinderTitle: longShow, openTitle: "Open")
        let hugFrames = M.readyButtonFrames(in: hugSize, hasShowInFinder: true, language: "en", isRTL: false,
                                            showInFinderTitle: longShow, openTitle: "Open")
        let hugShot = image(AirDropReadyView(title: "Received photo.jpg", subtitle: "From Kien", language: "en",
                                             showInFinderTitle: longShow, openTitle: "Open",
                                             onShowInFinder: {}, onOpen: {}).background(Color.black))
        if let hugSF = hugFrames.showInFinder {
            let pxHugSF = hugShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(hugSF.midX), y: Int(hugSF.minY + 3)) }
            let pxHugOpen = hugShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(hugFrames.open.midX), y: Int(hugFrames.open.minY + 3)) }
            ok(hugSF.width > hugFrames.open.width
               && (pxHugSF.map { near(Double($0.redComponent), 0.302, 0.04) } ?? false)
               && (pxHugOpen.map { near(Double($0.redComponent), 0.302, 0.04) } ?? false),
               "readyButtons.huggingFallbackHitsCapsules (\(hugSF), \(hugFrames.open))")
        } else {
            ok(false, "readyButtons.huggingMissingShowInFinder")
        }

        // Task 4: Multi-transfer stacked rows + per-row ring hit-test helper.
        let twoRows = AirDropState(
            fraction: 0.5, itemCount: 2, isFinished: false, direction: .receiving,
            peerName: "Alice", statusDescription: "5 MB of 10 MB",
            transfers: [
                AirDropTransferRow(id: "RX-1", direction: .receiving, fraction: 0.4, peerName: "Alice", statusDescription: "4 MB of 10 MB"),
                AirDropTransferRow(id: "TX-1", direction: .sending, fraction: 0.6, peerName: "Bob", statusDescription: "6 MB of 10 MB"),
            ]
        )
        let multiBase = M.expandedProgressSize(progress: twoRows, subtitle: nil, obstruction: .zero, language: "en")
        let multiNotch = M.expandedProgressSize(progress: twoRows, subtitle: nil, obstruction: notch, language: "en")
        let multiTallNotch = M.expandedProgressSize(progress: twoRows, subtitle: nil, obstruction: tallNotch, language: "en")
        ok(multiBase.width == 274 && multiBase.height >= 121 && multiNotch.height == multiBase.height && multiTallNotch.height > multiBase.height,
           "multiTransfer.stackedSize (\(multiBase), notch: \(multiNotch), tall: \(multiTallNotch))")
        let multiShot = image(AirDropExpandedProgress(progress: twoRows, subtitle: nil, obstruction: notch, language: "en").background(Color.black), scale: s)
        ok(nonBlackPixels(multiShot, in: cameraInCard, scale: s) == 0, "multiTransfer.clearsCamera")
        let ringRects = M.expandedRingFrames(in: multiNotch, rowCount: 2, contentHeight: multiBase.height, isRTL: false)
        ok(ringRects.count == 2
           && M.expandedRingIndex(at: CGPoint(x: ringRects[0].midX, y: ringRects[0].midY), in: multiNotch, rowCount: 2, contentHeight: multiBase.height, isRTL: false) == 0
           && M.expandedRingIndex(at: CGPoint(x: ringRects[1].midX, y: ringRects[1].midY), in: multiNotch, rowCount: 2, contentHeight: multiBase.height, isRTL: false) == 1
           && M.expandedRingIndex(at: CGPoint(x: 20, y: 20), in: multiNotch, rowCount: 2, contentHeight: multiBase.height, isRTL: false) == nil,
           "multiTransfer.ringIndexHitTest (\(ringRects))")
        let r0Stop = pixel(multiShot, ringRects[0].midX * s, ringRects[0].midY * s)
        let r1Stop = pixel(multiShot, ringRects[1].midX * s, ringRects[1].midY * s)
        ok((r0Stop.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false)
           && (r1Stop.map { $0.2 > 0.8 && $0.0 < 0.3 } ?? false),
           "multiTransfer.ringRectsHitStopSquares (\(String(describing: r0Stop)), \(String(describing: r1Stop)))")

        // Task 5: compact-saving / zoom-saving / zoom-press states & AirDropInteractionModel visual feedback.
        let savingProg = AirDropState(fraction: 0.9, itemCount: 1, isFinished: false, isSaving: true)
        ok(M.ringState(for: half, expanded: false) == .compact
           && M.ringState(for: savingProg, expanded: false) == .compactSaving
           && M.ringState(for: done, expanded: false) == .compactDone
           && M.ringState(for: half, expanded: true, isPressed: false) == .zoom
           && M.ringState(for: half, expanded: true, isPressed: true) == .zoomPress
           && M.ringState(for: savingProg, expanded: true, isPressed: true) == .zoomSaving
           && M.ringState(for: done, expanded: true, isPressed: true) == .zoomDone,
           "ringState.allMicaStates")
        ok(near(M.zoomPressProgressScale, 2.186) && near(M.zoomPressProgressOpacity, 0.5)
           && near(M.zoomPressStopScale, 0.75) && near(M.zoomPressStopOpacity, 0.357),
           "ringState.zoomPressConstants")
        let savingShot = image(AirDropRing(progress: savingProg, size: 38, expanded: true).background(Color.black), scale: s)
        let savingCenter = pixel(savingShot, 19 * s, 19 * s)
        ok(savingCenter.map { $0.2 < 0.1 } ?? false, "ringState.zoomSavingHidesStopSquare \(String(describing: savingCenter))")
        let unpressedRingShot = image(AirDropExpandedProgress(progress: p, subtitle: "12 MB", obstruction: .zero,
                                                              interaction: AirDropInteractionModel()).background(Color.black), scale: s)
        let pressedRingShot = image(AirDropExpandedProgress(progress: p, subtitle: "12 MB", obstruction: .zero,
                                                            interaction: AirDropInteractionModel(pressedRingIndex: 0)).background(Color.black), scale: s)
        let unpressedStop = pixel(unpressedRingShot, er.midX * s, er.midY * s)
        let pressedStop = pixel(pressedRingShot, er.midX * s, er.midY * s)
        ok((unpressedStop?.2 ?? 0) > 0.8 && (pressedStop?.2 ?? 1) < 0.55 && (pressedStop?.2 ?? 0) > 0.2,
           "interaction.zoomPressDimsStopSquare (\(String(describing: unpressedStop)) -> \(String(describing: pressedStop)))")
        let pressedReadyModel = AirDropInteractionModel(pressedReadyButton: .open)
        let pressedReadyShot = image(AirDropReadyView(title: "Received photo.jpg", subtitle: "From Kien",
                                                      interaction: pressedReadyModel,
                                                      onShowInFinder: {}, onOpen: {}).background(Color.black))
        if let sf = dualFrames.showInFinder {
            let unpressedSF = pressedReadyShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(sf.minX + 12), y: Int(sf.midY)) }
            let pressedOpen = pressedReadyShot.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(dualFrames.open.minX + 12), y: Int(dualFrames.open.midY)) }
            ok((unpressedSF.map { near(Double($0.redComponent), 0.302, 0.03) } ?? false)
               && (pressedOpen.map { Double($0.redComponent) < Double(unpressedSF?.redComponent ?? 0) - 0.03 } ?? false),
               "interaction.readyButtonPressDimsOpen (\(String(describing: unpressedSF?.redComponent)) vs \(String(describing: pressedOpen?.redComponent)))")
        } else {
            ok(false, "interaction.readyButtonPressMissingRect")
        }
    }

    static func transfersBridge() {
        // Outgoing & incoming subtitles + statusDescription override.
        ok(airDropProgressSubtitle(direction: .sending, peerName: "Minh", statusDescription: nil, language: "en") == "To Minh",
           "subtitle.sendingEn")
        ok(airDropProgressSubtitle(direction: .sending, peerName: "Minh", statusDescription: nil, language: "vi") == "Đến Minh",
           "subtitle.sendingVi")
        ok(airDropProgressSubtitle(direction: .sending, peerName: "Minh", statusDescription: "12 MB of 40 MB", language: "en") == "12 MB of 40 MB",
           "subtitle.sendingStatusOverride")
        ok(airDropProgressSubtitle(direction: .sending, peerName: "Minh", statusDescription: "   ", language: "en") == "To Minh",
           "subtitle.sendingBlankStatusFallsBack")
        ok(airDropProgressSubtitle(direction: .receiving, peerName: "Minh", statusDescription: nil, language: "en") == "From Minh",
           "subtitle.receivingEn")
        ok(airDropProgressSubtitle(direction: .receiving, peerName: "Minh", statusDescription: nil, language: "vi") == "Từ Minh",
           "subtitle.receivingVi")
        ok(airDropProgressSubtitle(direction: .sending, peerName: nil, statusDescription: nil, language: "vi") == "Đến Không xác định",
           "subtitle.sendingUnknownVi")

        // ReadyForOpen gating: incoming finished only; outgoing finished NEVER triggers ReadyForOpen.
        ok(airDropShouldShowReadyForOpen(AirDropProgress(fraction: 1, itemCount: 1, isFinished: true, direction: .receiving)),
           "readyForOpen.incomingFinished")
        ok(!airDropShouldShowReadyForOpen(AirDropProgress(fraction: 0.5, itemCount: 1, isFinished: false, direction: .receiving)),
           "readyForOpen.incomingInFlightFalse")
        ok(!airDropShouldShowReadyForOpen(AirDropProgress(fraction: 1, itemCount: 1, isFinished: true, direction: .sending, peerName: "Minh")),
           "readyForOpen.outgoingFinishedFalse")
        ok(!airDropShouldShowReadyForOpen(AirDropProgress(fraction: 0.5, itemCount: 1, isFinished: false, direction: .sending, peerName: "Minh")),
           "readyForOpen.outgoingInFlightFalse")
        ok(M.sendCompletedDuration > 0 && M.sendCompletedDuration < M.readyForOpenDuration, "sendCompletedDuration")

        func snap(_ dict: [String: Any]) -> AirDropTransfersSnapshot? {
            guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
            return parseAirDropTransfersSnapshot(data)
        }

        // Empty snapshot parses cleanly.
        let emptySnap = snap(["receiveTransfers": [], "sendTransfers": []])
        ok(emptySnap == AirDropTransfersSnapshot(records: []), "wire.emptySnapshot")

        // Outgoing presenter filtering: .finderWindow and .exchange excluded; .airdropUI and .daemon included.
        let sendFilterSnap = snap([
            "receiveTransfers": [],
            "sendTransfers": [
                ["id": "11111111-1111-1111-1111-111111111111"],
                [
                    "id": ["id": "11111111-1111-1111-1111-111111111111"],
                    "presenter": ["finderWindow": ["id": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"]],
                    "receiverName": "Finder Target",
                    "sendRequest": ["type": ["files": [:]]],
                    "state": ["waitingForAskResponse": [:]],
                ],
                ["id": "22222222-2222-2222-2222-222222222222"],
                [
                    "id": ["id": "22222222-2222-2222-2222-222222222222"],
                    "presenter": ["airdropUI": [:]],
                    "receiverName": "Exchange Only",
                    "sendRequest": ["type": ["exchange": [:]]],
                    "state": ["waitingForAskResponse": [:]],
                ],
                ["id": "33333333-3333-3333-3333-333333333333"],
                [
                    "id": ["id": "33333333-3333-3333-3333-333333333333"],
                    "presenter": ["daemon": [:]],
                    "receiverName": "Minh’s iPhone",
                    "sendRequest": ["type": ["files": [:]]],
                    "state": [
                        "transferring": [
                            "endpointIdentifier": "ep1",
                            "progress": ["transferring": ["filesCopied": 0, "totalBytes": 1000, "bytesCopied": 400, "timeRemainingInSeconds": 2]],
                            "transferDescription": "400 B of 1 KB",
                        ]
                    ],
                ],
                ["id": "44444444-4444-4444-4444-444444444444"],
                [
                    "id": ["id": "44444444-4444-4444-4444-444444444444"],
                    "presenter": ["airdropUI": [:]],
                    "receiverName": "Lan’s iPad",
                    "sendRequest": ["type": ["files": [:]]],
                    "state": ["waitingForAskResponse": [:]],
                ],
            ],
        ])
        ok(sendFilterSnap?.records.count == 2
           && sendFilterSnap?.records[0].peerName == "Minh’s iPhone"
           && near(sendFilterSnap?.records[0].fraction ?? -1, 0.4)
           && sendFilterSnap?.records[0].statusDescription == "400 B of 1 KB"
           && sendFilterSnap?.records[1].peerName == "Lan’s iPad"
           && sendFilterSnap?.records[1].statusDescription == nil,
           "wire.sendPresenterFilteringAndProgress")

        // Stateful tracker: pre-existing terminal ignored on init; incoming transferring -> waitingForOpenResponse
        // fires ReadyForOpen ONCE with real sender & URL; subsequent completedSuccessfully does not duplicate.
        var tracker = AirDropSnapshotTracker()
        let initialOld = snap([
            "receiveTransfers": [
                ["id": "OLD-1"],
                [
                    "receiveID": "OLD-1",
                    "askRequest": ["senderCompositeName": "Old Sender"],
                    "state": ["completedSuccessfully": ["importedURLs": ["file:///tmp/old.jpg"]]],
                ],
            ],
            "sendTransfers": [],
        ])!
        let initOut = tracker.apply(initialOld)
        ok(!initOut.shouldEmit && initOut.progress == nil, "tracker.ignoresInitialTerminal")

        let rxActive = snap([
            "receiveTransfers": [
                ["id": "RX-1"],
                [
                    "receiveID": "RX-1",
                    "askRequest": ["senderCompositeName": "Minh Nguyen", "senderComputerName": "Minh’s iPhone"],
                    "fileInfo": ["placeholderURLs": ["file:///Users/test/Downloads/photo.heic"]],
                    "state": [
                        "transferring": [
                            "progress": ["transferring": ["filesCopied": 0, "totalBytes": 2000, "bytesCopied": 500, "timeRemainingInSeconds": 3]],
                            "transferDescription": "500 B of 2 KB",
                        ]
                    ],
                ],
            ],
            "sendTransfers": [],
        ])!
        let rxActiveOut = tracker.apply(rxActive)
        ok(rxActiveOut.shouldEmit
           && rxActiveOut.progress?.direction == .receiving
           && rxActiveOut.progress?.peerName == "Minh Nguyen"
           && rxActiveOut.progress?.statusDescription == "500 B of 2 KB"
           && near(rxActiveOut.progress?.fraction ?? -1, 0.25)
           && rxActiveOut.lastFile?.lastPathComponent == "photo.heic"
           && rxActiveOut.activeTransferIDs == ["RX-1"],
           "tracker.receiveTransferring")

        let rxOpen = snap([
            "receiveTransfers": [
                ["id": "RX-1"],
                [
                    "receiveID": "RX-1",
                    "askRequest": ["senderCompositeName": "Minh Nguyen"],
                    "state": ["waitingForOpenResponse": ["importedURLs": ["file:///Users/test/Downloads/photo.heic"]]],
                ],
            ],
            "sendTransfers": [],
        ])!
        let rxOpenOut = tracker.apply(rxOpen)
        ok(rxOpenOut.shouldEmit
           && rxOpenOut.emittedReceiveFinish
           && rxOpenOut.progress.map(airDropShouldShowReadyForOpen) == true
           && rxOpenOut.progress?.peerName == "Minh Nguyen"
           && rxOpenOut.progress?.receiveTransferIDs == ["RX-1"]
           && rxOpenOut.lastFile?.lastPathComponent == "photo.heic",
           "tracker.receiveReadyForOpenOnce")

        let rxCompleted = snap([
            "receiveTransfers": [
                ["id": "RX-1"],
                [
                    "receiveID": "RX-1",
                    "askRequest": ["senderCompositeName": "Minh Nguyen"],
                    "state": ["completedSuccessfully": ["importedURLs": ["file:///Users/test/Downloads/photo.heic"]]],
                ],
            ],
            "sendTransfers": [],
        ])!
        let rxCompletedOut = tracker.apply(rxCompleted)
        ok(!rxCompletedOut.shouldEmit, "tracker.receiveCompletedDoesNotRetriggerReady")

        // Cancelled / failed incoming clears cleanly without ReadyForOpen.
        let rx2Active = snap([
            "receiveTransfers": [
                ["id": "RX-2"],
                [
                    "receiveID": "RX-2",
                    "askRequest": ["senderComputerName": "iPhone"],
                    "state": ["autoAccepted": [:]],
                ],
            ],
            "sendTransfers": [],
        ])!
        _ = tracker.apply(rx2Active)
        let rx2Failed = snap([
            "receiveTransfers": [
                ["id": "RX-2"],
                [
                    "receiveID": "RX-2",
                    "askRequest": ["senderComputerName": "iPhone"],
                    "state": ["transferFailed": [:]],
                ],
            ],
            "sendTransfers": [],
        ])!
        let rx2FailedOut = tracker.apply(rx2Failed)
        ok(rx2FailedOut.shouldEmit
           && rx2FailedOut.progress?.terminalState == .failed
           && rx2FailedOut.progress?.isTerminalFailure == true
           && rx2FailedOut.progress.map(airDropShouldShowReadyForOpen) == false
           && rx2FailedOut.sawReceiveFailure,
           "tracker.receiveFailedRetainsTerminalWithoutReady")

        // Cancelled & declined terminal parsing.
        let rxCancelSnap = snap([
            "receiveTransfers": [
                ["id": "RX-C"],
                ["receiveID": "RX-C", "askRequest": ["senderCompositeName": "Alice"], "state": ["transferFailed": ["reason": "userCancelled"]]],
            ],
            "sendTransfers": [],
        ])!
        let rxDeclineSnap = snap([
            "receiveTransfers": [
                ["id": "RX-D"],
                ["receiveID": "RX-D", "askRequest": ["senderCompositeName": "Bob"], "state": ["declined": [:]]],
            ],
            "sendTransfers": [],
        ])!
        var termTracker = AirDropSnapshotTracker()
        _ = termTracker.apply(emptySnap!)
        let cancelOut = termTracker.apply(rxCancelSnap)
        let declineOut = termTracker.apply(rxDeclineSnap)
        ok(cancelOut.progress?.terminalState == .cancelled && declineOut.progress?.terminalState == .declined,
           "tracker.parsesCancelledAndDeclinedTerminalStates")

        // The last KVO delivery is queued, but XPC and removal can run on main first.
        let monitor = AirDropMonitor(observeSystem: false)!
        monitor.terminalRetentionDuration = 0.04
        var reports: [AirDropProgress?] = []
        monitor.onChange = { [weak monitor] value in
            reports.append(value)
            if value == nil { monitor?.clearSession() }
        }
        let proxy = Progress(totalUnitCount: 100)
        monitor.receive(rxActive)
        monitor.add(proxy)
        proxy.completedUnitCount = 100
        monitor.receive(rxOpen)
        monitor.remove(proxy)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        ok(reports.count == 2 && reports[1]?.receivedFile?.lastPathComponent == "photo.heic"
           && reports[1]?.previewImage != nil,
           "monitor.queuedProgressCannotEraseReadyAndPopulatesPreview")
        reports.removeAll()
        let failed = Progress(totalUnitCount: 100)
        monitor.receive(rx2Active)
        monitor.add(failed)
        failed.completedUnitCount = 50
        monitor.receive(rx2Failed)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        monitor.remove(failed)
        ok(reports.count == 2 && reports[1]?.terminalState == .failed,
           "monitor.retainsTerminalFailureAndBlocksProxyRevival")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        ok(reports.count == 3 && reports[2] == nil,
           "monitor.autoClearsTerminalFailureAfterRetention")
        reports.removeAll()
        let next = Progress(totalUnitCount: 100)
        monitor.add(next)
        next.completedUnitCount = 25
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        monitor.remove(next)
        ok(reports.contains { $0?.fraction == 0.25 } && reports.last.flatMap { $0 }?.isFinished == true,
           "monitor.nextProxyStillReportsProgressAndCompletion")
        reports.removeAll()
        let cancelledProxy = Progress(totalUnitCount: 100)
        monitor.add(cancelledProxy)
        cancelledProxy.cancel()
        monitor.remove(cancelledProxy)
        ok(reports.last.flatMap { $0 }?.terminalState == .cancelled, "monitor.cancelledProxyRetainsCancelled")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.07))
        ok(reports.last.flatMap { $0 } == nil, "monitor.cancelledProxyAutoClears")

        // Task 5: cancel-by-index API leaves concurrent transfers untouched while cancel() cancels all.
        let cancelMonitor = AirDropMonitor(observeSystem: false)!
        var cancelledIDs: [String] = []
        cancelMonitor.onCancelTransferID = { cancelledIDs.append($0) }
        let twoActiveSnap = snap([
            "receiveTransfers": [
                ["id": "RX-10"],
                ["receiveID": "RX-10", "askRequest": ["senderCompositeName": "Alice"],
                 "state": ["transferring": ["progress": ["transferring": ["totalBytes": 100, "bytesCopied": 50]]]]],
            ],
            "sendTransfers": [
                ["id": "TX-20"],
                ["id": ["id": "TX-20"], "presenter": ["daemon": [:]], "receiverName": "Bob",
                 "sendRequest": ["type": ["files": [:]]],
                 "state": ["transferring": ["progress": ["transferring": ["totalBytes": 100, "bytesCopied": 20]]]]],
            ],
        ])!
        cancelMonitor.receive(twoActiveSnap)
        let c1 = cancelMonitor.cancel(at: 1)
        let cOOB = cancelMonitor.cancel(at: 5)
        ok(c1 && !cOOB && cancelledIDs == ["TX-20"], "monitor.cancelAtIndexTargetsSingleRow (\(cancelledIDs))")
        cancelledIDs.removeAll()
        cancelMonitor.cancel()
        ok(cancelledIDs == ["RX-10", "TX-20"], "monitor.cancelAllStillCancelsEveryActiveTransfer (\(cancelledIDs))")

        // Real sharingd wire contract: Transfer.id.id (keyID / askRequest.id.id) != dict["receiveID"] (random UUID).
        // receiveTransferIDs (NotificationCenter correlation) and cancelTransfer must both use TransferIdentifier, never receiveID.
        let transferUUID = "550E8400-E29B-41D4-A716-446655440000"
        let separateReceiveUUID = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let keyVsReceiveActive = snap([
            "receiveTransfers": [
                ["id": transferUUID],
                [
                    "receiveID": separateReceiveUUID,
                    "askRequest": [
                        "id": ["id": transferUUID],
                        "senderCompositeName": "Minh Nguyen",
                    ],
                    "state": [
                        "transferring": [
                            "progress": ["transferring": ["totalBytes": 1000, "bytesCopied": 500]],
                        ]
                    ],
                ],
            ],
            "sendTransfers": [],
        ])!
        let keyVsReceiveOpen = snap([
            "receiveTransfers": [
                ["id": transferUUID],
                [
                    "receiveID": separateReceiveUUID,
                    "askRequest": [
                        "id": ["id": transferUUID],
                        "senderCompositeName": "Minh Nguyen",
                    ],
                    "state": ["waitingForOpenResponse": ["importedURLs": ["file:///Users/test/Downloads/photo.heic"]]],
                ],
            ],
            "sendTransfers": [],
        ])!
        var idMismatchTracker = AirDropSnapshotTracker()
        _ = idMismatchTracker.apply(emptySnap!)
        let idActiveOut = idMismatchTracker.apply(keyVsReceiveActive)
        let idOpenOut = idMismatchTracker.apply(keyVsReceiveOpen)
        ok(keyVsReceiveActive.records.first?.id == transferUUID
           && idActiveOut.activeTransferIDs == [transferUUID]
           && idActiveOut.progress?.receiveTransferIDs == [transferUUID]
           && idOpenOut.progress?.receiveTransferIDs == [transferUUID],
           "wire.receivePrefersKeyIDOverReceiveID")

        let idCancelMonitor = AirDropMonitor(observeSystem: false)!
        var idCancelled: [String] = []
        idCancelMonitor.onCancelTransferID = { idCancelled.append($0) }
        idCancelMonitor.receive(keyVsReceiveActive)
        _ = idCancelMonitor.cancel(at: 0)
        idCancelMonitor.cancel()
        ok(idCancelled == [transferUUID, transferUUID],
           "monitor.cancelTargetsTransferIDNotReceiveID (\(idCancelled))")

        // When keyID is nil or malformed/whitespace, fall through to askRequest["id"] before receiveID.
        let askTransferUUID = "A1B2C3D4-E5F6-4789-ABCD-0123456789AB"
        let askPlainUUID = "11111111-2222-3333-4444-555555555555"
        let otherReceiveUUID = "99999999-8888-7777-6666-555555555555"
        let blankKeyAskWrapped = snap([
            "receiveTransfers": [
                ["id": "   \t\n "],
                [
                    "receiveID": otherReceiveUUID,
                    "askRequest": [
                        "id": ["id": askTransferUUID],
                        "senderCompositeName": "Alice",
                    ],
                    "state": ["autoAccepted": [:]],
                ],
            ],
            "sendTransfers": [],
        ])!
        let blankKeyAskString = snap([
            "receiveTransfers": [
                "   ": [
                    "receiveID": otherReceiveUUID,
                    "askRequest": [
                        "id": askPlainUUID,
                        "senderCompositeName": "Bob",
                    ],
                    "state": ["autoAccepted": [:]],
                ],
            ],
            "sendTransfers": [],
        ])!
        let fallbackOnlyReceive = snap([
            "receiveTransfers": [
                ["id": "   "],
                [
                    "receiveID": otherReceiveUUID,
                    "askRequest": ["senderCompositeName": "Carol"],
                    "state": ["autoAccepted": [:]],
                ],
            ],
            "sendTransfers": [],
        ])!
        var askFallbackTracker = AirDropSnapshotTracker()
        _ = askFallbackTracker.apply(emptySnap!)
        let askWrappedOut = askFallbackTracker.apply(blankKeyAskWrapped)
        let askStringOut = askFallbackTracker.apply(blankKeyAskString)
        let receiveFallbackOut = askFallbackTracker.apply(fallbackOnlyReceive)
        let askCancelMonitor = AirDropMonitor(observeSystem: false)!
        var askCancelled: [String] = []
        askCancelMonitor.onCancelTransferID = { askCancelled.append($0) }
        askCancelMonitor.receive(blankKeyAskWrapped)
        _ = askCancelMonitor.cancel(at: 0)
        askCancelMonitor.receive(blankKeyAskString)
        askCancelMonitor.cancel()
        ok(blankKeyAskWrapped.records.first?.id == askTransferUUID
           && askWrappedOut.progress?.receiveTransferIDs == [askTransferUUID]
           && blankKeyAskString.records.first?.id == askPlainUUID
           && askStringOut.progress?.receiveTransferIDs == [askPlainUUID]
           && receiveFallbackOut.progress?.receiveTransferIDs == [otherReceiveUUID]
           && askCancelled == [askTransferUUID, askPlainUUID],
           "wire.blankKeyIDFallsThroughToAskRequestIDBeforeReceiveID (\(askCancelled))")

        // Task 5: importing / saving wire states map to isSaving == true.
        let savingSnap = snap([
            "receiveTransfers": [
                ["id": "RX-SAV"],
                ["receiveID": "RX-SAV", "askRequest": ["senderCompositeName": "Alice"], "state": ["importing": ["progress": 0.8]]],
            ],
            "sendTransfers": [],
        ])!
        var savingTracker = AirDropSnapshotTracker()
        _ = savingTracker.apply(emptySnap!)
        let savingOut = savingTracker.apply(savingSnap)
        ok(savingOut.progress?.isSaving == true && savingOut.progress?.transfers.first?.isSaving == true,
           "tracker.importingMapsToSavingState")

        // Task 2 & Task 6: previewImage from metadata/file + senderIsMe & multi-item copy.
        let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=")!
        let metaPreview = airDropPreviewImage(previewData: tinyPNG, receivedFile: nil)
        ok(metaPreview != nil && (metaPreview?.size.width ?? 0) > 0, "previewImage.fromMetadataBytes")

        // File thumbnail uses CGImageSourceCreateThumbnailAtIndex capped at 210 px max dimension and falls back on corrupt images.
        let tmpDir = FileManager.default.temporaryDirectory
        let largeURL = tmpDir.appendingPathComponent("gg-airdrop-large-\(UUID().uuidString).png")
        let corruptURL = tmpDir.appendingPathComponent("gg-airdrop-corrupt-\(UUID().uuidString).png")
        defer {
            try? FileManager.default.removeItem(at: largeURL)
            try? FileManager.default.removeItem(at: corruptURL)
        }
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let pngData = rep.representation(using: .png, properties: [:]) {
            try? pngData.write(to: largeURL)
            let thumb = airDropPreviewImage(previewData: nil, receivedFile: largeURL)
            ok(thumb != nil && max(thumb?.size.width ?? 0, thumb?.size.height ?? 0) <= 210
               && (thumb?.size.width ?? 0) == 210 && (thumb?.size.height ?? 0) < 210,
               "previewImage.fileThumbnailDownsampledMax210 (\(String(describing: thumb?.size)))")
        } else {
            ok(false, "previewImage.createTestPNG")
        }
        try? Data("not-a-png".utf8).write(to: corruptURL)
        let fallbackIcon = airDropPreviewImage(previewData: nil, receivedFile: corruptURL)
        ok(fallbackIcon != nil && (fallbackIcon?.size.width ?? 0) > 0, "previewImage.corruptFileFallsBackToIcon")
        let rxMetaSnap = snap([
            "receiveTransfers": [
                ["id": "RX-META"],
                [
                    "receiveID": "RX-META",
                    "askRequest": [
                        "senderCompositeName": "Kien",
                        "senderIsMe": true,
                        "previewImage": tinyPNG.base64EncodedString(),
                    ],
                    "state": [
                        "waitingForOpenResponse": [
                            "importedURLs": [
                                "file:///tmp/a.jpg",
                                "file:///tmp/b.jpg",
                                "file:///tmp/c.jpg",
                            ]
                        ]
                    ],
                ],
            ],
            "sendTransfers": [],
        ])!
        var metaTracker = AirDropSnapshotTracker()
        _ = metaTracker.apply(emptySnap!)
        let metaOut = metaTracker.apply(rxMetaSnap)
        ok(metaOut.progress?.senderIsMe == true
           && metaOut.progress?.receivedItemCount == 3
           && metaOut.progress?.previewImage != nil,
           "tracker.parsesSenderIsMeMultiItemAndPreview")
        ok(airDropReadyText(fileName: "Photo.heic", sender: "Kien", language: "en", senderIsMe: true).title == "Received “Photo.heic”",
           "copy.senderIsMeEn")
        ok(airDropReadyText(fileName: "Photo.heic", sender: "Alice", language: "en", senderIsMe: false).title == "Received “Photo.heic” from Alice",
           "copy.senderOtherEn")
        ok(airDropReadyText(fileName: "Photo.heic", sender: "Alice", language: "vi", senderIsMe: false).title == "Đã nhận “Photo.heic” từ Alice",
           "copy.senderOtherVi")
        ok(airDropReadyText(fileName: nil, sender: "Alice", language: "en", senderIsMe: false, itemCount: 3).title == "Received 3 Items from Alice"
           && airDropReadyText(fileName: nil, sender: "Kien", language: "en", senderIsMe: true, itemCount: 3).title == "Received 3 Items"
           && airDropReadyText(fileName: nil, sender: "Alice", language: "vi", senderIsMe: false, itemCount: 4).title == "Đã nhận 4 mục từ Alice",
           "copy.multiItemCount")
        ok(airDropReadyText(fileName: nil, sender: "Alice", language: "en", senderIsMe: false, itemsDescription: "a photo").title == "Received a photo from Alice",
           "copy.itemsDescription")
        if let metaProg = metaOut.progress {
            ok(airDropReadyText(for: metaProg, language: "en").title == "Received 3 Items", "copy.forStateSenderIsMeMulti")
        } else {
            ok(false, "copy.forStateMissing")
        }

        // Multi-session aggregation + outgoing completed (no ReadyForOpen).
        var sendTracker = AirDropSnapshotTracker()
        _ = sendTracker.apply(emptySnap!)
        let multiSnap = snap([
            "receiveTransfers": [
                ["id": "RX-M"],
                [
                    "receiveID": "RX-M",
                    "askRequest": ["senderCompositeName": "Alice"],
                    "state": ["transferring": ["progress": ["transferring": ["filesCopied": 0, "totalBytes": 100, "bytesCopied": 50, "timeRemainingInSeconds": 1]]]],
                ],
            ],
            "sendTransfers": [
                ["id": "TX-M"],
                [
                    "id": ["id": "TX-M"],
                    "presenter": ["daemon": [:]],
                    "receiverName": "Bob’s iPhone",
                    "sendRequest": ["type": ["files": [:]]],
                    "state": ["transferring": ["progress": ["transferring": ["filesCopied": 0, "totalBytes": 300, "bytesCopied": 150, "timeRemainingInSeconds": 2]]]],
                ],
            ],
        ])!
        let multiOut = sendTracker.apply(multiSnap)
        ok(multiOut.shouldEmit && multiOut.progress?.itemCount == 2 && near(multiOut.progress?.fraction ?? -1, 0.5),
           "tracker.multiSessionCountAndBytes")

        var inconsistent = multiSnap.records
        inconsistent[0].completedBytes = inconsistent[0].totalBytes * 2
        inconsistent[1].completedBytes = 0
        var aggregate = AirDropSnapshotTracker()
        _ = aggregate.apply(emptySnap!)
        let bounded = aggregate.apply(AirDropTransfersSnapshot(records: inconsistent))
        let expected = Double(inconsistent[0].totalBytes) / 400
        ok(near(bounded.progress?.fraction ?? -1, expected), "tracker.excessBytesCannotAdvanceOtherTransfer")
        ok(airDropProgress([(200, 100), (0, 300)])?.fraction == 0.25, "progress.excessBytesStayWithinOneFile")

        ok(airDropProgress([(.max, .max), (0, .max)])?.fraction == 0.5, "progress.totalBeyondInt64")
        ok(airDropProgress([(90, 0), (10, 100)])?.fraction == 0.1, "progress.unknownSizeDoesNotInflateOtherFile")

        let txDoneSnap = snap([
            "receiveTransfers": [],
            "sendTransfers": [
                ["id": "TX-M"],
                [
                    "id": ["id": "TX-M"],
                    "presenter": ["daemon": [:]],
                    "receiverName": "Bob’s iPhone",
                    "sendRequest": ["type": ["files": [:]]],
                    "state": ["completedSuccessfully": [:]],
                ],
            ],
        ])!
        var overlap = AirDropSnapshotTracker()
        _ = overlap.apply(rxActive)
        let concurrent = AirDropTransfersSnapshot(records: rxOpen.records + multiSnap.records.filter { $0.direction == .sending })
        let busy = overlap.apply(concurrent)
        ok(busy.activeTransferIDs == ["TX-M"], "tracker.keepsSendingDuringReceiveFinish")
        let deferred = overlap.apply(txDoneSnap)
        ok(deferred.emittedReceiveFinish && deferred.lastFile?.lastPathComponent == "photo.heic",
           "tracker.receiveFinishSurvivesOverlappingSendAndRecordRemoval")
        ok(!overlap.apply(txDoneSnap).emittedReceiveFinish, "tracker.deferredFinishIsDeliveredOnce")
        var failedWhileSending = AirDropSnapshotTracker()
        _ = failedWhileSending.apply(rx2Active)
        let failure = failedWhileSending.apply(.init(records: rx2Failed.records + multiSnap.records.filter { $0.direction == .sending }))
        ok(failure.sawReceiveFailure && failure.activeTransferIDs == ["TX-M"], "tracker.failureNotLostBehindActiveSend")

        var missingURL = rxOpen.records[0]
        missingURL.id = "RX-without-url"
        missingURL.completedURLs = []
        var parallel = AirDropSnapshotTracker()
        _ = parallel.apply(emptySnap!)
        let first = parallel.apply(.init(records: rxOpen.records + [missingURL]))
        let second = parallel.nextReceive()
        ok(first.progress?.receivedFile?.lastPathComponent == "photo.heic" && second?.isFinished == true
           && second?.receivedFile == nil && parallel.nextReceive() == nil,
           "tracker.simultaneousReceivesNeverShareFileActions")

        let txDoneOut = sendTracker.apply(txDoneSnap)
        ok(txDoneOut.shouldEmit
           && txDoneOut.progress?.direction == .sending
           && txDoneOut.progress?.isFinished == true
           && txDoneOut.progress.map(airDropShouldShowReadyForOpen) == false,
           "tracker.outgoingCompletedNoReadyForOpen")

        var subscription: AirDropTransfersXPCClient.Subscription? = .init()
        var deliveries: [String] = []
        subscription?.deliver { deliveries.append("obsolete") }
        subscription = .init()
        subscription?.deliver { deliveries.append("current") }
        withExtendedLifetime(subscription) { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)) }
        ok(deliveries == ["current"], "xpc.replacedSubscriptionCannotDeliverQueuedSnapshot")

        // Live host contract & XPC monitor smoke check on macOS 26.6.
        ok(AirDropTransfersXPCClient.compatibilityFailure() == nil, "xpc.hostCompatibility")
        let client = AirDropTransfersXPCClient()
        let sem = DispatchSemaphore(value: 0)
        var gotValidSnapshot = false
        client.onSnapshotData = { data in
            if parseAirDropTransfersSnapshot(data) != nil {
                gotValidSnapshot = true
            }
            sem.signal()
        }
        let started = client.start()
        if started {
            let deadline = Date().addingTimeInterval(3.0)
            while !gotValidSnapshot && Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
            _ = sem.wait(timeout: .now())
        }
        client.stop()
        ok(started && gotValidSnapshot, "xpc.liveTransfersMonitorSnapshot")
    }

    static func receiveCorrelation() {
        // Known deterministic FNV-1a 64-bit test vectors shared with ggapp/tests/notification-suppression-tests.m.
        let uuid1Upper = "550E8400-E29B-41D4-A716-446655440000"
        let uuid1Lower = "550e8400-e29b-41d4-a716-446655440000"
        let uuid1Padded = "  550e8400-e29b-41d4-a716-446655440000 \n"
        let uuid2 = "A1B2C3D4-E5F6-4789-ABCD-0123456789AB"
        let uuid3 = "11111111-2222-3333-4444-555555555555"

        let tag1 = AirDropReceiveCorrelation.tag(for: uuid1Upper)
        let tag2 = AirDropReceiveCorrelation.tag(for: uuid2)
        let tag3 = AirDropReceiveCorrelation.tag(for: uuid3)
        ok(tag1 == 0xe7749b474b09f528
           && tag2 == 0xe31240513502ae69
           && tag3 == 0x5ff56bf05c1d58f9,
           "corr.knownVectors (t1=\(String(tag1, radix: 16)), t2=\(String(tag2, radix: 16)), t3=\(String(tag3, radix: 16)))")
        ok(AirDropReceiveCorrelation.tag(for: uuid1Lower) == tag1
           && AirDropReceiveCorrelation.tag(for: uuid1Padded) == tag1,
           "corr.caseInsensitiveAndTrimmed")
        ok(AirDropReceiveCorrelation.tag(for: "") == 0
           && AirDropReceiveCorrelation.tag(for: "   \t\n ") == 0
           && tag1 != 0 && tag2 != 0 && tag1 != tag2,
           "corr.emptyZeroAndNonEmptyNonZero")

        // Mixed receive+send progress exposes only .receiving transfer IDs for rx correlation.
        let mixed = AirDropProgress(
            fraction: 0.5, itemCount: 2, isFinished: false, direction: .receiving,
            transfers: [
                AirDropTransferRow(id: uuid1Upper, direction: .receiving, fraction: 0.4),
                AirDropTransferRow(id: uuid2, direction: .sending, fraction: 0.6),
                AirDropTransferRow(id: uuid3, direction: .receiving, fraction: 0.5),
            ]
        )
        ok(mixed.receiveTransferIDs == [uuid1Upper, uuid3], "corr.receiveTransferIDsExcludesSend")

        // Isolated Darwin notification slot round-trip, deduplication, overflow, zero-IPC churn, and clear.
        let prefix = "test.gg.airdrop.rx.\(getpid())"
        let pid = getpid()
        func readState(_ suffix: String) -> UInt64 {
            var tok: Int32 = NOTIFY_TOKEN_INVALID
            _ = "\(prefix).\(suffix)".withCString { notify_register_check($0, &tok) }
            defer { if tok != NOTIFY_TOKEN_INVALID { notify_cancel(tok) } }
            var val: UInt64 = 0
            if tok != NOTIFY_TOKEN_INVALID { _ = notify_get_state(tok, &val) }
            return val
        }

        let w1 = AirDropReceiveCorrelation.publishPresented(transferIDs: [uuid1Lower, uuid1Upper, uuid2], pid: pid, prefix: prefix)
        let expectedMeta2 = AirDropReceiveCorrelation.encodeMeta(pid: pid, count: 2, overflow: false)
        ok(w1 > 0
           && readState("meta") == expectedMeta2
           && readState("0") == tag1
           && readState("1") == tag2
           && readState("2") == 0
           && readState("3") == 0,
           "corr.publishDeduplicatesAndWritesSlots")

        // Repeating identical publish produces zero notify_set_state calls (zero IPC churn).
        let wRepeat = AirDropReceiveCorrelation.publishPresented(transferIDs: [uuid1Upper, uuid2], pid: pid, prefix: prefix)
        ok(wRepeat == 0, "corr.repeatPublishZeroIPCChurn (writes=\(wRepeat))")

        // >4 concurrent receives set overflow bit and clear slots (fail open).
        let fiveIDs = [uuid1Upper, uuid2, uuid3, "22222222-2222-2222-2222-222222222222", "33333333-3333-3333-3333-333333333333"]
        _ = AirDropReceiveCorrelation.publishPresented(transferIDs: fiveIDs, pid: pid, prefix: prefix)
        let expectedOverflow = AirDropReceiveCorrelation.encodeMeta(pid: pid, count: 0, overflow: true)
        ok(readState("meta") == expectedOverflow
           && readState("0") == 0 && readState("1") == 0 && readState("2") == 0 && readState("3") == 0,
           "corr.overflowSetsBitAndClearsSlots")

        // Empty list with alive pid explicitly publishes count=0 for pid (preserve native).
        _ = AirDropReceiveCorrelation.publishPresented(transferIDs: [], pid: pid, prefix: prefix)
        ok(readState("meta") == AirDropReceiveCorrelation.encodeMeta(pid: pid, count: 0, overflow: false),
           "corr.emptyPublishesZeroCountForPID")

        // Clear writes 0 to meta and all slots; second clear incurs zero writes.
        let wClear = AirDropReceiveCorrelation.clear(pid: pid, prefix: prefix)
        let wClearAgain = AirDropReceiveCorrelation.clear(pid: pid, prefix: prefix)
        ok(wClear > 0 && wClearAgain == 0
           && readState("meta") == 0
           && readState("0") == 0 && readState("1") == 0 && readState("2") == 0 && readState("3") == 0,
           "corr.clearZeroesAllAndSecondClearNoOp")
    }

    static func askRequest() {
        func snap(_ obj: [String: Any]) -> AirDropTransfersSnapshot? {
            guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
            return parseAirDropTransfersSnapshot(data)
        }

        let askTransferID = "AA11BB22-CC33-DD44-EE55-FF6677889900"
        let acceptUUID = UUID()
        let acceptAppUUID = UUID()
        let declineUUID = UUID()

        // Create a real 640x480 PNG to verify ImageIO downsampling on askRequest._smallPreviewImage.
        var largePNGData: Data? = nil
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) {
            largePNGData = rep.representation(using: .png, properties: [:])
        }
        let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=")!

        // 1. Parse waitingForAskResponse with Single accept action + preview/senderIcon downsampling.
        let singleAskJSON: [String: Any] = [
            "receiveTransfers": [
                ["id": askTransferID],
                [
                    "receiveID": "99999999-8888-7777-6666-555555555555",
                    "askRequest": [
                        "id": ["id": askTransferID],
                        "senderCompositeName": "Alice’s iPhone",
                        "itemsDescription": "a photo",
                        "_smallPreviewImage": (largePNGData ?? tinyPNG).base64EncodedString(),
                        "_senderIcon": tinyPNG.base64EncodedString(),
                    ],
                    "state": [
                        "waitingForAskResponse": [
                            "request": [
                                "id": "REQ-1",
                                "isAnswered": false,
                                "style": [
                                    "inline": [
                                        "title": "Alice’s iPhone",
                                        "prompt": "“Alice’s iPhone” would like to share a photo.",
                                        "acceptActions": [
                                            [
                                                "single": [
                                                    "_0": [
                                                        "id": "accept-default",
                                                        "buttonConfiguration": ["text": ["localizedTitle": "Accept"]],
                                                        "prominent": true,
                                                        "hidden": false,
                                                        "defaultAnswer": ["default": [:]],
                                                        "operation": ["uuid": acceptUUID.uuidString],
                                                    ]
                                                ]
                                            ]
                                        ],
                                        "declineAction": [
                                            "id": "decline-default",
                                            "buttonConfiguration": ["text": ["localizedTitle": "Decline"]],
                                            "hidden": false,
                                            "operation": ["uuid": declineUUID.uuidString],
                                        ],
                                    ]
                                ],
                            ]
                        ]
                    ],
                ],
            ],
            "sendTransfers": [],
        ]
        let singleSnap = snap(singleAskJSON)
        let singleRec = singleSnap?.records.first
        ok(singleRec?.id == askTransferID
           && singleRec?.phase == .waitingForAsk
           && singleRec?.askRequest?.title == "Alice’s iPhone"
           && singleRec?.askRequest?.prompt == "“Alice’s iPhone” would like to share a photo."
           && singleRec?.askRequest?.acceptActions.count == 1
           && singleRec?.askRequest?.acceptActions.first?.operationUUID == acceptUUID
           && singleRec?.askRequest?.acceptActions.first?.parametersData == Data("{\"default\":{}}".utf8)
           && singleRec?.askRequest?.declineAction.operationUUID == declineUUID
           && singleRec?.askRequest?.declineAction.parametersData == Data("{}".utf8)
           && singleRec?.askRequest?.isComposite == false,
           "ask.parseSingleAction")

        // 2. Parse Composite accept actions (hidden entries skipped; customApp defaultAnswer preserved).
        let compositeAskJSON: [String: Any] = [
            "receiveTransfers": [
                ["id": askTransferID],
                [
                    "askRequest": ["id": ["id": askTransferID], "senderCompositeName": "Bob’s Mac"],
                    "state": [
                        "waitingForAskResponse": [
                            "request": [
                                "id": "REQ-COMP",
                                "isAnswered": false,
                                "style": [
                                    "inline": [
                                        "title": "Bob’s Mac",
                                        "prompt": "“Bob’s Mac” would like to share 2 photos.",
                                        "acceptActions": [
                                            [
                                                "composite": [
                                                    "_0": [
                                                        "buttonConfiguration": ["text": ["localizedTitle": "Accept"]],
                                                        "actions": [
                                                            [
                                                                "id": "save-dl",
                                                                "buttonConfiguration": ["text": ["localizedTitle": "Save to Downloads"]],
                                                                "prominent": true,
                                                                "hidden": false,
                                                                "defaultAnswer": ["default": [:]],
                                                                "operation": ["uuid": acceptUUID.uuidString],
                                                            ],
                                                            [
                                                                "id": "hidden-opt",
                                                                "buttonConfiguration": ["text": ["localizedTitle": "Hidden"]],
                                                                "hidden": true,
                                                                "defaultAnswer": ["default": [:]],
                                                                "operation": ["uuid": UUID().uuidString],
                                                            ],
                                                            [
                                                                "id": "open-photos",
                                                                "buttonConfiguration": ["symbolText": ["systemName": "photo", "localizedTitle": "Open in Photos"]],
                                                                "prominent": false,
                                                                "hidden": false,
                                                                "defaultAnswer": ["customApp": ["bundleID": "com.apple.Photos"]],
                                                                "operation": ["uuid": acceptAppUUID.uuidString],
                                                            ],
                                                        ],
                                                    ]
                                                ]
                                            ]
                                        ],
                                        "declineAction": [
                                            "id": "decline-comp",
                                            "buttonConfiguration": ["text": ["localizedTitle": "Decline"]],
                                            "hidden": false,
                                            "operation": ["uuid": declineUUID.uuidString],
                                        ],
                                    ]
                                ],
                            ]
                        ]
                    ],
                ],
            ],
            "sendTransfers": [],
        ]
        let compSnap = snap(compositeAskJSON)
        let compReq = compSnap?.records.first?.askRequest
        ok(compReq?.isComposite == true
           && compReq?.acceptActions.count == 2
           && compReq?.acceptActions[0].title == "Save to Downloads"
           && compReq?.acceptActions[0].operationUUID == acceptUUID
           && compReq?.acceptActions[1].title == "Open in Photos"
           && compReq?.acceptActions[1].systemSymbolName == "photo"
           && compReq?.acceptActions[1].operationUUID == acceptAppUUID
           && compReq?.acceptActions[1].parametersData == Data("{\"customApp\":{\"bundleID\":\"com.apple.Photos\"}}".utf8),
           "ask.parseCompositeActions")

        // 3. Already-answered Ask or missing declineAction fails open (ignored).
        var answeredJSON = singleAskJSON
        if var rx = answeredJSON["receiveTransfers"] as? [Any],
           var entry = rx[1] as? [String: Any],
           var state = entry["state"] as? [String: Any],
           var waiting = state["waitingForAskResponse"] as? [String: Any],
           var req = waiting["request"] as? [String: Any] {
            req["isAnswered"] = true
            waiting["request"] = req
            state["waitingForAskResponse"] = waiting
            entry["state"] = state
            rx[1] = entry
            answeredJSON["receiveTransfers"] = rx
        }
        ok(snap(answeredJSON)?.records.isEmpty == true, "ask.answeredRequestIgnored")

        // 4. Runtime _SFXPCBlockContainerProtocol encoding check + mock invocation & double-invocation guard.
        ok(AirDropTransfersXPCClient.blockContainerEncodingValid(), "ask.xpcBlockContainerEncodingValid")

        final class MockBlockContainer: NSObject {
            var calls: [(UUID, Data)] = []
            let sem = DispatchSemaphore(value: 0)
            @objc(invoke:parametersData:parametersAsyncSequenceContainer:parametersBlocksContainer:sync:completion:)
            func invoke(
                _ uuid: UUID,
                parametersData: Data,
                parametersAsyncSequenceContainer: AnyObject?,
                parametersBlocksContainer: AnyObject?,
                sync: Bool,
                completion: @escaping (Data?, AnyObject?, AnyObject?, AnyObject?) -> Void
            ) {
                calls.append((uuid, parametersData))
                completion(Data(), nil, nil, nil)
                sem.signal()
            }
        }
        let xpcClient = AirDropTransfersXPCClient()
        ok(!xpcClient.hasValidBlockContainer
           && !xpcClient.invokeBlock(uuid: acceptUUID, parametersData: Data("{}".utf8)),
           "ask.xpcMissingBlockContainerFailsOpen")
        let invalidObj = NSObject()
        xpcClient.installBlockContainerForTesting(invalidObj)
        ok(!xpcClient.hasValidBlockContainer, "ask.xpcInvalidBlockContainerRejected")

        let mockContainer = MockBlockContainer()
        xpcClient.installBlockContainerForTesting(mockContainer)
        let firstDispatched = xpcClient.invokeBlock(uuid: acceptUUID, parametersData: Data("{\"default\":{}}".utf8))
        let waitRes = mockContainer.sem.wait(timeout: .now() + 2.0)
        let dupDispatched = xpcClient.invokeBlock(uuid: acceptUUID, parametersData: Data("{\"default\":{}}".utf8))
        ok(xpcClient.hasValidBlockContainer
           && firstDispatched && waitRes == .success
           && !dupDispatched
           && mockContainer.calls.count == 1
           && mockContainer.calls[0].0 == acceptUUID
           && mockContainer.calls[0].1 == Data("{\"default\":{}}".utf8),
           "ask.xpcInvokeBlockAndDoubleGuard")

        // 5. AirDropMonitor fail-open when blockContainer unavailable; downsampling; accept/decline + double-tap & liveness guards.
        let monitor = AirDropMonitor(observeSystem: false)!
        var emitted: [AirDropProgress?] = []
        monitor.onChange = { emitted.append($0) }
        monitor.setBlockContainerAvailableForTesting(false)
        monitor.receive(singleSnap!)
        ok(emitted.isEmpty && !monitor.canAnswerAsk, "ask.monitorFailsOpenWithoutBlockContainer")

        var invokedBlocks: [(UUID, Data)] = []
        monitor.onInvokeAskBlock = { uuid, data in
            invokedBlocks.append((uuid, data))
            return true
        }
        monitor.setBlockContainerAvailableForTesting(nil)
        monitor.receive(singleSnap!)
        let askProg = emitted.last ?? nil
        let previewDim = max(askProg?.previewImage?.size.width ?? 0, askProg?.previewImage?.size.height ?? 0)
        ok(askProg != nil
           && airDropShouldShowAskRequest(askProg!)
           && askProg?.receiveTransferIDs == [askTransferID]
           && previewDim > 0 && previewDim <= 210
           && askProg?.senderIcon != nil,
           "ask.monitorEmitsAskWithDownsampledPreview (dim=\(previewDim))")

        // Losing blockContainer while Ask is visible immediately clears Ask (fail-open).
        monitor.setBlockContainerAvailableForTesting(false)
        ok((emitted.last ?? nil) == nil, "ask.monitorClearsImmediatelyWhenBlockContainerLost")

        // Re-enable and test Composite accept(actionIndex: 1) + double-tap guard + stale snapshot suppression.
        monitor.setBlockContainerAvailableForTesting(nil)
        monitor.receive(compSnap!)
        let accepted = monitor.accept(transferID: askTransferID, actionIndex: 1)
        let doubleAccept = monitor.accept(transferID: askTransferID, actionIndex: 0)
        let declineAfterAccept = monitor.decline(transferID: askTransferID)
        ok(accepted && !doubleAccept && !declineAfterAccept
           && invokedBlocks.count == 1
           && invokedBlocks[0].0 == acceptAppUUID
           && invokedBlocks[0].1 == Data("{\"customApp\":{\"bundleID\":\"com.apple.Photos\"}}".utf8)
           && (emitted.last ?? nil) == nil,
           "ask.monitorCompositeAcceptAndDoubleTapGuard")

        // Stale snapshot still carrying answered Ask does NOT re-open Ask card.
        let countBeforeStale = emitted.count
        monitor.receive(compSnap!)
        ok(emitted.count == countBeforeStale, "ask.monitorIgnoresStaleAnsweredAsk")

        // Decline + sender-cancelled liveness guard.
        let emptySnap = snap(["receiveTransfers": [], "sendTransfers": []])!
        monitor.receive(emptySnap)
        monitor.receive(singleSnap!)
        let declined = monitor.decline(transferID: askTransferID)
        let doubleDecline = monitor.decline(transferID: askTransferID)
        ok(declined && !doubleDecline
           && invokedBlocks.count == 2
           && invokedBlocks[1].0 == declineUUID
           && invokedBlocks[1].1 == Data("{}".utf8),
           "ask.monitorDeclineAndDoubleTapGuard")

        monitor.receive(emptySnap)
        monitor.receive(singleSnap!)
        monitor.receive(emptySnap) // Sender cancelled before user answered.
        let staleAccept = monitor.accept(transferID: askTransferID, actionIndex: 0)
        let staleDecline = monitor.decline(transferID: askTransferID)
        ok(!staleAccept && !staleDecline && invokedBlocks.count == 2,
           "ask.monitorRejectsStaleCancelledTransfer")

        // 6. AirDropReceiveCorrelation publishing guard for Ask (unlocked/visible/active/blockContainer ONLY).
        if let askProg {
            ok(airDropPresentedReceiveIDs(
                progress: askProg, isUnlocked: true, isPanelVisible: true, isPanelCovered: false,
                isPresentingAirDrop: true, isPresentingAskView: true, canAnswerAsk: true
            ) == [askTransferID], "ask.corrPublishesWhenActivelyPresentedUnlocked")
            ok(airDropPresentedReceiveIDs(
                progress: askProg, isUnlocked: false, isPanelVisible: true, isPanelCovered: false,
                isPresentingAirDrop: true, isPresentingAskView: true, canAnswerAsk: true
            ).isEmpty, "ask.corrClearedWhenLocked")
            ok(airDropPresentedReceiveIDs(
                progress: askProg, isUnlocked: true, isPanelVisible: true, isPanelCovered: false,
                isPresentingAirDrop: true, isPresentingAskView: true, canAnswerAsk: false
            ).isEmpty, "ask.corrClearedWhenBlockContainerMissing")
            ok(airDropPresentedReceiveIDs(
                progress: askProg, isUnlocked: true, isPanelVisible: true, isPanelCovered: false,
                isPresentingAirDrop: true, isPresentingAskView: false, canAnswerAsk: true
            ).isEmpty, "ask.corrClearedWhenNotPresentingAskView")
            ok(airDropPresentedReceiveIDs(
                progress: askProg, isUnlocked: true, isPanelVisible: true, isPanelCovered: true,
                isPresentingAirDrop: true, isPresentingAskView: true, canAnswerAsk: true
            ).isEmpty, "ask.corrClearedWhenPanelCovered")
        } else {
            ok(false, "ask.corrProgressPresent")
        }
    }

    @MainActor static func askRequestViews() {
        let singleReq = AirDropAskRequest(
            transferID: "ASK-VIEW-1",
            title: "Alice’s iPhone",
            prompt: "“Alice’s iPhone” would like to share a photo.",
            acceptActions: [
                AirDropAskAction(id: "a0", title: "Accept", operationUUID: UUID(), parametersData: Data("{\"default\":{}}".utf8), isProminent: true)
            ],
            declineAction: AirDropAskAction(id: "d0", title: "Decline", operationUUID: UUID(), parametersData: Data("{}".utf8)),
            isComposite: false
        )
        let compReq = AirDropAskRequest(
            transferID: "ASK-VIEW-2",
            title: "Bob’s Mac",
            prompt: "“Bob’s Mac” would like to share 2 photos.",
            acceptActions: [
                AirDropAskAction(id: "a0", title: "Save to Downloads", operationUUID: UUID(), parametersData: Data("{\"default\":{}}".utf8), isProminent: true),
                AirDropAskAction(id: "a1", title: "Open in Photos", operationUUID: UUID(), parametersData: Data("{\"customApp\":{\"bundleID\":\"com.apple.Photos\"}}".utf8)),
            ],
            declineAction: AirDropAskAction(id: "d0", title: "Decline", operationUUID: UUID(), parametersData: Data("{}".utf8)),
            isComposite: true
        )

        let singleSize = M.askRequestSize(request: singleReq, language: "en")
        let compSize = M.askRequestSize(request: compReq, language: "en")
        let lockedSize = M.askRequestSize(request: singleReq, isLocked: true, language: "en")
        ok(near(singleSize.width, M.expandedWidth)
           && near(compSize.width, M.expandedWidth)
           && singleSize.height > 80
           && compSize.height > singleSize.height + 20
           && lockedSize.height < singleSize.height,
           "askView.sizesSingleCompositeAndLocked (s=\(singleSize), c=\(compSize), l=\(lockedSize))")

        // LTR vs RTL hit-testing on Single and Composite Ask buttons.
        let ltrSingle = M.askButtonFrames(in: singleSize, declineTitle: "Decline", acceptTitles: ["Accept"], language: "en", isRTL: false)
        let rtlSingle = M.askButtonFrames(in: singleSize, declineTitle: "Decline", acceptTitles: ["Accept"], language: "en", isRTL: true)
        ok(ltrSingle.decline.minX < ltrSingle.accepts[0].minX
           && rtlSingle.decline.minX > rtlSingle.accepts[0].minX
           && near(ltrSingle.decline.minX + rtlSingle.decline.maxX, singleSize.width)
           && near(ltrSingle.accepts[0].minX + rtlSingle.accepts[0].maxX, singleSize.width),
           "askView.singleLTRAndRTLMirroring")

        let ltrDeclinePt = CGPoint(x: ltrSingle.decline.midX, y: ltrSingle.decline.midY)
        let ltrAcceptPt = CGPoint(x: ltrSingle.accepts[0].midX, y: ltrSingle.accepts[0].midY)
        let rtlDeclinePt = CGPoint(x: rtlSingle.decline.midX, y: rtlSingle.decline.midY)
        let rtlAcceptPt = CGPoint(x: rtlSingle.accepts[0].midX, y: rtlSingle.accepts[0].midY)
        ok(M.askButton(at: ltrDeclinePt, in: singleSize, declineTitle: "Decline", acceptTitles: ["Accept"], language: "en", isRTL: false) == .decline
           && M.askButton(at: ltrAcceptPt, in: singleSize, declineTitle: "Decline", acceptTitles: ["Accept"], language: "en", isRTL: false) == .accept(0)
           && M.askButton(at: rtlDeclinePt, in: singleSize, declineTitle: "Decline", acceptTitles: ["Accept"], language: "en", isRTL: true) == .decline
           && M.askButton(at: rtlAcceptPt, in: singleSize, declineTitle: "Decline", acceptTitles: ["Accept"], language: "en", isRTL: true) == .accept(0),
           "askView.hitTestLTRAndRTL")

        let compFrames = M.askButtonFrames(
            in: compSize, declineTitle: "Decline", acceptTitles: ["Save to Downloads", "Open in Photos"], language: "en", isRTL: false
        )
        let secondAcceptPt = CGPoint(x: compFrames.accepts[1].midX, y: compFrames.accepts[1].midY)
        ok(compFrames.accepts.count == 2
           && compFrames.accepts[1].minY > compFrames.accepts[0].maxY
           && M.askButton(at: secondAcceptPt, in: compSize, declineTitle: "Decline", acceptTitles: ["Save to Downloads", "Open in Photos"], language: "en", isRTL: false) == .accept(1),
           "askView.compositeSecondaryButtonHitTest")

        // AirDropPressTracker release-inside & lock-screen safety for Ask buttons.
        let interaction = AirDropInteractionModel()
        var press = AirDropPressTracker()
        ok(press.handleAskButton(phase: .began, hitButton: .accept(0), allowsAnswer: true, interaction: interaction) == nil
           && interaction.pressedAskButton == .accept(0),
           "askPress.beganHighlightsButton")
        ok(press.handleAskButton(phase: .changed, hitButton: .decline, allowsAnswer: true, interaction: interaction) == nil
           && interaction.pressedAskButton == nil,
           "askPress.dragOutsideClearsHighlight")
        ok(press.handleAskButton(phase: .ended, hitButton: .decline, allowsAnswer: true, interaction: interaction) == nil
           && press.activeTarget == nil,
           "askPress.releaseOutsideCancels")
        _ = press.handleAskButton(phase: .began, hitButton: .decline, allowsAnswer: true, interaction: interaction)
        ok(press.handleAskButton(phase: .ended, hitButton: .decline, allowsAnswer: true, interaction: interaction) == .decline
           && interaction.pressedAskButton == nil,
           "askPress.releaseInsideCommitsDecline")
        _ = press.handleAskButton(phase: .began, hitButton: .accept(0), allowsAnswer: false, interaction: interaction)
        ok(interaction.pressedAskButton == nil
           && press.handleAskButton(phase: .ended, hitButton: .accept(0), allowsAnswer: false, interaction: interaction) == nil,
           "askPress.lockedBlocksAnswer")

        // LockScreenPolicy never displays AirDrop Ask controls when locked (using isAirDropFinished: true guard).
        ok(!LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: .lockedLogin)
           && !LockScreenPolicy.allowsDisplay(.airDrop, bundleID: nil, isAirDropFinished: true, mode: .blackshield)
           && !LockScreenPolicy.allowsAction(.openFile, mode: .lockedLogin),
           "askView.lockScreenHidesAndBlocksAsk")
    }
}
