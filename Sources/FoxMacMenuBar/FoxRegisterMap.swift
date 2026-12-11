import Foundation

/// Fox ESS H1-5.0-E-G2 holding register map (FC 0x03).
/// Mirrors `fox-esp32-monitor/src/main.cpp` (nathanmarlor/foxess_modbus H1_G2_144).
enum FoxRegisterMap {
    // Status + faults + PV1 V/I contiguous block: 39063..39071 (9 registers)
    static let regStatus1: UInt16 = 39063
    static let regStatus3: UInt16 = 39065
    static let regFault0: UInt16 = 39067
    static let regFault1: UInt16 = 39068
    static let regFault2: UInt16 = 39069
    static let regPV1Volt: UInt16 = 39070   // signed int16, 0.1 V
    static let regPV1Curr: UInt16 = 39071   // signed int16, 0.01 A

    static let statusBlockStart: UInt16 = regStatus1
    static let statusBlockCount: UInt16 = 9

    // PV1 power: 39280 (1 register, signed int16, 1 W)
    static let regPV1Power: UInt16 = 39280

    // Grid CT + house load contiguous block: 31014..31016 (3 registers)
    static let regGridCT: UInt16 = 31014     // signed int16, 1 W (>0 export, <0 import)
    static let regLoadPower: UInt16 = 31016  // signed int16, 1 W

    static let gridBlockStart: UInt16 = regGridCT
    static let gridBlockCount: UInt16 = 3

    static func asInt16(_ raw: UInt16) -> Int16 {
        Int16(bitPattern: raw)
    }

    /// G2 state bitfield decode. Priority: Fault -> Off Grid -> On Grid -> Checking -> Standby.
    static func decodeState(status1: UInt16, status3: UInt16) -> String {
        if (status1 & 0x40) != 0 { return "Fault" }
        if (status3 & 0x01) != 0 { return "Off Grid" }
        if (status1 & 0x04) != 0 { return "On Grid" }
        if (status1 & 0x02) != 0 { return "Checking" }
        if (status1 & 0x01) != 0 { return "Standby" }
        return "Unknown"
    }

    private static let fault0Names: [String?] = [
        "PV Over-voltage",
        "DC arc fault",
        "String reverse connection",
        nil, nil, nil, nil,
        "Grid Lost Fault",
        "Grid Voltage Fault",
        nil, nil,
        "Grid Frequency Fault",
        nil, nil,
        "Output Over-current Fault",
        "Output DC Over-current Fault"
    ]

    private static let fault1Names: [String?] = [
        "Residual Current Consistency Fault",
        "Ground Connection Fault",
        "Low Insulation Resistance Fault",
        "Inverter Over-temperature Fault",
        nil, nil, nil, nil, nil,
        "Energy Storage Equipment Abnormal Fault",
        "Isolated Island Fault",
        nil, nil, nil,
        "Off-grid Output Overload Fault",
        nil
    ]

    private static let fault2Names: [String?] = [
        nil, nil, nil,
        "External Fan Fault",
        "Energy Storage Reverse Connection Fault",
        nil, nil, nil, nil,
        "Meter Lost Fault",
        "BMS Lost Fault",
        nil, nil, nil, nil, nil
    ]

    static func decodeFaults(word0: UInt16, word1: UInt16, word2: UInt16) -> String {
        if word0 == 0 && word1 == 0 && word2 == 0 {
            return "none"
        }
        var active: [String] = []
        appendFaults(word: word0, names: fault0Names, wordIndex: 0, into: &active)
        appendFaults(word: word1, names: fault1Names, wordIndex: 1, into: &active)
        appendFaults(word: word2, names: fault2Names, wordIndex: 2, into: &active)
        return active.isEmpty ? "none" : active.joined(separator: "; ")
    }

    private static func appendFaults(
        word: UInt16,
        names: [String?],
        wordIndex: Int,
        into out: inout [String]
    ) {
        for bit in 0..<16 {
            guard (word & (UInt16(1) << bit)) != 0 else { continue }
            if let name = names[bit] {
                out.append(name)
            } else {
                out.append("unknown bit \(bit) in word \(wordIndex)")
            }
        }
    }
}
