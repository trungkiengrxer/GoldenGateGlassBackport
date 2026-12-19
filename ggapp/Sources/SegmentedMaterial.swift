import AppKit
import SwiftUI

@_silgen_name("gg_segmented_material") private func makeControlMaterial(_ output: UnsafeMutableRawPointer) -> Bool

private struct GGSegmentedGlass: View {
    // The provider is immutable. Each host resolves its own size, appearance and backdrop.
    static let material: Material? = withUnsafeTemporaryAllocation(of: Material.self, capacity: 1) { buffer in
        guard let output = buffer.baseAddress, makeControlMaterial(output) else { return nil }
        return output.move()
    }

    let material: Material
    var body: some View {
        let shape = _ShapeSet.Element(Capsule(), tags: _ShapeSet.Tags(rawValue: .max))
        Color.clear.materialEffect(material, in: _ShapeSet(elements: [shape], smoothness: 0))
            .environment(\.appearsActive, true)
    }
}

@_silgen_name("gg_segmented_material_supported") func ggSegmentMaterialSupported() -> Bool

// Keep the compositor's slide/scale on a separate parent, outside SwiftUI's layout.
private final class GGSegmentMaterialView: NSView {
    @objc var gg_isSegmentedControlLens: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class GGSegmentMaterialHost: NSHostingView<GGSegmentedGlass> {
    private weak var shape: CALayer?
    private var geometry: NSKeyValueObservation?

    private func element(in layer: CALayer) -> CALayer? {
        if NSStringFromClass(type(of: layer)) == "CASDFElementLayer" { return layer }
        for child in layer.sublayers ?? [] {
            if let element = element(in: child) { return element }
        }
        return nil
    }

    override func layout() {
        super.layout()
        guard let root = layer, let element = element(in: root) else { return }
        // SwiftUI can update the pixel-aligned shape again after layout, without
        // replacing filters. Follow that single capsule, not the previous layer sizes.
        if element !== shape {
            shape = element
            geometry = element.observe(\.bounds) { [weak self] element, _ in
                self?.applyControlOptics(element.bounds)
            }
        }
        applyControlOptics(element.bounds)
    }

    // 26C5047e ControlClearSpec V2. All filters share one resolved minimum distance.
    private func applyControlOptics(_ bounds: CGRect) {
        let d = min(bounds.width, bounds.height)
        guard d > 0, let root = layer else { return }
        func apply(_ layer: CALayer) {
            // Keep CABackdropLayer/CASDFLayer un-isolated when parent opacity animates < 1.0.
            layer.allowsGroupOpacity = false
            if layer.responds(to: NSSelectorFromString("effect")),
               let effect = layer.value(forKey: "effect") as? NSObject,
               NSStringFromClass(type(of: effect)) == "CASDFGlassDisplacementEffect",
               let copy = effect.copy() as? NSObject {
                copy.setValue(0.16 * d, forKey: "height")
                layer.setValue(copy, forKey: "effect")
            }
            for case let f as NSObject in layer.filters ?? [] where f.responds(to: NSSelectorFromString("type")) {
                guard let type = f.value(forKey: "type") as? String else { continue }
                let name = f.value(forKey: "name") as? String ?? type
                func set(_ key: String, _ value: CGFloat) {
                    layer.setValue(value, forKeyPath: "filters.\(name).\(key)")
                }
                switch type {
                case "glassBackground":
                    // Intel can still resolve the inactive (blurred, tinted) control even
                    // with appearsActive. 27's forceActiveAppearance keeps an identity face.
                    set("inputBlurRadius", 0)
                    set("inputFaceColorMatrixWhite", 1)
                    set("inputFaceColorMatrixBlack", 0)
                    set("inputFaceColorMatrixSaturation", 1)
                    layer.setValue(CGColor.clear, forKeyPath: "filters.\(name).inputFaceColorMatrixFillColor")
                    set("inputInnerRefractionAmount", -0.15 * d)
                    set("inputInnerRefractionHeight", min(0.1 * d, 20))
                case "displacementMap": set("inputAmount", -0.2 * d)
                case "glassForeground": set("inputAberrationAmount", d / 19)
                default: break
                }
            }
            layer.sublayers?.forEach(apply)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(root)
        CATransaction.commit()
    }
}

@inline(never) func ggMakeSegmentLens() -> NSView? {
    guard let material = GGSegmentedGlass.material else { return nil }
    let lens = GGSegmentMaterialView(frame: .zero)
    lens.wantsLayer = true
    lens.layer?.allowsGroupOpacity = false
    let host = GGSegmentMaterialHost(rootView: GGSegmentedGlass(material: material))
    host.frame = lens.bounds
    host.autoresizingMask = [.width, .height]
    host.wantsLayer = true
    host.layer?.allowsGroupOpacity = false
    lens.addSubview(host)
    return lens
}
