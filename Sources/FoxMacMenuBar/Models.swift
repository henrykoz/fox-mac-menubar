import Foundation

enum DataSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case directModbus
    case esp32Http

    var id: String { rawValue }

    var label: String {
        switch self {
        case .directModbus: return "Direct Modbus TCP"
        case .esp32Http: return "ESP32 Web API"
        }
    }

    var shortLabel: String {
        switch self {
        case .directModbus: return "Modbus TCP"
        case .esp32Http: return "ESP32"
        }
    }
}

struct InverterReading: Equatable, Sendable {
    var pv1Volts: Double
    var pv1Amps: Double
    var pv1Watts: Int
    var powerOk: Bool

    var gridNetWatts: Int       // >0 export, <0 import
    var gridImportWatts: Int
    var gridExportWatts: Int
    var loadWatts: Int
    var gridOk: Bool

    var status1: UInt16?
    var status3: UInt16?
    var state: String
    var faults: String

    var sourceLabel: String
    var targetLabel: String
    var timestamp: Date
    var partialWarning: String?
}

enum PowerFormatter {
    /// Compact auto-unit formatting for the menu bar:
    /// - `< 1000 W` -> `"850 W"`, `"0 W"`
    /// - `>= 1000 W` -> `"2.4 kW"` (1 decimal place)
    static func formatCompact(_ watts: Int) -> String {
        let sign = watts < 0 ? "-" : ""
        let absW = abs(watts)
        if absW >= 1000 {
            let kw = Double(absW) / 1000.0
            return String(format: "%@%.1f kW", sign, kw)
        }
        return "\(sign)\(absW) W"
    }

    /// Detailed formatting for the dropdown popover.
    static func formatDetailed(_ watts: Int) -> String {
        let sign = watts < 0 ? "-" : ""
        let absW = abs(watts)
        if absW >= 1000 {
            let kw = Double(absW) / 1000.0
            return String(format: "%@%.2f kW (%d W)", sign, kw, absW)
        }
        return "\(sign)\(absW) W"
    }
}

final class AppSettings: ObservableObject {
    private enum Keys {
        static let dataSource = "dataSource"
        static let inverterIp = "inverterIp"
        static let inverterPort = "inverterPort"
        static let modbusUnitId = "modbusUnitId"
        static let esp32Host = "esp32Host"
        static let pollIntervalSeconds = "pollIntervalSeconds"
    }

    private let defaults: UserDefaults

    @Published var dataSource: DataSource {
        didSet { defaults.set(dataSource.rawValue, forKey: Keys.dataSource) }
    }

    @Published var inverterIp: String {
        didSet { defaults.set(inverterIp, forKey: Keys.inverterIp) }
    }

    @Published var inverterPort: Int {
        didSet { defaults.set(inverterPort, forKey: Keys.inverterPort) }
    }

    @Published var modbusUnitId: Int {
        didSet { defaults.set(modbusUnitId, forKey: Keys.modbusUnitId) }
    }

    @Published var esp32Host: String {
        didSet { defaults.set(esp32Host, forKey: Keys.esp32Host) }
    }

    @Published var pollIntervalSeconds: Int {
        didSet {
            let clamped = min(max(pollIntervalSeconds, 2), 60)
            if clamped != pollIntervalSeconds {
                pollIntervalSeconds = clamped
            }
            defaults.set(clamped, forKey: Keys.pollIntervalSeconds)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let rawSource = defaults.string(forKey: Keys.dataSource) ?? DataSource.directModbus.rawValue
        self.dataSource = DataSource(rawValue: rawSource) ?? .directModbus
        self.inverterIp = defaults.string(forKey: Keys.inverterIp) ?? ""
        let savedPort = defaults.integer(forKey: Keys.inverterPort)
        self.inverterPort = savedPort > 0 ? savedPort : 502
        let savedUnit = defaults.object(forKey: Keys.modbusUnitId) as? Int
        self.modbusUnitId = savedUnit ?? 247
        self.esp32Host = defaults.string(forKey: Keys.esp32Host) ?? "fox-monitor.local"
        let savedPoll = defaults.integer(forKey: Keys.pollIntervalSeconds)
        self.pollIntervalSeconds = savedPoll >= 2 ? min(savedPoll, 60) : 5
    }

    var isConfigured: Bool {
        switch dataSource {
        case .directModbus:
            return !inverterIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .esp32Http:
            return !esp32Host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
