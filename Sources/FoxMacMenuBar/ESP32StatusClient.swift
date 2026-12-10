import Foundation

enum ESP32ClientError: LocalizedError {
    case invalidURL(String)
    case httpStatus(Int)
    case noReadingYet(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid ESP32 address: '\(raw)'."
        case .httpStatus(let code):
            return "ESP32 returned HTTP \(code)."
        case .noReadingYet(let msg):
            return msg.isEmpty ? "ESP32 has not received an inverter reading yet." : msg
        }
    }
}

/// Decodes the JSON payload served by `fox-esp32-monitor` at `GET /api/status`.
struct ESP32StatusPayload: Decodable, Sendable {
    let hasReading: Bool
    let lastPollOk: Bool
    let powerOk: Bool
    let gridOk: Bool
    let pv1Volts: Double
    let pv1Amps: Double
    let pv1Watts: Int
    let gridNetWatts: Int
    let gridImportWatts: Int
    let gridExportWatts: Int
    let loadWatts: Int
    let state: String
    let rawStatus: String?
    let faults: String
    let lastError: String
    let target: String
    let espIp: String?
    let ageSec: Int?
}

struct ESP32StatusClient: Sendable {
    let hostOrURL: String
    let timeoutSeconds: Double

    init(hostOrURL: String, timeoutSeconds: Double = 4.0) {
        self.hostOrURL = hostOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timeoutSeconds = timeoutSeconds
    }

    static func buildStatusURL(from raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ESP32ClientError.invalidURL(raw)
        }
        let withScheme: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            withScheme = trimmed
        } else {
            withScheme = "http://\(trimmed)"
        }
        let cleaned = withScheme.hasSuffix("/") ? String(withScheme.dropLast()) : withScheme
        let endpoint = cleaned.hasSuffix("/api/status") ? cleaned : "\(cleaned)/api/status"
        guard let url = URL(string: endpoint), url.host != nil else {
            throw ESP32ClientError.invalidURL(raw)
        }
        return url
    }

    static func decodeReading(from data: Data, fallbackTarget: String) throws -> InverterReading {
        let payload = try JSONDecoder().decode(ESP32StatusPayload.self, from: data)
        guard payload.hasReading else {
            throw ESP32ClientError.noReadingYet(payload.lastError)
        }
        let warning: String?
        if !payload.lastPollOk && !payload.lastError.isEmpty {
            warning = payload.lastError
        } else if !payload.lastError.isEmpty {
            warning = payload.lastError
        } else {
            warning = nil
        }

        let readingTime: Date
        if let age = payload.ageSec, age > 0 {
            readingTime = Date().addingTimeInterval(-Double(age))
        } else {
            readingTime = Date()
        }

        return InverterReading(
            pv1Volts: payload.pv1Volts,
            pv1Amps: payload.pv1Amps,
            pv1Watts: payload.pv1Watts,
            powerOk: payload.powerOk,
            gridNetWatts: payload.gridNetWatts,
            gridImportWatts: payload.gridImportWatts,
            gridExportWatts: payload.gridExportWatts,
            loadWatts: payload.loadWatts,
            gridOk: payload.gridOk,
            status1: nil,
            status3: nil,
            state: payload.state,
            faults: payload.faults.isEmpty ? "none" : payload.faults,
            sourceLabel: DataSource.esp32Http.shortLabel,
            targetLabel: payload.target.isEmpty ? fallbackTarget : payload.target,
            timestamp: readingTime,
            partialWarning: warning
        )
    }

    func fetchReading() async throws -> InverterReading {
        let url = try Self.buildStatusURL(from: hostOrURL)
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutSeconds
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ESP32ClientError.httpStatus(http.statusCode)
        }
        return try Self.decodeReading(from: data, fallbackTarget: hostOrURL)
    }
}
