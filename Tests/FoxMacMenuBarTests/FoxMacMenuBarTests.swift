import Foundation
import XCTest
@testable import FoxMacMenuBar

final class FoxMacMenuBarTests: XCTestCase {
    func testPowerFormatterCompactAutoUnits() {
        XCTAssertEqual(PowerFormatter.formatCompact(0), "0 W")
        XCTAssertEqual(PowerFormatter.formatCompact(420), "420 W")
        XCTAssertEqual(PowerFormatter.formatCompact(999), "999 W")
        XCTAssertEqual(PowerFormatter.formatCompact(1000), "1.0 kW")
        XCTAssertEqual(PowerFormatter.formatCompact(2450), "2.5 kW")
        XCTAssertEqual(PowerFormatter.formatCompact(2410), "2.4 kW")
        XCTAssertEqual(PowerFormatter.formatCompact(-150), "-150 W")
        XCTAssertEqual(PowerFormatter.formatCompact(-1250), "-1.2 kW")
    }

    func testDecodeStatePriority() {
        XCTAssertEqual(FoxRegisterMap.decodeState(status1: 0x0044, status3: 0x0001), "Fault")
        XCTAssertEqual(FoxRegisterMap.decodeState(status1: 0x0004, status3: 0x0001), "Off Grid")
        XCTAssertEqual(FoxRegisterMap.decodeState(status1: 0x0004, status3: 0x0000), "On Grid")
        XCTAssertEqual(FoxRegisterMap.decodeState(status1: 0x0002, status3: 0x0000), "Checking")
        XCTAssertEqual(FoxRegisterMap.decodeState(status1: 0x0001, status3: 0x0000), "Standby")
        XCTAssertEqual(FoxRegisterMap.decodeState(status1: 0x0000, status3: 0x0000), "Unknown")
    }

    func testDecodeFaults() {
        XCTAssertEqual(FoxRegisterMap.decodeFaults(word0: 0, word1: 0, word2: 0), "none")
        XCTAssertEqual(
            FoxRegisterMap.decodeFaults(word0: 1 << 7, word1: 1 << 3, word2: 0),
            "Grid Lost Fault; Inverter Over-temperature Fault"
        )
        XCTAssertEqual(
            FoxRegisterMap.decodeFaults(word0: 1 << 3, word1: 0, word2: 0),
            "unknown bit 3 in word 0"
        )
    }

    func testModbusRequestEncoding() {
        // Read 3 registers starting at 31014 (0x7926), unit 247 (0xF7), txId 3
        let frame = ModbusTCPCodec.buildReadHoldingRequest(
            transactionId: 3,
            unitId: 247,
            startAddress: 31014,
            quantity: 3
        )
        XCTAssertEqual(
            Array(frame),
            [0x00, 0x03, 0x00, 0x00, 0x00, 0x06, 0xF7, 0x03, 0x79, 0x26, 0x00, 0x03]
        )
    }

    func testModbusResponseDecodingAndSignedValues() throws {
        // MBAP header: txId=3, proto=0, len=9 (1 unitId + 8 PDU bytes), unitId=247
        let header = Data([0x00, 0x03, 0x00, 0x00, 0x00, 0x09, 0xF7])
        let (txId, pduLen) = try ModbusTCPCodec.parseMBAPHeader(header)
        XCTAssertEqual(txId, 3)
        XCTAssertEqual(pduLen, 8)

        // PDU: fn=0x03, byteCount=6, regs = [-450 (0xFE3E), 0, 1280 (0x0500)]
        let pdu = Data([0x03, 0x06, 0xFE, 0x3E, 0x00, 0x00, 0x05, 0x00])
        let regs = try ModbusTCPCodec.parseReadHoldingPDU(pdu, expectedCount: 3)
        XCTAssertEqual(regs.count, 3)
        XCTAssertEqual(FoxRegisterMap.asInt16(regs[0]), -450)
        XCTAssertEqual(FoxRegisterMap.asInt16(regs[2]), 1280)
    }

    func testModbusExceptionDecoding() {
        let pdu = Data([0x83, 0x02]) // Illegal Data Address
        XCTAssertThrowsError(try ModbusTCPCodec.parseReadHoldingPDU(pdu, expectedCount: 1)) { error in
            XCTAssertEqual(error as? ModbusTCPError, .modbusException(code: 0x02))
        }
    }

    func testESP32StatusDecoding() throws {
        let json = """
        {"hasReading":true,"lastPollOk":true,"powerOk":true,"gridOk":true,\
        "pv1Volts":245.3,"pv1Amps":9.85,"pv1Watts":2416,\
        "gridNetWatts":1566,"gridImportWatts":0,"gridExportWatts":1566,"loadWatts":850,\
        "state":"On Grid","rawStatus":"status1=0x0004 status3=0x0000","faults":"none",\
        "lastError":"","target":"192.168.1.50:502 (unit 247)","espIp":"192.168.1.88","ageSec":2}
        """.data(using: .utf8)!

        let reading = try ESP32StatusClient.decodeReading(from: json, fallbackTarget: "fox-monitor.local")
        XCTAssertEqual(reading.pv1Watts, 2416)
        XCTAssertEqual(reading.loadWatts, 850)
        XCTAssertEqual(reading.gridExportWatts, 1566)
        XCTAssertEqual(reading.state, "On Grid")
        XCTAssertEqual(reading.faults, "none")
        XCTAssertEqual(reading.sourceLabel, "ESP32")
    }

    func testESP32URLNormalization() throws {
        XCTAssertEqual(
            try ESP32StatusClient.buildStatusURL(from: "fox-monitor.local").absoluteString,
            "http://fox-monitor.local/api/status"
        )
        XCTAssertEqual(
            try ESP32StatusClient.buildStatusURL(from: "http://192.168.1.88/").absoluteString,
            "http://192.168.1.88/api/status"
        )
        XCTAssertEqual(
            try ESP32StatusClient.buildStatusURL(from: "http://192.168.1.88/api/status").absoluteString,
            "http://192.168.1.88/api/status"
        )
    }

    @MainActor
    func testMonitorOfflineStateTransitions() {
        let suiteName = "FoxMacMenuBarTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let monitor = InverterMonitor(settings: settings, autoStart: false)

        // Unconfigured -> Setup, not offline
        XCTAssertFalse(settings.isConfigured)
        XCTAssertFalse(monitor.isOffline)
        XCTAssertEqual(monitor.menuBarTitle, "Setup")

        // Configured, initial poll in progress -> connecting, not offline yet
        settings.inverterIp = "192.168.1.50"
        monitor.isPolling = true
        monitor.lastPollAttempt = Date()
        XCTAssertFalse(monitor.isOffline)

        // First poll fails -> offline (and stays offline while retrying)
        monitor.lastError = "Connection timed out"
        monitor.isPolling = false
        XCTAssertTrue(monitor.isOffline)
        XCTAssertEqual(monitor.menuBarTitle, "Offline")

        monitor.isPolling = true
        XCTAssertTrue(monitor.isOffline)

        // Fresh reading arrives -> online
        monitor.isPolling = false
        monitor.lastError = nil
        monitor.reading = InverterReading(
            pv1Volts: 245.0,
            pv1Amps: 10.0,
            pv1Watts: 2450,
            powerOk: true,
            gridNetWatts: 1600,
            gridImportWatts: 0,
            gridExportWatts: 1600,
            loadWatts: 850,
            gridOk: true,
            status1: 0x0004,
            status3: 0x0000,
            state: "On Grid",
            faults: "none",
            sourceLabel: "Modbus TCP",
            targetLabel: "192.168.1.50:502",
            timestamp: Date(),
            partialWarning: nil
        )
        XCTAssertFalse(monitor.isOffline)
        XCTAssertEqual(monitor.menuBarTitle, "2.5 kW  850 W")

        // Reading becomes stale -> offline
        monitor.reading?.timestamp = Date().addingTimeInterval(-60)
        XCTAssertTrue(monitor.isStale)
        XCTAssertTrue(monitor.isOffline)
        XCTAssertEqual(monitor.menuBarTitle, "Offline")
    }

    func testMenuBarImageRendererBadges() {
        let setupImg = MenuBarImageRenderer.render(mode: .setup)
        XCTAssertTrue(setupImg.isTemplate)
        XCTAssertEqual(setupImg.size.height, 22)

        let onlineImg = MenuBarImageRenderer.render(mode: .reading(solarText: "2.4 kW", loadText: "850 W"))
        XCTAssertTrue(onlineImg.isTemplate)
        XCTAssertEqual(onlineImg.size.height, 22)

        let offlineImg = MenuBarImageRenderer.render(mode: .offline)
        XCTAssertFalse(offlineImg.isTemplate)
        XCTAssertEqual(offlineImg.size.height, 22)
        XCTAssertGreaterThan(offlineImg.size.width, 40)
        XCTAssertEqual(offlineImg.accessibilityDescription, "Fox Solar Monitor Offline")

        let standbyImg = MenuBarImageRenderer.render(mode: .standby)
        XCTAssertFalse(standbyImg.isTemplate)
        XCTAssertEqual(standbyImg.size.height, 22)
        XCTAssertGreaterThan(standbyImg.size.width, 40)
        XCTAssertEqual(standbyImg.accessibilityDescription, "Fox Solar Monitor Standby")
    }

    private func makeReading(
        pv1Volts: Double,
        pv1Watts: Int,
        loadWatts: Int = 450,
        state: String,
        gridOk: Bool = true,
        powerOk: Bool = true,
        timestamp: Date,
        partialWarning: String? = nil
    ) -> InverterReading {
        InverterReading(
            pv1Volts: pv1Volts,
            pv1Amps: pv1Volts > 0 ? Double(pv1Watts) / pv1Volts : 0,
            pv1Watts: pv1Watts,
            powerOk: powerOk,
            gridNetWatts: pv1Watts - loadWatts,
            gridImportWatts: max(0, loadWatts - pv1Watts),
            gridExportWatts: max(0, pv1Watts - loadWatts),
            loadWatts: loadWatts,
            gridOk: gridOk,
            status1: nil,
            status3: nil,
            state: state,
            faults: "none",
            sourceLabel: "Modbus TCP",
            targetLabel: "192.168.1.50:502",
            timestamp: timestamp,
            partialWarning: partialWarning
        )
    }

    func testWakeupStabilizerNightVsMorningLoopAndSolarExit() {
        var stabilizer = WakeupStabilizer()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 1. Nighttime: dark Standby at 0 V measuring grid load -> stays live (not wakeup standby)
        stabilizer.recordSuccess(makeReading(pv1Volts: 0, pv1Watts: 0, loadWatts: 420, state: "Standby", timestamp: t0), at: t0)
        XCTAssertFalse(stabilizer.isWakeupStandby)

        // 2. Dawn: PV rises above 75 V while inverter is in Standby / Checking -> enters wakeup standby
        let t1 = t0.addingTimeInterval(30)
        stabilizer.recordSuccess(makeReading(pv1Volts: 82.0, pv1Watts: 0, state: "Standby", timestamp: t1), at: t1)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        // 3. Brief On Grid at 5 W then inverter reboots (poll fails) -> stays locked in standby
        let t2 = t1.addingTimeInterval(30)
        stabilizer.recordSuccess(makeReading(pv1Volts: 85.0, pv1Watts: 5, state: "On Grid", timestamp: t2), at: t2)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        let t3 = t2.addingTimeInterval(15)
        stabilizer.recordFailure(at: t3)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        // 4. Sunlight arrives: 3 consecutive polls >= 30 W on grid -> exits standby cleanly
        let t4 = t3.addingTimeInterval(20)
        stabilizer.recordSuccess(makeReading(pv1Volts: 210.0, pv1Watts: 35, state: "On Grid", timestamp: t4), at: t4)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        let t5 = t4.addingTimeInterval(5)
        stabilizer.recordSuccess(makeReading(pv1Volts: 215.0, pv1Watts: 42, state: "On Grid", timestamp: t5), at: t5)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        let t6 = t5.addingTimeInterval(5)
        stabilizer.recordSuccess(makeReading(pv1Volts: 220.0, pv1Watts: 50, state: "On Grid", timestamp: t6), at: t6)
        XCTAssertFalse(stabilizer.isWakeupStandby)
    }

    func testWakeupStabilizerExitsAfterSustainedOnGridOnOvercastMorning() {
        var stabilizer = WakeupStabilizer()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        stabilizer.recordSuccess(makeReading(pv1Volts: 84.0, pv1Watts: 0, state: "Checking", timestamp: t0), at: t0)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        // Continuously On Grid at only 15 W for 85s -> still stabilizing
        let t1 = t0.addingTimeInterval(5)
        stabilizer.recordSuccess(makeReading(pv1Volts: 150.0, pv1Watts: 15, state: "On Grid", timestamp: t1), at: t1)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        let t2 = t1.addingTimeInterval(85)
        stabilizer.recordSuccess(makeReading(pv1Volts: 155.0, pv1Watts: 18, state: "On Grid", timestamp: t2), at: t2)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        // Crosses 90s continuous On Grid -> exits standby
        let t3 = t1.addingTimeInterval(95)
        stabilizer.recordSuccess(makeReading(pv1Volts: 158.0, pv1Watts: 18, state: "On Grid", timestamp: t3), at: t3)
        XCTAssertFalse(stabilizer.isWakeupStandby)
    }

    func testWakeupStabilizerReturnsToNightMonitoringWhenDarkAgain() {
        var stabilizer = WakeupStabilizer()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        stabilizer.recordSuccess(makeReading(pv1Volts: 82.0, pv1Watts: 0, state: "Standby", timestamp: t0), at: t0)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        // Drops below 65 V in Standby for 2 consecutive polls -> resumes normal night display
        let t1 = t0.addingTimeInterval(10)
        stabilizer.recordSuccess(makeReading(pv1Volts: 40.0, pv1Watts: 0, loadWatts: 500, state: "Standby", timestamp: t1), at: t1)
        XCTAssertTrue(stabilizer.isWakeupStandby)

        let t2 = t1.addingTimeInterval(5)
        stabilizer.recordSuccess(makeReading(pv1Volts: 20.0, pv1Watts: 0, loadWatts: 500, state: "Standby", timestamp: t2), at: t2)
        XCTAssertFalse(stabilizer.isWakeupStandby)
    }

    @MainActor
    func testMonitorWakeupStandbyGracePeriodAndOfflineEscalation() {
        let suiteName = "FoxMacMenuBarTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.inverterIp = "192.168.1.50"
        let monitor = InverterMonitor(settings: settings, autoStart: false)

        // Morning wake-up enters Standby
        let now = Date()
        monitor.applyPollSuccess(makeReading(pv1Volts: 85.0, pv1Watts: 0, state: "Standby", timestamp: now), at: now)
        XCTAssertTrue(monitor.isWakeupStandby)
        XCTAssertFalse(monitor.isOffline)
        XCTAssertEqual(monitor.menuBarDisplayMode, .standby)

        // 35s reboot dropout (past normal 20s stale threshold, within 90s wake-up grace) -> stays Standby
        monitor.reading?.timestamp = Date().addingTimeInterval(-35)
        monitor.applyPollFailure("Connection timed out")
        XCTAssertTrue(monitor.isWakeupStandby)
        XCTAssertFalse(monitor.isOffline)
        XCTAssertEqual(monitor.menuBarDisplayMode, .standby)

        // > 90s unreachable -> escalates to Offline
        monitor.reading?.timestamp = Date().addingTimeInterval(-100)
        XCTAssertTrue(monitor.isOffline)
        XCTAssertEqual(monitor.menuBarDisplayMode, .offline)
    }
}
