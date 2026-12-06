import AppKit
import AVFoundation
import SwiftUI

struct AVPreviewEndpoint: Equatable {
    var id: String
    var cameraID: String
    var bundleIDs: Set<String>
    var pids: Set<Int32> = []
    static func match(_ endpoints: [Self], camera: AVCameraState, bundleID: String) -> Self? {
        let matches = endpoints.filter { endpoint in
            guard endpoint.cameraID == camera.id else { return false }
            let ownsStream = endpoint.bundleIDs.contains(bundleID) || !endpoint.pids.isDisjoint(with: camera.capturePIDs)
            if let sender = camera.frameSenderID { return sender == endpoint.id && ownsStream }
            return ownsStream
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

final class AVCameraPreview: NSView {
    private let display = AVSampleBufferDisplayLayer()
    private var receiver: NSObject?
    private var key: String?
    private var requested: (camera: AVCameraState, bundleID: String)?
    private var generation = UUID()
    private var frameCount = 0
    var diagnostic: String { "receiver=\(receiver != nil) frames=\(frameCount) status=\(display.sampleBufferRenderer.status.rawValue) bounds=\(bounds) layer=\(display.frame) error=\(String(describing: display.sampleBufferRenderer.error))" }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        display.videoGravity = .resizeAspect
        layer?.addSublayer(display)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() { super.layout(); display.frame = bounds }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        display.frame = bounds
    }
    func pause() {
        generation = UUID()
        receiver = nil
        key = nil
        frameCount = 0
        display.sampleBufferRenderer.flush(removingDisplayedImage: true)
    }
    func stop() {
        requested = nil
        pause()
    }
    func resume() {
        guard window != nil, receiver == nil, let (camera, bundleID) = requested else { return }
        start(camera: camera, bundleID: bundleID)
    }
    func show(camera: AVCameraState, bundleID: String) {
        let nextKey = "\(bundleID):\(camera.id):\(camera.frameSenderID ?? "")"
        requested = (camera, bundleID)
        if key == nextKey, receiver != nil { return }
        pause()
        resume()
    }
    private func start(camera: AVCameraState, bundleID: String) {
        let nextKey = "\(bundleID):\(camera.id):\(camera.frameSenderID ?? "")"
        guard let cls = NSClassFromString("CMCaptureFrameReceiver") as? NSObject.Type,
              ggMethodFailure(cls, "availableFrameSenderEndpointsByPID", "@16@0:8", classMethod: true) == nil,
              ggMethodFailure(cls, "initWithFrameSenderServerEndpoint:frameReceiverHandler:", "@32@0:8@16@?24") == nil,
              let endpoints = cls.perform(NSSelectorFromString("availableFrameSenderEndpointsByPID"))?.takeUnretainedValue() as? NSDictionary else { return }
        var candidates: [(AVPreviewEndpoint, NSObject)] = []
        for value in endpoints.allValues {
            guard let values = value as? [NSObject] else { continue }
            for endpoint in values {
                let fields = ["endpointUniqueID", "endpointCameraUniqueID", "endpointType"]
                guard fields.allSatisfy({ ggMethodFailure(type(of: endpoint), $0, "@16@0:8") == nil }),
                      endpoint.value(forKey: "endpointType") as? String == "InputVideo",
                      let id = endpoint.value(forKey: "endpointUniqueID") as? String,
                      let cameraID = endpoint.value(forKey: "endpointCameraUniqueID") as? String else { continue }
                var pids = Set<Int32>()
                for field in ["endpointPID", "endpointProxyPID"] where ggMethodFailure(type(of: endpoint), field, "i16@0:8") == nil {
                    if let pid = endpoint.value(forKey: field) as? Int32, pid > 0 { pids.insert(pid) }
                }
                let bundles = Set(pids.compactMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier })
                candidates.append((AVPreviewEndpoint(id: id, cameraID: cameraID, bundleIDs: bundles, pids: pids), endpoint))
            }
        }
        guard let selected = AVPreviewEndpoint.match(candidates.map(\.0), camera: camera, bundleID: bundleID),
              let endpoint = candidates.first(where: { $0.0 == selected })?.1,
              let alloc = class_getClassMethod(cls, NSSelectorFromString("alloc")),
              let initialize = class_getInstanceMethod(cls, NSSelectorFromString("initWithFrameSenderServerEndpoint:frameReceiverHandler:")) else { return }
        let token = generation
        // Receiver delivers the app's existing stream; it never opens an AVCaptureSession.
        let block: @convention(block) (CMSampleBuffer?, Bool) -> Void = { [weak self] buffer, _ in
            guard let buffer, CMSampleBufferIsValid(buffer) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token, self.window != nil else { return }
                let renderer = self.display.sampleBufferRenderer
                if let outer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "kCMIOSampleBufferAttachmentKey_PrivateAttachments"),
                   let inner = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "kCMIOSampleBufferAttachmentKey_PrivateAttachments_HorizontallyFlipped"),
                   let dictionary = CMGetAttachment(buffer, key: outer.load(as: CFString.self), attachmentModeOut: nil) as? NSDictionary {
                    let flipped = (dictionary[inner.load(as: CFString.self)] as? NSNumber)?.boolValue ?? false
                    self.display.setAffineTransform(CGAffineTransform(scaleX: flipped ? -1 : 1, y: 1))
                }
                if renderer.status == .failed { renderer.flush() }
                if renderer.isReadyForMoreMediaData { renderer.enqueue(buffer); self.frameCount += 1 }
            }
        }
        typealias Allocate = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>
        typealias Initialize = @convention(c) (UnsafeMutableRawPointer, Selector, NSObject, AnyObject) -> Unmanaged<NSObject>?
        let allocated = unsafeBitCast(method_getImplementation(alloc), to: Allocate.self)(cls, NSSelectorFromString("alloc"))
        receiver = unsafeBitCast(method_getImplementation(initialize), to: Initialize.self)(allocated.toOpaque(),
            NSSelectorFromString("initWithFrameSenderServerEndpoint:frameReceiverHandler:"), endpoint, unsafeBitCast(block, to: AnyObject.self))?.takeRetainedValue()
        if receiver != nil { key = nextKey }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { pause() } else { resume() }
    }
}

struct AVPreviewView: NSViewRepresentable {
    var camera: AVCameraState
    var bundleID: String
    func makeNSView(context: Context) -> AVCameraPreview { AVCameraPreview(frame: .zero) }
    func updateNSView(_ view: AVCameraPreview, context: Context) { view.show(camera: camera, bundleID: bundleID) }
    static func dismantleNSView(_ view: AVCameraPreview, coordinator: ()) { view.stop() }
}
