import SwiftUI

@main
struct BatteryPulseApp: App {
    @StateObject private var telemetry = TelemetryStore()
    @StateObject private var prefs = PreferencesStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(telemetry)
                .environmentObject(prefs)
                .preferredColorScheme(.dark)
        }
    }
}
