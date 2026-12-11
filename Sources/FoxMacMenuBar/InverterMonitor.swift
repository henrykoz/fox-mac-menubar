import AppKit
import Combine
import Foundation

@MainActor
final class InverterMonitor: ObservableObject {
    @Published var reading: InverterReading?
    @Published var isPolling: Bool = false
    @Published var lastError: String?
    @Published var lastPollAttempt: Date?
    @Published private(set) var isWakeupStandby: Bool = false

    let settings: AppSettings

    private var wakeupStabilizer = WakeupStabilizer()
    private var pollTask: Task<Void, Never>?
    private var isSleeping = false
    private var cancellables = Set<AnyCancellable>()
    private var workspaceObservers: [NSObjectProtocol] = []

    init(settings: AppSettings = AppSettings(), autoStart: Bool = true) {
        self.settings = settings
        observeWorkspaceSleepWake()
        observeSettingsChanges()
        if autoStart {
            startPolling()
        }
    }

    deinit {
        pollTask?.cancel()
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    /// Compact solar/load strings using auto W/kW units.
    var menuBarSolarText: String {
        guard let reading else { return isPolling ? "…" : "--" }
        return reading.powerOk ? PowerFormatter.formatCompact(reading.pv1Watts) : "--"
    }

    var menuBarLoadText: String {
        guard let reading else { return isPolling ? "…" : "--" }
        return reading.gridOk ? PowerFormatter.formatCompact(reading.loadWatts) : "--"
    }

    var menuBarDisplayMode: MenuBarDisplayMode {
        guard settings.isConfigured else { return .setup }
        if isOffline { return .offline }
        if isWakeupStandby { return .standby }
        return .reading(solarText: menuBarSolarText, loadText: menuBarLoadText)
    }

    /// Plain-text summary (kept for accessibility/debugging).
    var menuBarTitle: String {
        switch menuBarDisplayMode {
        case .setup:
            return "Setup"
        case .offline:
            return "Offline"
        case .standby:
            return "Standby"
        case .reading(let solarText, let loadText):
            return "\(solarText)  \(loadText)"
        }
    }

    var isStale: Bool {
        guard let reading else { return true }
        let baseThreshold = Double(max(settings.pollIntervalSeconds * 3, 20))
        let staleThreshold = isWakeupStandby
            ? max(baseThreshold, WakeupStabilizer.wakeupOfflineGraceDuration)
            : baseThreshold
        return Date().timeIntervalSince(reading.timestamp) > staleThreshold
    }

    /// True when configured and either the latest reading has gone stale or
    /// polling has failed / finished without receiving a reading.
    var isOffline: Bool {
        guard settings.isConfigured else { return false }
        if reading != nil {
            return isStale
        }
        return lastError != nil || (lastPollAttempt != nil && !isPolling)
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if !self.isSleeping {
                    await self.pollOnce()
                }
                let seconds = max(self.settings.pollIntervalSeconds, 2)
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            }
        }
    }

    func refreshNow() {
        Task { [weak self] in
            await self?.pollOnce()
        }
    }

    func pollOnce() async {
        guard settings.isConfigured else {
            lastError = nil
            return
        }
        guard !isPolling else { return }

        isPolling = true
        lastPollAttempt = Date()
        defer { isPolling = false }

        let source = settings.dataSource
        let ip = settings.inverterIp
        let port = settings.inverterPort
        let unitId = UInt8(clamping: settings.modbusUnitId)
        let espHost = settings.esp32Host

        do {
            let newReading: InverterReading
            switch source {
            case .directModbus:
                let client = ModbusTCPClient(host: ip, port: port, unitId: unitId, timeoutSeconds: 4.0)
                newReading = try await client.fetchReading()
            case .esp32Http:
                let client = ESP32StatusClient(hostOrURL: espHost, timeoutSeconds: 4.0)
                newReading = try await client.fetchReading()
            }
            applyPollSuccess(newReading)
        } catch {
            applyPollFailure(error.localizedDescription)
        }
    }

    func applyPollSuccess(_ newReading: InverterReading, at now: Date = Date()) {
        self.reading = newReading
        self.lastError = newReading.partialWarning
        wakeupStabilizer.recordSuccess(newReading, at: now)
        self.isWakeupStandby = wakeupStabilizer.isWakeupStandby
    }

    func applyPollFailure(_ errorMessage: String, at now: Date = Date()) {
        self.lastError = errorMessage
        wakeupStabilizer.recordFailure(at: now)
        self.isWakeupStandby = wakeupStabilizer.isWakeupStandby
    }

    private func observeSettingsChanges() {
        // Restart poll cycle cleanly when connection settings change.
        settings.objectWillChange
            .debounce(for: .milliseconds(450), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.wakeupStabilizer.reset()
                self?.isWakeupStandby = false
                self?.objectWillChange.send()
                self?.startPolling()
            }
            .store(in: &cancellables)
    }

    private func observeWorkspaceSleepWake() {
        let nc = NSWorkspace.shared.notificationCenter
        let sleepObs = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = true
            }
        }
        let wakeObs = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = false
                self?.refreshNow()
            }
        }
        workspaceObservers = [sleepObs, wakeObs]
    }
}
