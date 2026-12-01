import SwiftUI

@main
struct BatteryPulseApp: App {
    @StateObject private var telemetry = TelemetryStore()
    @StateObject private var prefs = PreferencesStore()
    @StateObject private var daemonTests = DaemonTestStore()
    @StateObject private var tweakManager = TweakManagerStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(telemetry)
                .environmentObject(prefs)
                .environmentObject(daemonTests)
                .environmentObject(tweakManager)
                .preferredColorScheme(.dark)
        }
    }
}
