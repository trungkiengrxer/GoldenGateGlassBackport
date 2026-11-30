// Window-free tests for the Island Activity API wire protocol, host registry, transport, surfaces and client API.
// Own executable (own @main) so it needs no hook in tests.swift.
import AppKit
import Foundation
import QuartzCore
import SwiftUI
import notify

private var passed = 0, failures = 0
private func ok(_ c: Bool, _ name: String) {
    print(c ? "OK   activity.\(name)" : "FAIL activity.\(name)")
    if c { passed += 1 } else { failures += 1 }
}

@main enum ActivityTests {
    static func main() {
        wire()
        vmSliceWindow()
        registry()
        transport()
        MainActor.assumeIsolated {
            surfaces()
            api()
        }
        print("TOTAL: \(passed)/\(passed + failures) passed (activity)")
        exit(failures == 0 ? 0 : 1)
    }

    static func vmSliceWindow() {
        let s0 = voiceMemosSliceIndices(recordingTime: 0)
        let s1 = voiceMemosSliceIndices(recordingTime: 0.124)
        let s2 = voiceMemosSliceIndices(recordingTime: 0.125)
        let s3 = voiceMemosSliceIndices(recordingTime: 2.0)
        ok(VoiceMemosMetrics.sliceDuration == 0.125
           && s0 == Array(-15...0)
           && s1.last == 0 && s1.count == 16
           && s2.last == 1 && s2.count == 16
           && s3 == Array(1...16),
           "vmSliceWindow (s0=\(s0.first ?? -99)...\(s0.last ?? -99) s3=\(s3.first ?? -99)...\(s3.last ?? -99))")

        // 27.3 RCPlatterWaveformView _xPositionForSliceAtIndex (0x100051fb8): x(idx) = (w + p) * (idx - (t - n*d) / d).
        typealias M = VoiceMemosMetrics
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 }
        let x0 = M.sliceX(index: 0, recordingTime: 2.0, slices: 16)
        let x15 = M.sliceX(index: 15, recordingTime: 2.0, slices: 16)
        let x0Half = M.sliceX(index: 0, recordingTime: 2.0625, slices: 16)
        let x16Half = M.sliceX(index: 16, recordingTime: 2.0625, slices: 16)
        let xExpHalf = M.sliceX(index: 0, recordingTime: 2.0625, slices: 16, scale: M.expandedSliceScale)
        let vis = voiceMemosVisibleSliceIndices(recordingTime: 2.0625, count: 16)
        ok(near(x0, 0) && near(x15, 15 * 2.2) && near(x0Half, -1.1) && near(x16Half, 15.5 * 2.2)
           && near(xExpHalf, -0.5 * 2.2 * M.expandedSliceScale)
           && M.edgeTaper(x: 0, slices: 16, scale: M.expandedSliceScale) == 0
           && M.edgeTaper(x: -1, slices: 16, scale: M.expandedSliceScale) == 0
           && M.edgeTaper(x: 40, slices: 16, scale: M.expandedSliceScale) == 1
           && vis == Array(0...16),
           "vmSliceScrollOffset (x0=\(x0) x0Half=\(x0Half) x16Half=\(x16Half) vis=\(vis.first ?? -99)...\(vis.last ?? -99))")

        // 27.3 VoiceMemos.TimeIntervalGate (0x1000fa33c, minimumInterval = 1/30 s at 0x100137ef4).
        var gate = VoiceMemosTimeGate()
        let g0 = gate.shouldAccept(0.0)
        let g1 = gate.shouldAccept(0.016)
        let g2 = gate.shouldAccept(1.0 / 30.0)
        let g3 = gate.shouldAccept(1.0 / 30.0 + 0.01)
        let g4 = gate.shouldAccept(2.0 / 30.0)
        let gBack = gate.shouldAccept(0.0)
        ok(VoiceMemosTimeGate.defaultInterval == 1.0 / 30.0
           && g0 && !g1 && g2 && !g3 && g4 && gBack,
           "vmTimeGate (\(g0),\(g1),\(g2),\(g3),\(g4),\(gBack))")
    }

    static func wire() {
        let m = HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45, minimalHeight: 34, expandedMaxWidth: 408)
        let helloReq = HelloRequest(version: activityProtocolVersion, pid: 1234, bundleID: "com.example.demo")
        let helloReq2 = decodeActivity(HelloRequest.self, encodeActivity(helloReq))
        ok(helloReq2?.version == helloReq.version && helloReq2?.pid == helloReq.pid && helloReq2?.bundleID == helloReq.bundleID,
           "roundTrip.helloRequest")

        let helloRep = HelloReply(version: activityProtocolVersion, token: 9, metrics: m)
        let helloRep2 = decodeActivity(HelloReply.self, encodeActivity(helloRep))
        ok(helloRep2?.version == helloRep.version && helloRep2?.token == helloRep.token && helloRep2?.metrics == helloRep.metrics,
           "roundTrip.helloReply")

        let s1 = ActivitySurface(contextID: 101, width: 40, height: 34)
        let s2 = ActivitySurface(contextID: 102, width: 55, height: 34)
        let startReq = StartRequest(token: 9, activityID: "a1", kind: "demo", priority: .high,
                                    surfaces: [ActivityVariant.compactLeading.rawValue: s1, ActivityVariant.compactTrailing.rawValue: s2])
        let startReq2 = decodeActivity(StartRequest.self, encodeActivity(startReq))
        ok(startReq2?.token == startReq.token && startReq2?.activityID == startReq.activityID && startReq2?.kind == startReq.kind
           && startReq2?.priority == startReq.priority && startReq2?.surfaces == startReq.surfaces,
           "roundTrip.startRequest")

        let updateReq = UpdateRequest(token: 9, activityID: "a1", surfaces: [ActivityVariant.minimal.rawValue: s1])
        let updateReq2 = decodeActivity(UpdateRequest.self, encodeActivity(updateReq))
        ok(updateReq2?.token == updateReq.token && updateReq2?.activityID == updateReq.activityID && updateReq2?.surfaces == updateReq.surfaces,
           "roundTrip.updateRequest")

        let endReq = EndRequest(token: 9, activityID: "a1", dismissAfter: 1.5)
        let endReq2 = decodeActivity(EndRequest.self, encodeActivity(endReq))
        ok(endReq2?.token == endReq.token && endReq2?.activityID == endReq.activityID && endReq2?.dismissAfter == endReq.dismissAfter,
           "roundTrip.endRequest")

        let pollReq = PollRequest(token: 9)
        let pollReq2 = decodeActivity(PollRequest.self, encodeActivity(pollReq))
        ok(pollReq2?.token == pollReq.token, "roundTrip.pollRequest")

        let events: [ActivityEvent] = [
            .mode(activityID: "a1", mode: .compact),
            .tap(activityID: "a1", variant: .expanded, x: 12.5, y: 34.25),
            .ended(activityID: "a1"),
        ]
        let pollRep = PollReply(events: events)
        let pollRep2 = decodeActivity(PollReply.self, encodeActivity(pollRep))
        ok(pollRep2?.events == pollRep.events, "roundTrip.pollReply")

        let repOk = ActivityReply(ok: true, error: nil)
        let repOk2 = decodeActivity(ActivityReply.self, encodeActivity(repOk))
        ok(repOk2?.ok == true && repOk2?.error == nil, "roundTrip.activityReplyOk")

        let repErr = ActivityReply(ok: false, error: "bad token")
        let repErr2 = decodeActivity(ActivityReply.self, encodeActivity(repErr))
        ok(repErr2?.ok == false && repErr2?.error == "bad token", "roundTrip.activityReplyErr")

        ok(decodeActivity(HelloRequest.self, Data([1, 2, 3])) == nil, "decodeGarbage")

        let cWide = clampSurface(ActivitySurface(contextID: 1, width: 300, height: 50), variant: .compactLeading, metrics: m)
        ok(cWide == ActivitySurface(contextID: 1, width: 112, height: 34), "clamp.compactWide")

        let mWide = clampSurface(ActivitySurface(contextID: 2, width: 80, height: 10), variant: .minimal, metrics: m)
        ok(mWide == ActivitySurface(contextID: 2, width: 45, height: 34), "clamp.minimalWide")

        let eWide = clampSurface(ActivitySurface(contextID: 3, width: 500, height: 151), variant: .expanded, metrics: m)
        ok(eWide == ActivitySurface(contextID: 3, width: 408, height: 151), "clamp.expandedWide")

        let zero = clampSurface(ActivitySurface(contextID: 4, width: 0, height: 0), variant: .expanded, metrics: m)
        ok(zero == ActivitySurface(contextID: 4, width: 1, height: 1), "clamp.zero")

        ok(activityClientNotification(token: 7) == "com.goldengate.island.client.7"
           && activityAliasPortName(group: "group.com.apple.VoiceMemos.shared") == "group.com.apple.VoiceMemos.shared.com.goldengate.island.api",
           "names")
    }

    static func registry() {
        let metrics = HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45, minimalHeight: 34, expandedMaxWidth: 408)
        func make() -> (ActivityRegistry, () -> Int, () -> [UInt64], () -> [Int32]) {
            var changes = 0, notified: [UInt64] = [], watched: [Int32] = []
            let r = ActivityRegistry(metrics: { metrics })
            r.onChange = { changes += 1 }
            r.notifyClient = { notified.append($0) }
            r.watchPID = { watched.append($0) }
            return (r, { changes }, { notified }, { watched })
        }
        func hello(_ r: ActivityRegistry, pid: Int32, bundle: String, version: Int = activityProtocolVersion) -> HelloReply? {
            r.handle(ActivityMessage.hello.rawValue, encodeActivity(HelloRequest(version: version, pid: pid, bundleID: bundle)))
                .flatMap { decodeActivity(HelloReply.self, $0) }
        }
        func start(_ r: ActivityRegistry, token: UInt64, id: String, kind: String = "demo",
                   priority: ActivityPriority = .standard, surfaces: [String: ActivitySurface]) -> ActivityReply? {
            r.handle(ActivityMessage.start.rawValue, encodeActivity(StartRequest(token: token, activityID: id, kind: kind,
                                                                                 priority: priority, surfaces: surfaces)))
                .flatMap { decodeActivity(ActivityReply.self, $0) }
        }
        func update(_ r: ActivityRegistry, token: UInt64, id: String, surfaces: [String: ActivitySurface]) -> ActivityReply? {
            r.handle(ActivityMessage.update.rawValue, encodeActivity(UpdateRequest(token: token, activityID: id, surfaces: surfaces)))
                .flatMap { decodeActivity(ActivityReply.self, $0) }
        }
        func end(_ r: ActivityRegistry, token: UInt64, id: String, dismissAfter: Double = 0) -> ActivityReply? {
            r.handle(ActivityMessage.end.rawValue, encodeActivity(EndRequest(token: token, activityID: id, dismissAfter: dismissAfter)))
                .flatMap { decodeActivity(ActivityReply.self, $0) }
        }
        func poll(_ r: ActivityRegistry, token: UInt64) -> [ActivityEvent]? {
            r.handle(ActivityMessage.poll.rawValue, encodeActivity(PollRequest(token: token)))
                .flatMap { decodeActivity(PollReply.self, $0)?.events }
        }

        // helloToken
        do {
            let (r, _, _, watched) = make()
            let h1 = hello(r, pid: 10, bundle: "com.a")
            let h2 = hello(r, pid: 10, bundle: "com.a")
            let h3 = hello(r, pid: 20, bundle: "com.b")
            ok(h1?.token == 1 && h2?.token == 2 && h3?.token == 3 && watched() == [10, 20], "registry.helloToken")
        }

        // helloBadVersion
        do {
            let (r, _, _, watched) = make()
            let h = hello(r, pid: 10, bundle: "com.a", version: 2)
            ok(h?.token == 0 && h?.version == activityProtocolVersion && watched().isEmpty, "registry.helloBadVersion")
        }

        // startClamps
        do {
            let (r, changes, _, _) = make()
            let t = hello(r, pid: 10, bundle: "com.a")!.token
            let rep = start(r, token: t, id: "a1", surfaces: [
                ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: 5, width: 300, height: 50),
                "bogus": ActivitySurface(contextID: 6, width: 10, height: 10),
            ])
            let stored = r.activities.first?.surfaces[.compactLeading]
            ok(rep?.ok == true && r.activities.count == 1 && r.activities[0].surfaces.count == 1
               && stored == ActivitySurface(contextID: 5, width: 112, height: 34) && changes() == 1,
               "registry.startClamps")
        }

        // startUnknownToken
        do {
            let (r, _, _, _) = make()
            let rep = start(r, token: 99, id: "a1", surfaces: [:])
            ok(rep?.ok == false, "registry.startUnknownToken")
        }

        // onePerBundle
        do {
            let (r, _, notified, _) = make()
            let t1 = hello(r, pid: 10, bundle: "com.same")!.token
            let t2 = hello(r, pid: 11, bundle: "com.same")!.token
            _ = start(r, token: t1, id: "first", surfaces: [:])
            _ = start(r, token: t2, id: "second", surfaces: [:])
            let ev = poll(r, token: t1)
            ok(r.activities.count == 1 && r.activities[0].activityID == "second" && r.activities[0].token == t2
               && ev == [.ended(activityID: "first")] && notified() == [t1],
               "registry.onePerBundle")
        }

        // ranking
        do {
            let (r, _, _, _) = make()
            let t1 = hello(r, pid: 1, bundle: "b1")!.token
            let t2 = hello(r, pid: 2, bundle: "b2")!.token
            let t3 = hello(r, pid: 3, bundle: "b3")!.token
            let t4 = hello(r, pid: 4, bundle: "b4")!.token
            _ = start(r, token: t1, id: "a1", priority: .low, surfaces: [:])
            _ = start(r, token: t2, id: "a2", priority: .high, surfaces: [:])
            _ = start(r, token: t3, id: "a3", priority: .standard, surfaces: [:])
            _ = start(r, token: t4, id: "a4", priority: .high, surfaces: [:])
            ok(r.activities.map(\.activityID) == ["a2", "a4", "a3", "a1"], "registry.ranking")
        }

        // updateChanges / updateSame
        do {
            let (r, changes, _, _) = make()
            let t = hello(r, pid: 10, bundle: "com.a")!.token
            let s1 = [ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: 1, width: 40, height: 34)]
            let s2 = [ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: 2, width: 50, height: 34)]
            _ = start(r, token: t, id: "a1", surfaces: s1)
            let c0 = changes()
            let r1 = update(r, token: t, id: "a1", surfaces: s2)
            let c1 = changes() - c0
            let r2 = update(r, token: t, id: "a1", surfaces: s2)
            let c2 = changes() - c0 - c1
            ok(r1?.ok == true && c1 == 1, "registry.updateChanges")
            ok(r2?.ok == true && c2 == 0, "registry.updateSame")
        }

        // endNow
        do {
            let (r, changes, _, _) = make()
            let t = hello(r, pid: 10, bundle: "com.a")!.token
            _ = start(r, token: t, id: "a1", surfaces: [:])
            let c0 = changes()
            let rep = end(r, token: t, id: "a1", dismissAfter: 0)
            ok(rep?.ok == true && r.activities.isEmpty && changes() == c0 + 1, "registry.endNow")
        }

        // pollOrder
        do {
            let (r, _, notified, _) = make()
            let t = hello(r, pid: 10, bundle: "com.a")!.token
            _ = start(r, token: t, id: "a1", surfaces: [:])
            let cid = r.activities[0].id
            r.report(mode: .compact, activityID: cid)
            r.reportTap(activityID: cid, variant: .expanded, point: CGPoint(x: 12, y: 34))
            let ev1 = poll(r, token: t)
            let ev2 = poll(r, token: t)
            ok(ev1 == [.mode(activityID: "a1", mode: .compact), .tap(activityID: "a1", variant: .expanded, x: 12, y: 34)]
               && ev2 == [] && notified() == [t, t],
               "registry.pollOrder")
        }

        // modeDedup
        do {
            let (r, _, notified, _) = make()
            let t = hello(r, pid: 10, bundle: "com.a")!.token
            _ = start(r, token: t, id: "a1", surfaces: [:])
            let cid = r.activities[0].id
            r.report(mode: .compact, activityID: cid)
            r.report(mode: .compact, activityID: cid)
            let ev = poll(r, token: t)
            ok(ev == [.mode(activityID: "a1", mode: .compact)] && notified() == [t], "registry.modeDedup")
        }

        // clientDied
        do {
            let (r, changes, _, _) = make()
            let t1 = hello(r, pid: 10, bundle: "b1")!.token
            let t2 = hello(r, pid: 10, bundle: "b2")!.token
            let t3 = hello(r, pid: 11, bundle: "b3")!.token
            _ = start(r, token: t1, id: "a1", surfaces: [:])
            _ = start(r, token: t2, id: "a2", surfaces: [:])
            _ = start(r, token: t3, id: "a3", surfaces: [:])
            let c0 = changes()
            r.clientDied(pid: 10)
            ok(r.activities.map(\.activityID) == ["a3"] && changes() == c0 + 1, "registry.clientDied")
        }

        // garbage
        do {
            let (r, _, _, _) = make()
            let valid = encodeActivity(PollRequest(token: 1))
            ok(r.handle(2, Data([0])) == nil && r.handle(99, valid) == nil, "registry.garbage")
        }
    }

    /// Runs an ActivityRegistry + ActivityServer on a dedicated thread's CFRunLoop so synchronous client requests
    /// from the test thread never deadlock.
    final class TestServer: @unchecked Sendable {
        let names: [String]
        let metrics = HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45, minimalHeight: 34, expandedMaxWidth: 408)
        private(set) var registry: ActivityRegistry!
        private var server: ActivityServer?
        private var runLoop: CFRunLoop?
        private let ready = DispatchSemaphore(value: 0)
        private var thread: Thread?

        init(names: [String]) {
            self.names = names
            let t = Thread { [self] in
                let rl = CFRunLoopGetCurrent()
                self.runLoop = rl
                let reg = ActivityRegistry(metrics: { self.metrics })
                self.registry = reg
                self.server = ActivityServer(registry: reg, names: self.names)
                self.ready.signal()
                CFRunLoopRun()
            }
            thread = t
            t.start()
            _ = ready.wait(timeout: .now() + 2)
            // Poll up to 2 s until the first port is reachable.
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline, !IslandClientTransport(names: [names[0]]).isConnected {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }

        func onServer(_ block: @escaping () -> Void) {
            guard let rl = runLoop else { return }
            let done = DispatchSemaphore(value: 0)
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                block()
                done.signal()
            }
            CFRunLoopWakeUp(rl)
            _ = done.wait(timeout: .now() + 2)
        }

        func stop() {
            guard let rl = runLoop else { return }
            let done = DispatchSemaphore(value: 0)
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                self.server?.stop()
                self.server = nil
                CFRunLoopStop(rl)
                done.signal()
            }
            CFRunLoopWakeUp(rl)
            _ = done.wait(timeout: .now() + 2)
        }
    }

    static func transport() {
        let pid = getpid()
        let testName = "test.ggisland.\(pid).api"
        let srv = TestServer(names: [testName])
        defer { srv.stop() }

        let client = IslandClientTransport(names: [testName])
        let helloRep = client.send(.hello, HelloRequest(version: activityProtocolVersion, pid: pid, bundleID: "test.transport"),
                                   reply: HelloReply.self)
        ok(helloRep?.token == 1, "transport.helloOverPort")

        // Register notify check before reporting a mode change.
        var notifyToken: Int32 = 0
        let nStatus = notify_register_check(activityClientNotification(token: 1), &notifyToken)
        var initialCheck: Int32 = 0
        if nStatus == NOTIFY_STATUS_OK { _ = notify_check(notifyToken, &initialCheck) }   // consume initial state

        let startRep = client.send(.start, StartRequest(token: 1, activityID: "a1", kind: "demo", priority: .standard,
                                                        surfaces: [ActivityVariant.compactLeading.rawValue: ActivitySurface(contextID: 7, width: 40, height: 34)]),
                                   reply: ActivityReply.self)
        srv.onServer {
            srv.registry.report(mode: .compact, activityID: "1/a1")
        }
        let pollRep = client.send(.poll, PollRequest(token: 1), reply: PollReply.self)
        ok(startRep?.ok == true && pollRep?.events == [.mode(activityID: "a1", mode: .compact)], "transport.startPoll")

        var posted: Int32 = 0
        if nStatus == NOTIFY_STATUS_OK {
            _ = notify_check(notifyToken, &posted)
            notify_cancel(notifyToken)
        }
        ok(nStatus == NOTIFY_STATUS_OK && posted != 0, "transport.notifyPosted")

        // clientDiedBySource (Review Focus 2)
        do {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sleep")
            p.arguments = ["30"]
            try? p.run()
            let childPID = p.processIdentifier
            let h = client.send(.hello, HelloRequest(version: activityProtocolVersion, pid: childPID, bundleID: "test.ephemeral"),
                                reply: HelloReply.self)
            if let tok = h?.token {
                _ = client.send(.start, StartRequest(token: tok, activityID: "child", kind: "demo", priority: .standard, surfaces: [:]),
                                reply: ActivityReply.self)
            }
            p.terminate()
            p.waitUntilExit()
            let deadline = Date().addingTimeInterval(2)
            var gone = false
            while Date() < deadline {
                srv.onServer { gone = !srv.registry.activities.contains { $0.pid == childPID } }
                if gone { break }
                Thread.sleep(forTimeInterval: 0.05)
            }
            ok(gone, "transport.clientDiedBySource")
        }

        // sandboxAlias (Review Focus 3)
        do {
            let genericName = "test.ggisland.\(pid).sb.api"
            let aliasName = activityAliasPortName(group: "group.test.ggisland")
            let sbSrv = TestServer(names: [genericName, aliasName])
            defer { sbSrv.stop() }
            let helper = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
                .appendingPathComponent("activity-sandbox-client")
            let p = Process()
            p.executableURL = helper
            p.arguments = [genericName]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            try? p.run()
            p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            ok(out.contains("lookup generic: failed") && out.contains("hello alias: token 1"),
               "transport.sandboxAlias (\(out.replacingOccurrences(of: "\n", with: " | ")))")
        }
    }

    @MainActor static func surfaces() {
        NSApplication.shared.setActivationPolicy(.accessory)

        let surface = RenderSurface(view: AnyView(Color.red.frame(width: 300, height: 20)),
                                    maxSize: CGSize(width: 112, height: 34), fixedHeight: 34)
        defer { surface.close() }
        let measured = surface.measure()
        ok(measured == CGSize(width: 112, height: 34), "surfaces.measureClamps (\(measured))")

        var cid: UInt32 = 0
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            cid = surface.contextID()
            if cid != 0 { break }
        }
        ok(cid != 0, "surfaces.contextFound (\(cid))")

        let w = surface.window
        let expectedBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .stationary, .fullScreenAuxiliary]
        ok(w.ignoresMouseEvents && w.isExcludedFromWindowsMenu && w.collectionBehavior.isSuperset(of: expectedBehavior)
           && w.frame.minX <= -10000 && w.frame.size == CGSize(width: 112, height: 34) && w.alphaValue == 1,
           "surfaces.windowHidden (frame=\(w.frame))")

        let plainView = NSView(frame: CGRect(x: 0, y: 0, width: 60, height: 20))
        plainView.wantsLayer = true
        let nsSurface = RenderSurface(contentView: plainView, maxSize: CGSize(width: 112, height: 34), fixedHeight: 34)
        defer { nsSurface.close() }
        let nsSize = nsSurface.measure()
        var nsCID: UInt32 = 0
        let nsDeadline = Date().addingTimeInterval(1.0)
        while Date() < nsDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            nsCID = nsSurface.contextID()
            if nsCID != 0 { break }
        }
        ok(nsSize == CGSize(width: 60, height: 34) && nsCID != 0, "surfaces.nsViewSurface (size=\(nsSize) cid=\(nsCID))")

        let host = LayerHostView(contextID: 42, size: CGSize(width: 10, height: 10))
        let subs = host.layer?.sublayers ?? []
        let isHostClass = subs.first.map { NSStringFromClass(type(of: $0)) == "CALayerHost" } ?? false
        let initialID = (subs.first?.value(forKey: "contextId") as? NSNumber)?.uint32Value
        host.contextID = 43
        let updatedID = (subs.first?.value(forKey: "contextId") as? NSNumber)?.uint32Value
        ok(subs.count == 1 && isHostClass && initialID == 42 && updatedID == 43
           && host.hitTest(NSPoint(x: 5, y: 5)) == nil,
           "surfaces.hostLayer (count=\(subs.count) init=\(String(describing: initialID)) upd=\(String(describing: updatedID)))")
    }

    @MainActor static func api() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let name = "test.ggisland.\(getpid()).api.client"
        let srv1 = TestServer(names: [name])
        var srv1Stopped = false
        defer {
            if !srv1Stopped { srv1.stop() }
            IslandActivity.transportNames = nil
        }

        IslandActivity.transportNames = [name]
        let act = IslandActivity(
            kind: "demo",
            compactLeading: { Text("a") },
            compactTrailing: { Text("b") },
            minimal: { Text("c") },
            expanded: { Text("d").frame(width: 200, height: 60) }
        )

        // startRegisters
        let started = act.start()
        var registered: ClientActivity?
        srv1.onServer { registered = srv1.registry.activities.first }
        let allFourNonZero = registered.map { a in
            ActivityVariant.allCases.allSatisfy { (a.surfaces[$0]?.contextID ?? 0) != 0 }
        } ?? false
        ok(started && registered != nil && registered?.surfaces.count == 4 && allFourNonZero,
           "api.startRegisters (started=\(started) count=\(registered?.surfaces.count ?? 0))")

        // tapDelivered
        var gotTap: (ActivityVariant, CGPoint)?
        act.onTap = { v, p in gotTap = (v, p) }
        if let cid = registered?.id {
            srv1.onServer {
                srv1.registry.reportTap(activityID: cid, variant: .expanded, point: CGPoint(x: 24, y: 18))
            }
        }
        let tapDeadline = Date().addingTimeInterval(1.0)
        while Date() < tapDeadline && gotTap == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        ok(gotTap?.0 == .expanded && gotTap?.1 == CGPoint(x: 24, y: 18), "api.tapDelivered (\(String(describing: gotTap)))")

        // hostRestart (Review Focus 1): stop srv1, start fresh srv2 on same name (posts activityHostReadyNotification).
        srv1.stop()
        srv1Stopped = true
        let srv2 = TestServer(names: [name])
        defer { srv2.stop() }
        var reRegistered = false
        let restartDeadline = Date().addingTimeInterval(2.0)
        while Date() < restartDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            srv2.onServer { reRegistered = srv2.registry.activities.count == 1 && srv2.registry.activities[0].surfaces.count == 4 }
            if reRegistered { break }
        }
        ok(reRegistered, "api.hostRestart")

        // endRemoves
        act.end()
        var emptyAfterEnd = false
        srv2.onServer { emptyAfterEnd = srv2.registry.activities.isEmpty }
        ok(emptyAfterEnd, "api.endRemoves")

        // absent
        IslandActivity.transportNames = ["nobody.ggisland.api"]
        let t0 = Date()
        let avail = IslandActivityKit.isAvailable
        let act2 = IslandActivity(
            kind: "demo",
            compactLeading: { Text("a") },
            compactTrailing: { Text("b") },
            minimal: { Text("c") },
            expanded: { Text("d") }
        )
        let startedAbsent = act2.start()
        let elapsed = Date().timeIntervalSince(t0)
        ok(!avail && !startedAbsent && elapsed < 1.5, "api.absent (avail=\(avail) started=\(startedAbsent) dt=\(elapsed))")
    }
}
