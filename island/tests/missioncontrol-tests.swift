import AppKit

@main enum MissionControlTests {
    static var failures = 0
    static func check(_ value: Bool, _ name: String) {
        print("\(value ? "OK  " : "FAIL") missionControl.\(name)")
        if !value { failures += 1 }
    }

    static func main() {
        let all: Set<ActivityVariant> = [.expanded, .compactLeading, .minimal]
        let requested = ActivityMode.expanded
        check(MissionControlPolicy.effectiveMode(requested: requested, surfaces: all, inExpose: true) == .compact,
              "expandedUsesSupportedCompact")
        check(MissionControlPolicy.effectiveMode(requested: requested, surfaces: [.expanded, .compactTrailing], inExpose: true) == .compact,
              "trailingOnlyCompactIsSupported")
        check(MissionControlPolicy.effectiveMode(requested: requested, surfaces: [.expanded, .minimal], inExpose: true) == .minimal,
              "expandedUsesMinimalWithoutCompact")
        check(MissionControlPolicy.effectiveMode(requested: requested, surfaces: [.expanded], inExpose: true) == .hidden,
              "expandedOnlyHiddenTemporarily")
        check(MissionControlPolicy.effectiveMode(requested: requested, surfaces: [.expanded], inExpose: false) == .expanded,
              "exitOrCancellationRestoresRequest")
        check(MissionControlPolicy.effectiveMode(requested: .minimal, surfaces: all, inExpose: true) == .minimal,
              "minimalRemainsEligible")
        check(MissionControlPolicy.effectiveMode(requested: .compact, surfaces: all, inExpose: true) == .compact,
              "compactRemainsEligible")
        check(MissionControlPolicy.effectiveMode(requested: .compact, surfaces: [.minimal], inExpose: false) == .minimal,
              "missingCompactUsesActualMinimalSurface")
        check(MissionControlPolicy.effectiveMode(requested: .expanded, surfaces: all, inExpose: true, isAV: true) == .minimal,
              "expandedAVUsesMinimal")
        check(MissionControlPolicy.effectiveMode(requested: .hidden, surfaces: all, inExpose: true) == .hidden,
              "doesNotResurrectHiddenActivity")
        let dock: Int32 = 321
        func state(_ advisory: UInt64, pid: Int32 = dock) -> UInt64 { UInt64(UInt32(pid)) << 32 | advisory }
        check(MissionControlObserver.decode(state(0), dockPID: dock) == false, "producerRestartClearsExpose")
        for advisory: UInt64 in [1, 2, 3] {
            check(MissionControlObserver.decode(state(advisory), dockPID: dock) == true, "exposeAdvisory.\(advisory)")
        }
        check(MissionControlObserver.decode(state(4), dockPID: dock) == false, "finishedExitRestoresContent")
        check(MissionControlObserver.decode(state(2), dockPID: dock) == true, "cancelledExitReturnsToSettledExpose")
        check(MissionControlObserver.decode(state(4), dockPID: dock) == false, "cancelledEntryRestoresContent")
        for advisory: UInt64 in [5, 6, 7, 8, 9, 10, UInt64(UInt32.max)] {
            check(MissionControlObserver.decode(state(advisory), dockPID: dock) == nil, "unrelatedAdvisoryIgnored.\(advisory)")
        }
        check(MissionControlObserver.decode(0, dockPID: dock) == nil, "missingProducerRejected")
        check(MissionControlObserver.decode(state(1, pid: 123), dockPID: dock) == nil, "deadProducerRejected")
        check(MissionControlObserver.decode(state(1), dockPID: nil) == nil, "absentDockRejected")
        exit(failures == 0 ? 0 : 1)
    }
}
