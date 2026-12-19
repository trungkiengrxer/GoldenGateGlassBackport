// Local, explicitly permissioned driver for real Calendar / Activity Monitor UI checks.
// No Apple Events, injected code, TCC edits, account changes, or whole-display recording.
import AppKit
import ApplicationServices
import ScreenCaptureKit
import CoreMedia
import CoreImage
import UniformTypeIdentifiers

private let allowed = ["com.apple.iCal", "com.apple.ActivityMonitor"]
private let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory()).standardizedFileURL
private let files = FileManager.default
private func save(_ value: Any, _ url: URL) {
    do { try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic) }
    catch { NSLog("Inspector output error: %@", error.localizedDescription) }
}
private func permissions() -> [String: Any] {
    ["accessibility": AXIsProcessTrusted(), "screenCapture": CGPreflightScreenCaptureAccess(),
     "postEvents": CGPreflightPostEventAccess(), "pid": ProcessInfo.processInfo.processIdentifier]
}
private func rect(_ value: Any?) -> CGRect? {
    guard let a = value as? [Double], a.count == 4, a.allSatisfy(\.isFinite), a[2] > 0, a[3] > 0 else { return nil }
    return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
}
private func coordinates(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height] }
private func fail(_ message: String) -> NSError { NSError(domain: "InteractionInspector", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }

private func inspect(_ app: NSRunningApplication) -> [[String: Any]] {
    let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                 kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray
    var result = [[String: Any]](), count = 0
    func visit(_ element: AXUIElement, _ depth: Int, _ parent: Int) {
        guard count < 1500, depth < 15 else { return }
        count += 1
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &raw) == .success,
              let values = raw as? [Any], values.count == 8 else { return }
        let role = values[0] as? String ?? ""
        // Do not enumerate calendar event text, table rows, process names or document contents.
        if ["AXTable", "AXOutline", "AXWebArea", "AXTextArea"].contains(role) { return }
        let id = count
        if !["AXStaticText", "AXImage", "AXCell", "AXRow"].contains(role) {
            var row: [String: Any] = ["id": id, "parent": parent, "role": role, "depth": depth]
            for (i, key) in [(1, "subrole"), (2, "title"), (3, "description")] {
                if let s = values[i] as? String, !s.isEmpty { row[key] = s }
            }
            if let n = values[4] as? NSNumber { row["value"] = n }
            if CFGetTypeID(values[5] as CFTypeRef) == AXValueGetTypeID(), CFGetTypeID(values[6] as CFTypeRef) == AXValueGetTypeID() {
                var p = CGPoint.zero, s = CGSize.zero
                if AXValueGetValue(values[5] as! AXValue, .cgPoint, &p), AXValueGetValue(values[6] as! AXValue, .cgSize, &s) {
                    row["frame"] = coordinates(CGRect(origin: p, size: s))
                }
            }
            result.append(row)
        }
        if let children = values[7] as? [AXUIElement] { for child in children { visit(child, depth + 1, id) } }
    }
    visit(AXUIElementCreateApplication(app.processIdentifier), 0, 0)
    return result
}

private final class Frames: NSObject, SCStreamOutput, SCStreamDelegate {
    let directory: URL
    let queue = DispatchQueue(label: "GGInteractionInspector.frames")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private(set) var frames = [[String: Any]]()
    private(set) var errors = [String]()
    init(_ directory: URL) { self.directory = directory }
    func stream(_ stream: SCStream, didStopWithError error: Error) { errors.append(error.localizedDescription) }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let image = sample.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
        let time = CMTimeGetSeconds(sample.presentationTimeStamp)
        let ci = CIImage(cvPixelBuffer: image)
        guard let cg = context.createCGImage(ci, from: ci.extent) else { errors.append("Frame conversion failed"); return }
        let index = frames.count, name = String(format: "frame-%04d.png", index)
        guard let destination = CGImageDestinationCreateWithURL(directory.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            errors.append("Frame destination failed"); return
        }
        CGImageDestinationAddImage(destination, cg, nil)
        guard CGImageDestinationFinalize(destination) else { errors.append("Frame write failed"); return }
        frames.append(["file": name, "time": time, "width": cg.width, "height": cg.height])
    }
}

@MainActor private final class Driver: NSObject, NSApplicationDelegate {
    private var label = NSTextField(wrappingLabelWithString: "")
    private var window: NSWindow!
    private var timer: Timer?
    private var lastID = ""
    private var busy = false
    private var lastStatus = ""
    func applicationDidFinishLaunching(_ notification: Notification) {
        do { try files.createDirectory(at: root, withIntermediateDirectories: true) } catch { NSApp.terminate(nil); return }
        window = NSWindow(contentRect: NSRect(x: 180, y: 180, width: 520, height: 210), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "GG Interaction Inspector"
        let heading = NSTextField(labelWithString: "Calendar and Activity Monitor UI tests")
        heading.font = .boldSystemFont(ofSize: 15)
        heading.frame = NSRect(x: 20, y: 166, width: 480, height: 24)
        label.frame = NSRect(x: 20, y: 66, width: 480, height: 88)
        let button = NSButton(title: "Request permissions", target: self, action: #selector(request))
        button.frame = NSRect(x: 20, y: 20, width: 190, height: 32)
        let recheck = NSButton(title: "Recheck", target: self, action: #selector(refresh))
        recheck.frame = NSRect(x: 225, y: 20, width: 100, height: 32)
        for view in [heading, label, button, recheck] { window.contentView?.addSubview(view) }
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(); self?.readCommand() }
        }
        if CommandLine.arguments.contains("--request") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.request() } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    @objc private func refresh() {
        let status = permissions()
        let text = "Accessibility: \(status["accessibility"]!)\nScreen Recording: \(status["screenCapture"]!)\nPost Events: \(status["postEvents"]!)"
        if text != lastStatus {
            lastStatus = text
            label.stringValue = text + "\nUse macOS Privacy & Security to allow this named utility. No input is sent until access is granted."
            save(status, root.appendingPathComponent("status.json"))
        }
    }
    @objc private func request() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            _ = CGRequestScreenCaptureAccess()
            self.refresh()
        }
    }
    private func readCommand() {
        guard !busy, let data = try? Data(contentsOf: root.appendingPathComponent("command.json")),
              let command = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = command["id"] as? String, id != lastID,
              !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return }
        lastID = id; busy = true
        Task {
            defer { busy = false }
            do { save(try await execute(command), root.appendingPathComponent(id + ".json")) }
            catch { save(["error": error.localizedDescription], root.appendingPathComponent(id + ".json")) }
        }
    }
    private func execute(_ command: [String: Any]) async throws -> [String: Any] {
        guard let operation = command["operation"] as? String else { throw fail("Missing operation") }
        if operation == "status" { return permissions() }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else { throw fail("Required permissions have not been granted") }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let windows = content.windows.filter { allowed.contains($0.owningApplication?.bundleIdentifier ?? "") && $0.windowLayer == 0 }
        if operation == "inspect" {
            let apps = NSWorkspace.shared.runningApplications.filter { allowed.contains($0.bundleIdentifier ?? "") }
            return ["windows": windows.map { ["windowID": $0.windowID, "pid": $0.owningApplication!.processID,
                "bundleID": $0.owningApplication!.bundleIdentifier, "frame": coordinates($0.frame)] },
                "accessibility": apps.map { ["bundleID": $0.bundleIdentifier!, "pid": $0.processIdentifier, "elements": inspect($0)] }]
        }
        guard operation == "sequence", CGPreflightPostEventAccess(),
              let windowID = command["windowID"] as? UInt32,
              let target = windows.first(where: { $0.windowID == windowID }),
              let crop = rect(command["crop"]), CGRect(origin: .zero, size: target.frame.size).contains(crop),
              crop.width <= 1600, crop.height <= 300,
              let duration = command["duration"] as? Double, duration > 0, duration <= 8,
              let events = command["events"] as? [[String: Any]], events.count <= 100 else { throw fail("Invalid bounded window sequence") }
        let globalCrop = crop.offsetBy(dx: target.frame.minX, dy: target.frame.minY)
        var previous = -1.0, buttonDown = false
        for event in events {
            guard let time = event["time"] as? Double, time.isFinite, time >= previous, time >= 0, time < duration,
                  let x = event["x"] as? Double, let y = event["y"] as? Double,
                  globalCrop.contains(CGPoint(x: x, y: y)), let type = event["type"] as? String,
                  ["down", "up", "drag", "move"].contains(type) else { throw fail("Invalid event or point outside the cropped test region") }
            if type == "down" { guard !buttonDown else { throw fail("Repeated mouse down") }; buttonDown = true }
            if type == "up" { guard buttonDown else { throw fail("Unmatched mouse up") }; buttonDown = false }
            if type == "drag" && !buttonDown { throw fail("Drag without mouse down") }
            previous = time
        }
        guard !buttonDown, !CGEventSource.buttonState(.combinedSessionState, button: .left) else { throw fail("Mouse button is in use") }
        let directory = root.appendingPathComponent(lastID)
        guard !files.fileExists(atPath: directory.path) else { throw fail("Output already exists") }
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        if let app = NSRunningApplication(processIdentifier: target.owningApplication!.processID) { app.activate(options: []) }
        try await Task.sleep(for: .milliseconds(300))
        let output = Frames(directory)
        let config = SCStreamConfiguration()
        config.sourceRect = crop; config.width = Int(crop.width); config.height = Int(crop.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 5; config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false; config.capturesAudio = false; config.ignoreShadowsSingleWindow = true
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: config, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        try await stream.startCapture()
        let original = CGEvent(source: nil)?.location
        let start = ProcessInfo.processInfo.systemUptime
        var sent = [[String: Any]]()
        let types: [String: CGEventType] = ["down": .leftMouseDown, "up": .leftMouseUp, "drag": .leftMouseDragged, "move": .mouseMoved]
        for event in events {
            let due = start + (event["time"] as! Double)
            if due > ProcessInfo.processInfo.systemUptime { try await Task.sleep(for: .seconds(due - ProcessInfo.processInfo.systemUptime)) }
            guard let app = NSRunningApplication(processIdentifier: target.owningApplication!.processID), app.isActive else {
                CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: CGEvent(source: nil)?.location ?? .zero, mouseButton: .left)?.post(tap: .cghidEventTap)
                try await stream.stopCapture(); throw fail("Target app lost focus; stopped the sequence")
            }
            let point = CGPoint(x: event["x"] as! Double, y: event["y"] as! Double)
            let event = CGEvent(mouseEventSource: nil, mouseType: types[event["type"] as! String]!, mouseCursorPosition: point, mouseButton: .left)!
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
            sent.append(["time": ProcessInfo.processInfo.systemUptime, "type": event.type.rawValue, "x": point.x, "y": point.y])
        }
        if start + duration > ProcessInfo.processInfo.systemUptime { try await Task.sleep(for: .seconds(start + duration - ProcessInfo.processInfo.systemUptime)) }
        try await stream.stopCapture()
        if let original { CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: original, mouseButton: .left)?.post(tap: .cghidEventTap) }
        let result: [String: Any] = output.queue.sync { ["frames": output.frames, "errors": output.errors,
            "events": sent, "start": start, "windowID": windowID, "crop": coordinates(crop), "directory": directory.path] }
        save(result, directory.appendingPathComponent("frames.json"))
        return result
    }
}

if CommandLine.arguments.contains("--self-test") {
    precondition(rect([0.0, 0.0, 80.0, 40.0]) != nil)
    precondition(rect([0.0, 0.0, -1.0, 40.0]) == nil)
    precondition(rect([0.0, 0.0, Double.infinity, 40.0]) == nil)
    precondition(allowed.count == 2 && !allowed.contains("com.apple.finder"))
    print("OK bounded rectangle validation and target allowlist")
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let driver = Driver()
        app.delegate = driver
        app.run()
    }
}
