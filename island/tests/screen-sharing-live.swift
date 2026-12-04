// Manual integration fixture. Shares only the content explicitly selected in the system picker.
// Build as a separate app; never run in the automatic test suite.
import AppKit
import ScreenCaptureKit
import CoreMedia

@main final class ScreenSharingLive: NSObject, NSApplicationDelegate, SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput {
    private var window: NSWindow!
    private var label: NSTextField!
    private var stream: SCStream?
    static func main() {
        let delegate = ScreenSharingLive()
        NSApplication.shared.delegate = delegate
        NSApplication.shared.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 500, height: 300),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Golden Gate Screen Sharing Test"
        label = NSTextField(labelWithString: "Test window - no recording is saved")
        label.frame = NSRect(x: 30, y: 180, width: 440, height: 60)
        label.font = .systemFont(ofSize: 24)
        label.maximumNumberOfLines = 2
        window.contentView?.addSubview(label)
        let button = NSButton(title: "Share this test window", target: self, action: #selector(share))
        button.frame = NSRect(x: 30, y: 80, width: 240, height: 40)
        window.contentView?.addSubview(button)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let picker = SCContentSharingPicker.shared
        picker.add(self)
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .multipleWindows]
        configuration.allowsChangingSelectedContent = true
        picker.defaultConfiguration = configuration
        picker.isActive = true
    }
    @objc private func share() {
        if let stream { SCContentSharingPicker.shared.present(for: stream, using: .window) }
        else { SCContentSharingPicker.shared.present(using: .window) }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {}
    func contentSharingPickerStartDidFailWithError(_ error: Error) { print("PICKER_ERROR \(error)") }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            do {
                if let stream { try await stream.updateContentFilter(filter); print("FILTER_UPDATED"); return }
                let configuration = SCStreamConfiguration()
                configuration.width = 640
                configuration.height = 400
                configuration.minimumFrameInterval = CMTime(value: 1, timescale: 10)
                configuration.capturesAudio = false
                let next = SCStream(filter: filter, configuration: configuration, delegate: self)
                var pickerConfiguration = SCContentSharingPickerConfiguration()
                pickerConfiguration.allowedPickerModes = [.singleWindow, .multipleWindows, .singleDisplay]
                pickerConfiguration.allowsChangingSelectedContent = true
                picker.setConfiguration(pickerConfiguration, for: next)
                try next.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "gg.test.frames"))
                try await next.startCapture()
                self.stream = next
                label.stringValue = "Sharing this test window"
                print("CAPTURE_STARTED")
            } catch { print("CAPTURE_ERROR \(error)") }
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.stream = nil; self.label.stringValue = "Sharing stopped"; print("CAPTURE_STOPPED \(error)") }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
