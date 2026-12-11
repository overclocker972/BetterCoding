import Testing
@testable import Core

@Suite("Mode économie")
struct EnergyPolicyTests {
    @Test func automaticRunsOnMainsPower() {
        #expect(EnergyPolicy.pauseReason(mode: .automatic, conditions: EnergyConditions()) == nil)
    }

    @Test func automaticPausesOnBatteryHeatAndLowPower() {
        #expect(EnergyPolicy.pauseReason(mode: .automatic, conditions: .init(onBattery: true)) == .batteryPower)
        #expect(EnergyPolicy.pauseReason(mode: .automatic, conditions: .init(thermalPressure: true)) == .thermalPressure)
        #expect(EnergyPolicy.pauseReason(mode: .automatic, conditions: .init(lowPowerMode: true)) == .lowPowerMode)
    }

    @Test func lowPowerModeIsReportedFirst() {
        let all = EnergyConditions(onBattery: true, lowPowerMode: true, thermalPressure: true)
        #expect(EnergyPolicy.pauseReason(mode: .automatic, conditions: all) == .lowPowerMode)
    }

    @Test func alwaysAndNeverIgnoreConditions() {
        let all = EnergyConditions(onBattery: true, lowPowerMode: true, thermalPressure: true)
        #expect(EnergyPolicy.pauseReason(mode: .always, conditions: EnergyConditions()) == .alwaysPaused)
        #expect(EnergyPolicy.pauseReason(mode: .never, conditions: all) == nil)
    }
}
