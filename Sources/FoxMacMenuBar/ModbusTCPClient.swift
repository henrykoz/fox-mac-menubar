import Foundation
import Network

enum ModbusTCPError: LocalizedError, Equatable {
    case invalidHost
    case invalidPort
    case timeout
    case connectionFailed(String)
    case shortResponse(expected: Int, actual: Int)
    case transactionMismatch(expected: UInt16, actual: UInt16)
    case modbusException(code: UInt8)
    case unexpectedFunction(UInt8)
    case unexpectedByteCount(expected: Int, actual: Int)

    var errorDescription: String? {
        switch self {
        case .invalidHost:
            return "Invalid inverter IP or hostname."
        case .invalidPort:
            return "Invalid Modbus TCP port."
        case .timeout:
            return "Connection timed out."
        case .connectionFailed(let msg):
            return "Connection failed: \(msg)"
        case .shortResponse(let expected, let actual):
            return "Short Modbus response (\(actual) bytes, expected \(expected))."
        case .transactionMismatch(let expected, let actual):
            return "Transaction ID mismatch (got \(actual), expected \(expected))."
        case .modbusException(let code):
            return "Modbus exception code 0x\(String(format: "%02X", code))."
        case .unexpectedFunction(let fn):
            return "Unexpected Modbus function 0x\(String(format: "%02X", fn))."
        case .unexpectedByteCount(let expected, let actual):
            return "Unexpected byte count (\(actual), expected \(expected))."
        }
    }
}

/// Pure framing helpers (internal for unit testing).
enum ModbusTCPCodec {
    static let functionReadHoldingRegisters: UInt8 = 0x03

    /// Builds a 12-byte Modbus TCP ADU for Function Code 0x03 (Read Holding Registers).
    static func buildReadHoldingRequest(
        transactionId: UInt16,
        unitId: UInt8,
        startAddress: UInt16,
        quantity: UInt16
    ) -> Data {
        var bytes = [UInt8](repeating: 0, count: 12)
        // MBAP Header (7 bytes)
        bytes[0] = UInt8((transactionId >> 8) & 0xFF)
        bytes[1] = UInt8(transactionId & 0xFF)
        bytes[2] = 0x00 // Protocol ID high
        bytes[3] = 0x00 // Protocol ID low
        bytes[4] = 0x00 // Length high (6 bytes follow: unitId + 5-byte PDU)
        bytes[5] = 0x06 // Length low
        bytes[6] = unitId
        // PDU (5 bytes)
        bytes[7] = functionReadHoldingRegisters
        bytes[8] = UInt8((startAddress >> 8) & 0xFF)
        bytes[9] = UInt8(startAddress & 0xFF)
        bytes[10] = UInt8((quantity >> 8) & 0xFF)
        bytes[11] = UInt8(quantity & 0xFF)
        return Data(bytes)
    }

    /// Parses the 7-byte MBAP header and returns (transactionId, remainingPDUBytes).
    /// Note: MBAP length includes the 1-byte unitId already in byte 6.
    static func parseMBAPHeader(_ header: Data) throws -> (transactionId: UInt16, pduLength: Int) {
        guard header.count == 7 else {
            throw ModbusTCPError.shortResponse(expected: 7, actual: header.count)
        }
        let txId = (UInt16(header[0]) << 8) | UInt16(header[1])
        let mbapLength = Int((UInt16(header[4]) << 8) | UInt16(header[5]))
        guard mbapLength >= 2 else {
            throw ModbusTCPError.shortResponse(expected: 2, actual: mbapLength)
        }
        return (txId, mbapLength - 1) // subtract unitId already read in byte 6
    }

    /// Parses a FC 0x03 response PDU (function code + byte count + big-endian uint16 registers).
    static func parseReadHoldingPDU(_ pdu: Data, expectedCount: Int) throws -> [UInt16] {
        guard pdu.count >= 2 else {
            throw ModbusTCPError.shortResponse(expected: 2, actual: pdu.count)
        }
        let fn = pdu[0]
        if (fn & 0x80) != 0 {
            throw ModbusTCPError.modbusException(code: pdu[1])
        }
        guard fn == functionReadHoldingRegisters else {
            throw ModbusTCPError.unexpectedFunction(fn)
        }
        let byteCount = Int(pdu[1])
        let expectedBytes = expectedCount * 2
        guard byteCount == expectedBytes else {
            throw ModbusTCPError.unexpectedByteCount(expected: expectedBytes, actual: byteCount)
        }
        guard pdu.count >= 2 + expectedBytes else {
            throw ModbusTCPError.shortResponse(expected: 2 + expectedBytes, actual: pdu.count)
        }

        var registers: [UInt16] = []
        registers.reserveCapacity(expectedCount)
        for i in 0..<expectedCount {
            let offset = 2 + (i * 2)
            let value = (UInt16(pdu[offset]) << 8) | UInt16(pdu[offset + 1])
            registers.append(value)
        }
        return registers
    }
}

/// Zero-dependency Modbus TCP client using Apple's Network.framework.
/// Opens a short-lived TCP connection per poll and closes it immediately so it
/// does not hold port 502 open against other clients on the Fox ESS WL logger.
struct ModbusTCPClient: Sendable {
    let host: String
    let port: Int
    let unitId: UInt8
    let timeoutSeconds: Double

    init(host: String, port: Int = 502, unitId: UInt8 = 247, timeoutSeconds: Double = 4.0) {
        self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.port = port
        self.unitId = unitId
        self.timeoutSeconds = timeoutSeconds
    }

    func fetchReading() async throws -> InverterReading {
        guard !host.isEmpty else { throw ModbusTCPError.invalidHost }
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0, port <= 65535 else {
            throw ModbusTCPError.invalidPort
        }

        let session = try await ModbusTCPSession.connect(
            host: host,
            port: nwPort,
            timeoutSeconds: timeoutSeconds
        )
        defer { session.close() }

        // 1. Status + Faults + PV1 V/I (39063..39071)
        let statusRegs = try await session.readHoldingRegisters(
            transactionId: 1,
            unitId: unitId,
            startAddress: FoxRegisterMap.statusBlockStart,
            quantity: FoxRegisterMap.statusBlockCount
        )

        // 2. PV1 Power (39280) — partial-read resilient
        var pv1PowerRaw: Int16 = 0
        var powerOk = false
        var warnings: [String] = []
        do {
            let powerRegs = try await session.readHoldingRegisters(
                transactionId: 2,
                unitId: unitId,
                startAddress: FoxRegisterMap.regPV1Power,
                quantity: 1
            )
            pv1PowerRaw = FoxRegisterMap.asInt16(powerRegs[0])
            powerOk = true
        } catch {
            warnings.append("PV1 power: \(error.localizedDescription)")
        }

        // 3. Grid CT + House Load (31014..31016) — partial-read resilient
        var gridCtRaw: Int16 = 0
        var loadPowerRaw: Int16 = 0
        var gridOk = false
        do {
            let gridRegs = try await session.readHoldingRegisters(
                transactionId: 3,
                unitId: unitId,
                startAddress: FoxRegisterMap.gridBlockStart,
                quantity: FoxRegisterMap.gridBlockCount
            )
            gridCtRaw = FoxRegisterMap.asInt16(gridRegs[Int(FoxRegisterMap.regGridCT - FoxRegisterMap.gridBlockStart)])
            loadPowerRaw = FoxRegisterMap.asInt16(gridRegs[Int(FoxRegisterMap.regLoadPower - FoxRegisterMap.gridBlockStart)])
            gridOk = true
        } catch {
            warnings.append("Grid/load: \(error.localizedDescription)")
        }

        let status1 = statusRegs[Int(FoxRegisterMap.regStatus1 - FoxRegisterMap.statusBlockStart)]
        let status3 = statusRegs[Int(FoxRegisterMap.regStatus3 - FoxRegisterMap.statusBlockStart)]
        let fault0 = statusRegs[Int(FoxRegisterMap.regFault0 - FoxRegisterMap.statusBlockStart)]
        let fault1 = statusRegs[Int(FoxRegisterMap.regFault1 - FoxRegisterMap.statusBlockStart)]
        let fault2 = statusRegs[Int(FoxRegisterMap.regFault2 - FoxRegisterMap.statusBlockStart)]
        let pv1VoltRaw = FoxRegisterMap.asInt16(statusRegs[Int(FoxRegisterMap.regPV1Volt - FoxRegisterMap.statusBlockStart)])
        let pv1CurrRaw = FoxRegisterMap.asInt16(statusRegs[Int(FoxRegisterMap.regPV1Curr - FoxRegisterMap.statusBlockStart)])

        let volts = Double(pv1VoltRaw) * 0.1
        let amps = pv1CurrRaw < 0 ? 0.0 : Double(pv1CurrRaw) * 0.01
        let watts = pv1PowerRaw < 0 ? 0 : Int(pv1PowerRaw)
        let gridNet = Int(gridCtRaw)
        let gridExport = gridNet > 0 ? gridNet : 0
        let gridImport = gridNet < 0 ? -gridNet : 0
        let loadWatts = Int(loadPowerRaw)

        return InverterReading(
            pv1Volts: volts,
            pv1Amps: amps,
            pv1Watts: watts,
            powerOk: powerOk,
            gridNetWatts: gridNet,
            gridImportWatts: gridImport,
            gridExportWatts: gridExport,
            loadWatts: loadWatts,
            gridOk: gridOk,
            status1: status1,
            status3: status3,
            state: FoxRegisterMap.decodeState(status1: status1, status3: status3),
            faults: FoxRegisterMap.decodeFaults(word0: fault0, word1: fault1, word2: fault2),
            sourceLabel: DataSource.directModbus.shortLabel,
            targetLabel: "\(host):\(port) (unit \(unitId))",
            timestamp: Date(),
            partialWarning: warnings.isEmpty ? nil : warnings.joined(separator: "; ")
        )
    }
}

/// Manages a single NWConnection with strict per-operation timeouts.
private final class ModbusTCPSession: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let timeoutSeconds: Double

    private init(connection: NWConnection, queue: DispatchQueue, timeoutSeconds: Double) {
        self.connection = connection
        self.queue = queue
        self.timeoutSeconds = timeoutSeconds
    }

    static func connect(host: String, port: NWEndpoint.Port, timeoutSeconds: Double) async throws -> ModbusTCPSession {
        let queue = DispatchQueue(label: "com.foxmac.modbus.tcp")
        let params = NWParameters.tcp
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: params)
        let session = ModbusTCPSession(connection: connection, queue: queue, timeoutSeconds: timeoutSeconds)
        try await session.waitUntilReady()
        return session
    }

    func close() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func waitUntilReady() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            let finish: (Result<Void, Error>) -> Void = { result in
                guard !resumed else { return }
                resumed = true
                self.connection.stateUpdateHandler = nil
                continuation.resume(with: result)
            }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                self.connection.cancel()
                finish(.failure(ModbusTCPError.timeout))
            }
            timer.resume()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timer.cancel()
                    finish(.success(()))
                case .failed(let err):
                    timer.cancel()
                    finish(.failure(ModbusTCPError.connectionFailed(err.localizedDescription)))
                case .waiting(let err):
                    // Waiting on LAN usually means unreachable host or refused port;
                    // let the timeout fire if it doesn't recover quickly.
                    _ = err
                case .cancelled:
                    timer.cancel()
                    finish(.failure(ModbusTCPError.timeout))
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    func readHoldingRegisters(
        transactionId: UInt16,
        unitId: UInt8,
        startAddress: UInt16,
        quantity: UInt16
    ) async throws -> [UInt16] {
        let request = ModbusTCPCodec.buildReadHoldingRequest(
            transactionId: transactionId,
            unitId: unitId,
            startAddress: startAddress,
            quantity: quantity
        )
        try await send(request)
        let header = try await receiveExact(byteCount: 7)
        let (rxTxId, pduLength) = try ModbusTCPCodec.parseMBAPHeader(header)
        guard rxTxId == transactionId else {
            throw ModbusTCPError.transactionMismatch(expected: transactionId, actual: rxTxId)
        }
        let pdu = try await receiveExact(byteCount: pduLength)
        return try ModbusTCPCodec.parseReadHoldingPDU(pdu, expectedCount: Int(quantity))
    }

    private func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            let finish: (Result<Void, Error>) -> Void = { result in
                guard !resumed else { return }
                resumed = true
                continuation.resume(with: result)
            }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                self.connection.cancel()
                finish(.failure(ModbusTCPError.timeout))
            }
            timer.resume()

            connection.send(content: data, completion: .contentProcessed { error in
                timer.cancel()
                if let error {
                    finish(.failure(ModbusTCPError.connectionFailed(error.localizedDescription)))
                } else {
                    finish(.success(()))
                }
            })
        }
    }

    private func receiveExact(byteCount: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            var resumed = false
            let finish: (Result<Data, Error>) -> Void = { result in
                guard !resumed else { return }
                resumed = true
                continuation.resume(with: result)
            }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                self.connection.cancel()
                finish(.failure(ModbusTCPError.timeout))
            }
            timer.resume()

            connection.receive(minimumIncompleteLength: byteCount, maximumLength: byteCount) { data, _, isComplete, error in
                timer.cancel()
                if let error {
                    finish(.failure(ModbusTCPError.connectionFailed(error.localizedDescription)))
                    return
                }
                guard let data, data.count == byteCount else {
                    let count = data?.count ?? 0
                    if isComplete && count == 0 {
                        finish(.failure(ModbusTCPError.connectionFailed("Connection closed by inverter.")))
                    } else {
                        finish(.failure(ModbusTCPError.shortResponse(expected: byteCount, actual: count)))
                    }
                    return
                }
                finish(.success(data))
            }
        }
    }
}
