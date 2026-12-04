// Maintained historical I13 stop ABI regressions; the implementation fixture is never shipped.
// Expected values come from docs/multi-build/island.tsv; tests never mutate host power settings or start XPC runs.
import Foundation
import ObjectiveC

@objc private protocol TestLNActionInit {
    func initWithIdentifier(_ i: String, mangledTypeName m: String, openAppWhenRun o: Bool, parameters p: [AnyObject]) -> AnyObject?
}

@objc private protocol TestLinkRunnerInit {
    func initWithLinkAction(_ a: AnyObject, bundleIdentifier b: String, runSource s: Int64) -> AnyObject?
}

@objc private protocol TestRunnerInspect {
    func linkRunnerClientRunSource() -> Int64
    func runRequest() -> AnyObject?
    func runSource() -> String?
}

enum ContractsTests {
    private static var capturedRunSource: Int64 = -1
    private static var capturedBundleID: String?
    private static var capturedDelegate: AnyObject?
    private static var capturedStartCount = 0

    private static func ok(_ c: Bool, _ name: String) { expect(c, "contracts." + name) }

    static func voiceMemosStop() {
        dlopen("/System/Library/PrivateFrameworks/LinkServices.framework/LinkServices", RTLD_NOW)
        dlopen("/System/Library/PrivateFrameworks/WorkflowKit.framework/WorkflowKit", RTLD_NOW)

        let initSel = NSSelectorFromString("initWithLinkAction:bundleIdentifier:runSource:")
        let delSel = NSSelectorFromString("setDelegate:")
        let startSel = NSSelectorFromString("start")
        guard let runnerCls = NSClassFromString("WFLinkActionWorkflowRunnerClient"),
              let initM = class_getInstanceMethod(runnerCls, initSel),
              let delM = class_getInstanceMethod(runnerCls, delSel),
              let startM = class_getInstanceMethod(runnerCls, startSel) else {
            ok(false, "i13.voiceShortcutClientLoaded")
            return
        }

        // island.tsv WFLinkActionWorkflowRunnerClient.runSource.encoding: @40@0:8@16@24q32 (q = Int64).
        let encoding = method_getTypeEncoding(initM).map { String(cString: $0) }
        ok(encoding == "@40@0:8@16@24q32", "i13.realMethodEncoding (\(encoding ?? "nil"))")

        let origInit = method_getImplementation(initM)
        let origDel = method_getImplementation(delM)
        let origStart = method_getImplementation(startM)

        capturedRunSource = -1
        capturedBundleID = nil
        capturedDelegate = nil
        capturedStartCount = 0

        let fakeInit: @convention(c) (AnyObject, Selector, AnyObject, AnyObject, Int64) -> Unmanaged<AnyObject>? = { obj, _, _, bundle, runSource in
            ContractsTests.capturedRunSource = runSource
            ContractsTests.capturedBundleID = bundle as? String
            return Unmanaged.passRetained(obj)
        }
        let fakeDel: @convention(c) (AnyObject, Selector, AnyObject?) -> Void = { _, _, delegate in
            ContractsTests.capturedDelegate = delegate
        }
        let fakeStart: @convention(c) (AnyObject, Selector) -> Void = { _, _ in
            ContractsTests.capturedStartCount += 1
        }

        do {
            method_setImplementation(initM, unsafeBitCast(fakeInit, to: IMP.self))
            method_setImplementation(delM, unsafeBitCast(fakeDel, to: IMP.self))
            method_setImplementation(startM, unsafeBitCast(fakeStart, to: IMP.self))
            defer {
                method_setImplementation(initM, origInit)
                method_setImplementation(delM, origDel)
                method_setImplementation(startM, origStart)
            }

            VoiceMemosStopper.stop()
            ok(capturedBundleID == "com.apple.VoiceMemos", "i13.bundleIdentifier (\(capturedBundleID ?? "nil"))")
            ok(capturedRunSource == 0, "i13.runSourceInt64 (0x\(String(capturedRunSource, radix: 16)))")
            ok(capturedStartCount == 1, "i13.startsRunner (\(capturedStartCount))")

            if let stopper = capturedDelegate as? VoiceMemosStopper {
                stopper.workflowRunnerClient(NSObject(), didFinishRunningWorkflowWithError: nil, cancelled: false)
                capturedDelegate = nil
                VoiceMemosStopper.stop()
                ok(capturedStartCount == 2, "i13.delegateClearsRunning (\(capturedStartCount))")
                (capturedDelegate as? VoiceMemosStopper)?.workflowRunnerClient(NSObject(), didFinishRunningWorkflowWithError: nil, cancelled: true)
            } else {
                ok(false, "i13.delegateClearsRunning")
            }
        }

        // Verify real WFLinkActionWorkflowRunnerClient accepts Int64(0) without starting XPC.
        guard let lnCls = NSClassFromString("LNAction") as? NSObject.Type,
              let lnAlloc = lnCls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let action = unsafeBitCast(lnAlloc, to: TestLNActionInit.self)
                .initWithIdentifier("StopRecording", mangledTypeName: "10VoiceMemos13StopRecordingV", openAppWhenRun: false, parameters: []),
              let rcCls = runnerCls as? NSObject.Type,
              let rcAlloc = rcCls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let realRunner = unsafeBitCast(rcAlloc, to: TestLinkRunnerInit.self)
                .initWithLinkAction(action, bundleIdentifier: "com.apple.VoiceMemos", runSource: 0) as? NSObject else {
            ok(false, "i13.realRunnerAcceptsZero")
            return
        }
        let storedSource = unsafeBitCast(realRunner, to: TestRunnerInspect.self).linkRunnerClientRunSource()
        let reqSource = unsafeBitCast(realRunner, to: TestRunnerInspect.self).runRequest()
            .flatMap { unsafeBitCast($0, to: TestRunnerInspect.self).runSource() }
        ok(storedSource == 0 && reqSource == "unknown",
           "i13.realRunnerAcceptsZero (stored=\(storedSource), req=\(reqSource ?? "nil"))")
    }
}
