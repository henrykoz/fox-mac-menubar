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
}
