import ServiceManagement
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var monitor: InverterMonitor
    @ObservedObject var settings: AppSettings

    @State private var showingSettings: Bool
    @State private var launchAtLogin: Bool = false
    @State private var loginItemError: String?

    init(monitor: InverterMonitor) {
        self.monitor = monitor
        self.settings = monitor.settings
        _showingSettings = State(initialValue: !monitor.settings.isConfigured)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if showingSettings {
                settingsSection
            } else {
                dashboardSection
            }

            Divider()
            footerBar
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            refreshLaunchAtLoginState()
            if !settings.isConfigured {
                showingSettings = true
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sun.max.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 16, weight: .semibold))

            VStack(alignment: .leading, spacing: 1) {
                Text("Fox ESS Solar Monitor")
                    .font(.headline)
                if let reading = monitor.reading {
                    Text("\(reading.sourceLabel) • \(reading.targetLabel)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(settings.dataSource.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            stateBadge

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showingSettings.toggle()
                }
            } label: {
                Image(systemName: showingSettings ? "chart.bar.fill" : "gearshape")
                    .font(.system(size: 13))
            }
            .buttonStyle(.borderless)
            .help(showingSettings ? "Back to live readings" : "Settings")
        }
    }

    private var stateBadge: some View {
        let label: String
        let color: Color
        if !settings.isConfigured {
            label = "Setup"
            color = .orange
        } else if monitor.isOffline {
            label = "Offline"
            color = .red
        } else if monitor.isWakeupStandby {
            label = "Standby"
            color = .blue
        } else if let reading = monitor.reading {
            label = reading.state
            switch reading.state {
            case "On Grid": color = .green
            case "Standby", "Checking": color = .blue
            case "Off Grid": color = .orange
            case "Fault": color = .red
            default: color = .secondary
            }
        } else {
            label = "Connecting"
            color = .secondary
        }

        return Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: - Dashboard

    private var dashboardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let reading = monitor.reading {
                let hideUnstableWatts = monitor.isWakeupStandby && !monitor.isOffline
                HStack(spacing: 10) {
                    metricCard(
                        title: "Solar Production",
                        icon: "sun.max.fill",
                        iconColor: .orange,
                        value: hideUnstableWatts ? "--" : (reading.powerOk ? PowerFormatter.formatCompact(reading.pv1Watts) : "--"),
                        subtitle: hideUnstableWatts ? "Standby" : (reading.powerOk ? "\(reading.pv1Watts) W" : "Unread")
                    )

                    metricCard(
                        title: "Consumption",
                        icon: "bolt.fill",
                        iconColor: .blue,
                        value: hideUnstableWatts ? "--" : (reading.gridOk ? PowerFormatter.formatCompact(reading.loadWatts) : "--"),
                        subtitle: hideUnstableWatts ? "Standby" : (reading.gridOk ? "\(reading.loadWatts) W" : "Unread")
                    )
                }

                if hideUnstableWatts {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "sunrise.fill")
                            .foregroundStyle(.blue)
                            .font(.caption)
                        Text("Waking up on low light — waiting for stable solar output.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                }

                VStack(spacing: 6) {
                    detailRow(
                        label: "Grid",
                        value: hideUnstableWatts ? "Standby" : gridSummary(reading),
                        valueColor: hideUnstableWatts ? .secondary : gridColor(reading)
                    )
                    detailRow(
                        label: "PV1 String",
                        value: String(format: "%.1f V  •  %.2f A", reading.pv1Volts, reading.pv1Amps)
                    )
                    detailRow(
                        label: "Faults",
                        value: reading.faults,
                        valueColor: reading.faults == "none" ? .secondary : .red
                    )
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            } else {
                VStack(spacing: 6) {
                    if monitor.isPolling {
                        ProgressView()
                            .controlSize(.small)
                        Text("Connecting to inverter…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No reading yet")
                            .font(.subheadline.weight(.medium))
                        Text("Check your inverter IP or click Refresh.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }

            if let error = monitor.lastError, !error.isEmpty, !(monitor.isWakeupStandby && !monitor.isOffline) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    private func metricCard(
        title: String,
        icon: String,
        iconColor: Color,
        value: String,
        subtitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .foregroundStyle(iconColor)
                    .font(.caption)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title2.weight(.semibold).monospacedDigit())
            Text(subtitle)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func detailRow(label: String, value: String, valueColor: Color = .primary) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
    }

    private func gridSummary(_ r: InverterReading) -> String {
        guard r.gridOk else { return "Unread" }
        if r.gridExportWatts > 0 {
            return "Export \(PowerFormatter.formatCompact(r.gridExportWatts))"
        } else if r.gridImportWatts > 0 {
            return "Import \(PowerFormatter.formatCompact(r.gridImportWatts))"
        } else {
            return "0 W"
        }
    }

    private func gridColor(_ r: InverterReading) -> Color {
        guard r.gridOk else { return .secondary }
        if r.gridExportWatts > 0 { return .green }
        if r.gridImportWatts > 0 { return .orange }
        return .primary
    }

    // MARK: - Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Source", selection: $settings.dataSource) {
                ForEach(DataSource.allCases) { source in
                    Text(source.label).tag(source)
                }
            }
            .pickerStyle(.segmented)

            if settings.dataSource == .directModbus {
                VStack(alignment: .leading, spacing: 8) {
                    labeledField("Inverter IP") {
                        TextField("e.g. 192.168.1.50", text: $settings.inverterIp)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 10) {
                        labeledField("Port") {
                            TextField("502", value: $settings.inverterPort, format: .number.grouping(.never))
                                .textFieldStyle(.roundedBorder)
                        }
                        labeledField("Unit ID") {
                            TextField("247", value: $settings.modbusUnitId, format: .number.grouping(.never))
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    Text("Connects directly to the Fox ESS WL logger over Modbus TCP (read-only, FC 0x03).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    labeledField("ESP32 Host or IP") {
                        TextField("fox-monitor.local", text: $settings.esp32Host)
                            .textFieldStyle(.roundedBorder)
                    }

                    Text("Reads JSON from http://<host>/api/status. Useful when the ESP32 is already polling port 502.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Poll interval")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Stepper("\(settings.pollIntervalSeconds) s", value: $settings.pollIntervalSeconds, in: 2...60)
                    .font(.caption.monospacedDigit())
            }

            Toggle("Launch at login", isOn: $launchAtLogin)
                .font(.caption)
                .onChange(of: launchAtLogin) { newValue in
                    setLaunchAtLogin(newValue)
                }

            if let loginItemError {
                Text(loginItemError)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            HStack {
                Spacer()
                Button("Save & Test") {
                    showingSettings = false
                    monitor.startPolling()
                    monitor.refreshNow()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!settings.isConfigured)
            }
        }
    }

    private func labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if let reading = monitor.reading {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let age = max(0, Int(context.date.timeIntervalSince(reading.timestamp)))
                    Text("Updated \(age)s ago")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Not updated")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                monitor.refreshNow()
            } label: {
                if monitor.isPolling {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(monitor.isPolling || !settings.isConfigured)
            .help("Refresh now")

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }

    // MARK: - Launch at Login

    private func refreshLaunchAtLoginState() {
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemError = "Move FoxSolarMonitor.app into /Applications to enable Launch at Login."
            refreshLaunchAtLoginState()
        }
    }
}
