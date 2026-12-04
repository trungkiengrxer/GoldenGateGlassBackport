// Generic, window-free microphone ownership and wire compatibility contracts.
import Foundation

@main enum MicrophoneClientTests {
    static var failures = 0
    static func check(_ value: Bool, _ name: String) {
        print("\(value ? "OK  " : "FAIL") microphoneClient.\(name)")
        if !value { failures += 1 }
    }

    static func main() {
        check(mediaActivities(camera: [], mic: ["test.recorder"], screen: []) == [.av(.mic)], "noClientUsesGenericMic")
        check(mediaActivities(camera: [], mic: ["test.recorder"], screen: [],
                              replacingMicrophoneBundles: ["test.recorder"]).isEmpty, "ownClientReplacesMic")
        check(mediaActivities(camera: [], mic: ["test.recorder", "test.call"], screen: [],
                              replacingMicrophoneBundles: ["test.recorder"]) == [.av(.mic)], "otherMicRemains")
        check(mediaActivities(camera: ["test.recorder"], mic: ["test.recorder"], screen: [],
                              replacingMicrophoneBundles: ["test.recorder"]) == [.av(.camera)], "cameraRemains")
        check(privacyKinds(camera: [], mic: ["test.recorder"], screen: [], systemAudio: []) == [.microphone], "privacyDotRemains")
        let metrics = HostMetrics(compactMaxWidth: 112, compactHeight: 34, minimalMaxWidth: 45,
                                  minimalHeight: 34, expandedMaxWidth: 408)
        let registry = ActivityRegistry { metrics }
        let hello = HelloRequest(version: 1, pid: 12345, bundleID: "test.recorder")
        let reply = decodeActivity(HelloReply.self, registry.handle(ActivityMessage.hello.rawValue, encodeActivity(hello))!)!
        var start = StartRequest(token: reply.token, activityID: "record", kind: "recording", priority: .standard,
                                 surfaces: ["minimal": ActivitySurface(contextID: 1, width: 35, height: 15)])
        check(decodeActivity(StartRequest.self, encodeActivity(start))?.replacesMicrophoneActivity == nil, "legacyWireDefaultsToNil")
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(start))
        check(registry.activities.first?.replacesMicrophoneActivity == false, "legacyClientKeepsMic")
        start.replacesMicrophoneActivity = true
        check(decodeActivity(StartRequest.self, encodeActivity(start)) == start, "replacementWireRoundTrip")
        _ = registry.handle(ActivityMessage.start.rawValue, encodeActivity(start))
        check(registry.activities.first?.replacesMicrophoneActivity == true, "replacementStored")
        let update = UpdateRequest(token: reply.token, activityID: start.activityID, surfaces: start.surfaces)
        _ = registry.handle(ActivityMessage.update.rawValue, encodeActivity(update))
        check(registry.activities.first?.replacesMicrophoneActivity == true, "surfaceUpdatePreservesReplacement")
        registry.clientDied(pid: 12345)
        check(registry.activities.isEmpty, "deadClientRestoresMic")
        exit(failures == 0 ? 0 : 1)
    }
}
