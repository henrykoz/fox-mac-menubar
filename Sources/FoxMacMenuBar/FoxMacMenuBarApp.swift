import SwiftUI

@main
struct FoxMacMenuBarApp: App {
    @StateObject private var monitor = InverterMonitor()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(monitor: monitor)
        } label: {
            Image(nsImage: MenuBarImageRenderer.render(
                isConfigured: monitor.settings.isConfigured,
                solarText: monitor.menuBarSolarText,
                loadText: monitor.menuBarLoadText,
                isStale: monitor.reading != nil && monitor.isStale
            ))
        }
        .menuBarExtraStyle(.window)
    }
}
