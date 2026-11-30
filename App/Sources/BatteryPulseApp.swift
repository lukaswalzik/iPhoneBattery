import SwiftUI

@main
struct BatteryPulseApp: App {
    @StateObject private var telemetry = TelemetryStore()
    @StateObject private var prefs = PreferencesStore()
    @StateObject private var daemonTests = DaemonTestStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(telemetry)
                .environmentObject(prefs)
                .environmentObject(daemonTests)
                .preferredColorScheme(.dark)
        }
    }
}
