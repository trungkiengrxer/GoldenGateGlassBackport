// Host-side NSView that displays a client's remote CAContext inside the island using private CALayerHost.
import AppKit
import QuartzCore

final class LayerHostView: NSView {
    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString) -> String? {
        // island.tsv I14 CALayerHost rows 17-18,341 and resolved QuartzCore metadata.
        ggMethodsFailure(classes("CALayerHost"), [("init", "@16@0:8"), ("contextId", "I16@0:8"), ("setContextId:", "v20@0:8I16")])
    }
    private var hostLayer: CALayer?

    var contextID: UInt32 {
        didSet {
            hostLayer?.setValue(NSNumber(value: contextID), forKey: "contextId")
        }
    }

    init(contextID: UInt32, size: CGSize) {
        self.contextID = contextID
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        if Self.compatibilityFailure() == nil, let host = (NSClassFromString("CALayerHost") as? CALayer.Type)?.init() {
            host.setValue(NSNumber(value: contextID), forKey: "contextId")
            host.frame = bounds
            host.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(host)
            hostLayer = host
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hostLayer?.frame = bounds
        CATransaction.commit()
    }

    /// The island view handles pointer events, like hosted().
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
