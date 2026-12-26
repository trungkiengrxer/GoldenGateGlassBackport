import AppKit

/// 26C5047e SkyLight 0x182714d04..88: Arrow/Wait, up to 192 pixels per axis.
/// NSCursor.currentSystem on Intel may return an unnamed copy rather than the arrow singleton.
struct IslandCursorGlyph {
    let image: CGImage
    let size: CGSize
    let hotspot: CGPoint
    private let ink: [CGPoint]

    init?(_ cursor: NSCursor) {
        let source = cursor.image
        let size = source.size
        guard size.width > 0, size.height > 0, size.width <= 192, size.height <= 192,
              let image = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
              image.width <= 192, image.height <= 192 else { return nil }
        let name = source.name() ?? ""
        guard name.contains("Arrow") || name.contains("Wait") || cursor == .arrow ||
              (cursor.hotSpot == NSCursor.arrow.hotSpot && size == NSCursor.arrow.image.size &&
               source.tiffRepresentation == NSCursor.arrow.image.tiffRepresentation) else { return nil }
        // [I] Approximate CAContentIntersector (QuartzCore 0x18e0c3940) with opaque pixel centers.
        let width = image.width, height = image.height
        guard let mask = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = mask.data else { return nil }
        mask.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let alpha = data.assumingMemoryBound(to: UInt8.self)
        var points: [CGPoint] = []
        for y in 0..<height {
            for x in 0..<width where alpha[(y * width + x) * 4 + 3] >= 128 {
                points.append(CGPoint(x: (CGFloat(x) + 0.5) * size.width / CGFloat(width) - cursor.hotSpot.x,
                                      y: cursor.hotSpot.y - (CGFloat(y) + 0.5) * size.height / CGFloat(height)))
            }
        }
        guard !points.isEmpty else { return nil }
        self.image = image
        self.size = size
        hotspot = cursor.hotSpot
        ink = points
    }

    func contact(at point: CGPoint, in sensor: IslandShape) -> CGPoint? {
        let f = sensor.frame, r = sensor.cornerRadius
        for offset in ink {
            let p = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
            guard f.contains(p) else { continue }
            let dx = max(0, abs(p.x - f.midX) - f.width / 2 + r)
            let dy = max(0, abs(p.y - f.midY) - f.height / 2 + r)
            if dx * dx + dy * dy <= r * r { return p }
        }
        return nil
    }
}

/// SkyLight 26C5047e centerhud_intersection_changed 0x18277cee0: 0.3 s, bounce 0,
/// 0.001 minimum, 0.05 s minimum return, 64 pt smoothstep and 7 pt anchor hysteresis.
struct IslandCursorMotion {
    private var spring = FluidSpring(value: 1, velocity: 0)
    private var elapsed = 0.0
    private var duration = 0.3
    private var exitPoint = CGPoint.zero
    private(set) var anchor: CGPoint?
    var scale: Double { spring.value }
    var growing: Bool { anchor == nil && scale < 1 }
    var moving: Bool { growing || (anchor != nil && scale > 0.001) }

    mutating func update(contact: CGPoint?, pointer: CGPoint, snap: Bool) {
        if let contact {
            exitPoint = pointer
            if let anchor {
                if hypot(contact.x - anchor.x, contact.y - anchor.y) >= 7 { self.anchor = contact }
                return
            }
            anchor = contact
            if snap { spring = FluidSpring(value: 0.001, velocity: 0) }
            duration = 0.3
        } else {
            guard anchor != nil else { return }
            anchor = nil
            duration = max(0.05, 0.3 * (1 - scale))
        }
        elapsed = 0
    }

    mutating func step(_ dt: Double, pointer: CGPoint) {
        let target = anchor == nil ? 1.0 : 0.001
        elapsed += dt
        guard elapsed < duration else { spring = FluidSpring(value: target, velocity: 0); return }
        spring.step(to: target, response: duration, damping: 1, dt: dt)
        spring.value = min(1, max(0.001, spring.value))
        if anchor == nil {
            let t = min(1, hypot(pointer.x - exitPoint.x, pointer.y - exitPoint.y) / 64)
            spring.value = max(spring.value, t * t * (3 - 2 * t))
        }
    }
}
