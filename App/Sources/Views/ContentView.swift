import SwiftUI

struct ContentView: View {
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var prefs: PreferencesStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            DashboardView()
                .tabItem {
                    Label("Akku", systemImage: "bolt.batteryblock.fill")
                }

            ProcessesView()
                .tabItem {
                    Label("Prozesse", systemImage: "cpu")
                }

            TweaksView()
                .tabItem {
                    Label("Tweaks", systemImage: "puzzlepiece.extension.fill")
                }

            PowerSaverView()
                .tabItem {
                    Label("Steuerung", systemImage: "slider.horizontal.3")
                }
        }
        .accentColor(.green)
        .onAppear {
            telemetry.startPolling()
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                prefs.load()
                telemetry.startPolling()
            case .background, .inactive:
                telemetry.stopPolling()
            @unknown default:
                break
            }
        }
    }
}
