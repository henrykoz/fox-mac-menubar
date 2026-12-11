import Foundation

/// Tracks the Fox ESS inverter's morning low-light wake-up / 60-second restart loop
/// so the menu bar calmly shows `Standby` instead of flickering or presenting
/// unreliable power readings while the inverter hunts for enough sunlight.
///
/// Design goals:
/// - **Nighttime stays live**: when dark (`pv1Volts < 65 V`), the inverter stays online
///   in `Standby` and accurately measures house consumption — do NOT suppress readings.
/// - **Morning wake-up enters Standby**: once PV voltage rises to the ~80 V wake-up band
///   (`>= 75 V`) while the inverter is not stably grid-tied (`Standby` / `Checking` /
///   `Unknown`), or if it enters self-check / drops a poll in that low-light band,
///   latch into wake-up standby.
/// - **Hysteresis out of Standby**: only resume live readings once the inverter either:
///   1. Produces sustained solar power (`>= 30 W` for 3 consecutive fresh `On Grid` polls),
///   2. Stays continuously `On Grid` with valid readings for `>= 90 s` (longer than one
///      60-second restart cycle), or
///   3. Returns to dark nighttime steady standby (`pv1Volts < 65 V` for 2 consecutive polls).
struct WakeupStabilizer: Sendable {
    static let pvWakeVoltageEnter: Double = 75.0
    static let pvWakeVoltageExit: Double = 65.0
    static let stableSolarWatts: Int = 30
    static let stableSolarPollsRequired: Int = 3
    static let stableOnGridDuration: TimeInterval = 90
    static let stableDarkPollsRequired: Int = 2
    static let wakeupOfflineGraceDuration: TimeInterval = 90
    static let maxFreshReadingAge: TimeInterval = 15

    private(set) var isWakeupStandby: Bool = false

    private var onGridSince: Date?
    private var stableSolarPolls: Int = 0
    private var darkHealthyPolls: Int = 0
    private var lastPv1Volts: Double = 0
    private var lastPv1Watts: Int = 0

    mutating func reset() {
        isWakeupStandby = false
        onGridSince = nil
        stableSolarPolls = 0
        darkHealthyPolls = 0
        lastPv1Volts = 0
        lastPv1Watts = 0
    }

    mutating func recordSuccess(_ reading: InverterReading, at now: Date = Date()) {
        lastPv1Volts = reading.pv1Volts
        lastPv1Watts = reading.pv1Watts

        let isFresh = now.timeIntervalSince(reading.timestamp) <= Self.maxFreshReadingAge
        let hasWarning = (reading.partialWarning?.isEmpty == false)
        let isGridState = (reading.state == "On Grid" || reading.state == "Off Grid")
        let isCheckingOrUnknown = (reading.state == "Checking" || reading.state == "Unknown")
        let isStandbyState = (reading.state == "Standby")
        let isGridHealthy = isGridState && reading.gridOk && reading.powerOk && isFresh && !hasWarning
        let isInLowLightWakeBand = reading.pv1Volts >= Self.pvWakeVoltageEnter && reading.pv1Watts < Self.stableSolarWatts

        if !isWakeupStandby {
            // Enter wake-up standby if:
            // 1. Inverter is explicitly in self-check / unknown boot state, OR
            // 2. PV voltage has crossed the wake-up threshold while inverter is still in Standby, OR
            // 3. A partial/warning read occurs while in the low-light wake-up voltage band.
            if isCheckingOrUnknown {
                enterStandby()
            } else if isStandbyState && reading.pv1Volts >= Self.pvWakeVoltageEnter {
                enterStandby()
            } else if isInLowLightWakeBand && (!reading.gridOk || !reading.powerOk || hasWarning) {
                enterStandby()
            }
            return
        }

        // Currently in wake-up standby — check exit conditions.
        if isGridHealthy {
            darkHealthyPolls = 0
            if onGridSince == nil {
                onGridSince = now
            }
            if reading.pv1Watts >= Self.stableSolarWatts {
                stableSolarPolls += 1
            } else {
                stableSolarPolls = 0
            }

            let sustainedOnGrid = onGridSince.map { now.timeIntervalSince($0) >= Self.stableOnGridDuration } ?? false
            if stableSolarPolls >= Self.stableSolarPollsRequired || sustainedOnGrid {
                exitStandby()
            }
            return
        }

        // Not stably grid-tied; reset On Grid stabilization progress.
        onGridSince = nil
        stableSolarPolls = 0

        // Return to normal nighttime monitoring once light fades back below the wake-up band.
        if isStandbyState && reading.pv1Volts < Self.pvWakeVoltageExit && reading.gridOk && isFresh && !hasWarning {
            darkHealthyPolls += 1
            if darkHealthyPolls >= Self.stableDarkPollsRequired {
                exitStandby()
            }
        } else {
            darkHealthyPolls = 0
        }
    }

    mutating func recordFailure(at now: Date = Date()) {
        _ = now
        if isWakeupStandby {
            // Inverter dropped again during a restart cycle; restart stabilization counters.
            onGridSince = nil
            stableSolarPolls = 0
            darkHealthyPolls = 0
        } else if lastPv1Volts >= Self.pvWakeVoltageEnter && lastPv1Watts < Self.stableSolarWatts {
            // Poll failed while in the low-light wake-up band (likely the inverter restarting).
            enterStandby()
        }
    }

    private mutating func enterStandby() {
        isWakeupStandby = true
        onGridSince = nil
        stableSolarPolls = 0
        darkHealthyPolls = 0
    }

    private mutating func exitStandby() {
        isWakeupStandby = false
        onGridSince = nil
        stableSolarPolls = 0
        darkHealthyPolls = 0
    }
}
