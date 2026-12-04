// Window-free I11 PowerSource.setLowPowerMode regression tests.
// Historical I13 assertions are maintained by the client tests in ggapp/tests.
import Foundation

enum ContractsTests {
    private static func ok(_ c: Bool, _ name: String) { expect(c, "contracts." + name) }
    static func run() { lowPowerMode() }

    static func lowPowerMode() {
        var calls: [(mode: String, source: String)] = []
        let fakeIOKit: (CFString, CFString) -> Int32 = { modeRef, sourceRef in
            let mode = modeRef as String, source = sourceRef as String
            calls.append((mode, source))
            let validMode = mode == "LowPowerMode" || mode == "Automatic"
            let validSource = source == "AC Power" || source == "Battery Power"
            return (validMode && validSource) ? 0 : Int32(bitPattern: 0xe00002c2)
        }
        ok(PowerSource.energyMode(lowPower: true) == "LowPowerMode", "i11.modeOn (\(PowerSource.energyMode(lowPower: true)))")
        ok(PowerSource.energyMode(lowPower: false) == "Automatic", "i11.modeOff (\(PowerSource.energyMode(lowPower: false)))")
        let onResult = PowerSource.setLowPowerMode(true, source: "Battery Power", setPreference: fakeIOKit)
        ok(onResult && calls.last.map { $0.mode == "LowPowerMode" && $0.source == "Battery Power" } == true,
           "i11.setOnBattery (\(String(describing: calls.last)))")
        let offResult = PowerSource.setLowPowerMode(false, source: "AC Power", setPreference: fakeIOKit)
        ok(offResult && calls.last.map { $0.mode == "Automatic" && $0.source == "AC Power" } == true,
           "i11.setOffAC (\(String(describing: calls.last)))")
        let defaultResult = PowerSource.setLowPowerMode(true, setPreference: fakeIOKit)
        ok(defaultResult && calls.last.map { $0.mode == "LowPowerMode" && ($0.source == "AC Power" || $0.source == "Battery Power") } == true,
           "i11.defaultSourceValid (\(String(describing: calls.last)))")
        let rejectResult = PowerSource.setLowPowerMode(true, source: "Battery Power", setPreference: { _, _ in Int32(bitPattern: 0xe00002c2) })
        ok(!rejectResult, "i11.invalidReturnFalse")
    }
}
