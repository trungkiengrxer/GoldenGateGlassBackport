// Focus.framework actions use checked Intel Objective-C ABI. Tests inject an in-process manager, never the real service.
import AppKit
import ObjectiveC

final class FocusControls {
    static func compatibilityFailure(classes: GGClassLookup = NSClassFromString) -> String? {
        let manager: AnyClass? = classes("FCActivityManager")
        return ggMethodFailure(manager, "sharedActivityManager", "@16@0:8", classMethod: true)
            ?? ggMethodsFailure(manager, [
                ("activeActivity", "@16@0:8"), ("availableActivities", "@16@0:8"),
                ("lifetimeOfActivity:", "@24@0:8@16"),
                ("setActivity:active:reason:", "v36@0:8@16c24@28"),
                ("setActivity:active:withLifetime:reason:", "v44@0:8@16c24@28@36")])
            ?? ggMethodsFailure(classes("_FCActivity"), [
                ("activityIdentifier", "@16@0:8"), ("activityUniqueIdentifier", "@16@0:8")])
    }

    private let classes: GGClassLookup
    private let managerProvider: (() -> NSObject?)?
    private var captured: (activity: NSObject, identifier: String, uniqueIdentifier: NSObject, lifetime: NSObject?)?
    private(set) var revision: UInt64 = 0

    init(classes: @escaping GGClassLookup = NSClassFromString, manager: (() -> NSObject?)? = nil) {
        self.classes = classes
        managerProvider = manager
    }

    private func manager() -> NSObject? {
        guard Self.compatibilityFailure(classes: classes) == nil else { return nil }
        if let managerProvider { return managerProvider() }
        return (classes("FCActivityManager") as? NSObject.Type)?
            .perform(NSSelectorFromString("sharedActivityManager"))?.takeUnretainedValue() as? NSObject
    }

    private func object(_ target: NSObject, _ selector: String, argument: NSObject? = nil) -> NSObject? {
        target.perform(NSSelectorFromString(selector), with: argument)?.takeUnretainedValue() as? NSObject
    }

    /// Called for parsed observer events on the host's main queue. A queued stale On must not capture a different Focus.
    func observe(_ event: IslandEvent) {
        guard case let .focus(activity) = event else { return }
        revision &+= 1
        guard let activity else { return } // Off keeps the actual previous activity and its lifetime for restoration.
        captured = nil
        guard let manager = manager(), let current = object(manager, "activeActivity"),
              object(current, "activityIdentifier") as? String == activity.identifier,
              let uniqueIdentifier = object(current, "activityUniqueIdentifier") else { return }
        captured = (current, activity.identifier, uniqueIdentifier, object(manager, "lifetimeOfActivity:", argument: current))
    }

    /// True means the void setter was dispatched, not that Focus changed. Only the observer updates the banner.
    @discardableResult
    func toggle(activity: FocusActivity, isOn: Bool, mode: LockScreenMode) -> Bool {
        guard Thread.isMainThread, !mode.shouldHideIsland,
              let captured, captured.identifier == activity.identifier, let manager = manager() else { return false }
        let current = object(manager, "activeActivity")
        if isOn {
            // FCActivityManager's public getters return deep copies, so pointer equality is never an identity check.
            guard let current, object(current, "activityUniqueIdentifier") == captured.uniqueIdentifier,
                  object(current, "activityIdentifier") as? String == captured.identifier else { return false }
            let lifetime = object(manager, "lifetimeOfActivity:", argument: current)
            guard lifetime == captured.lifetime else { return false }
            typealias Set = @convention(c) (AnyObject, Selector, AnyObject?, Int8, NSString) -> Void
            let selector = NSSelectorFromString("setActivity:active:reason:")
            // Intel resolves this activity and rejects a stale target in _deactivateActivity:reason:.
            // Unlike the 27.3 nil/global path, it cannot intentionally deactivate a different newly active Focus.
            unsafeBitCast(manager.method(for: selector), to: Set.self)(manager, selector, captured.activity, 0, "ControlCenter")
        } else {
            guard current == nil,
                  let available = object(manager, "availableActivities") as? [NSObject],
                  available.contains(where: { object($0, "activityUniqueIdentifier") == captured.uniqueIdentifier }) else { return false }
            if let lifetime = captured.lifetime {
                typealias Set = @convention(c) (AnyObject, Selector, AnyObject?, Int8, AnyObject?, NSString) -> Void
                let selector = NSSelectorFromString("setActivity:active:withLifetime:reason:")
                unsafeBitCast(manager.method(for: selector), to: Set.self)(manager, selector, captured.activity, 1, lifetime, "ControlCenter")
            } else {
                typealias Set = @convention(c) (AnyObject, Selector, AnyObject?, Int8, NSString) -> Void
                let selector = NSSelectorFromString("setActivity:active:reason:")
                unsafeBitCast(manager.method(for: selector), to: Set.self)(manager, selector, captured.activity, 1, "ControlCenter")
            }
        }
        return true
    }
}

/// Release-matched Focus controls, shared by primary and secondary displays. Coordinates are content top-left.
struct FocusPointerState {
    enum Outcome { case none, expand, collapse, toggle }
    private struct Press {
        var activity: FocusActivity
        var isOn: Bool
        var expanded: Bool
        var revision: UInt64
        var point: CGPoint
        var onButton: Bool
    }
    private var press: Press?
    mutating func cancel() { press = nil }

    mutating func handle(phase: IslandPanel.DragPhase, point: CGPoint, activity: FocusActivity, isOn: Bool,
                         expanded: Bool, revision: UInt64, buttonFrame: CGRect) -> Outcome {
        if phase == .began {
            press = Press(activity: activity, isOn: isOn, expanded: expanded, revision: revision, point: point,
                          onButton: expanded && buttonFrame.contains(point))
            return .none
        }
        guard let press, press.activity == activity, press.isOn == isOn, press.expanded == expanded,
              press.revision == revision,
              hypot(point.x - press.point.x, point.y - press.point.y) <= PanMetrics.startSideDeadZone,
              !press.onButton || buttonFrame.contains(point) else { cancel(); return .none }
        guard phase == .ended else { return .none }
        cancel()
        if !expanded { return .expand }
        return press.onButton ? .toggle : .collapse
    }
}
