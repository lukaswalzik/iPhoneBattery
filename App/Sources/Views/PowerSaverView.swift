import SwiftUI
import UIKit

struct PowerSaverView: View {
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var prefs: PreferencesStore
    @EnvironmentObject private var daemonTests: DaemonTestStore

    @State private var showShareSheet: Bool = false
    @State private var shareItems: [Any] = []
    @State private var copiedFeedback: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("Aktive Stromspar-Automatik (Tweak v0.4)"),
                    footer: Text("Auto-LPM schaltet den Stromsparmodus nach etwa zwei Minuten Sperrzeit ohne Ladegerät ein. Beim Entsperren stellt BatteryPulse den vorherigen Zustand wieder her, sofern die Akku-Schwelle keinen Stromsparmodus verlangt.")
                ) {
                    HStack {
                        Label("Tweak-Status", systemImage: prefs.tweakInstalled ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundColor(prefs.tweakInstalled ? .green : .orange)
                        Spacer()
                        Text(prefs.tweakInstalled ? "Installiert (arm64e)" : "Nicht geladen")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Toggle("Auto-Stromsparmodus im Standby", isOn: $prefs.autoLpmOnLock)
                        .onChange(of: prefs.autoLpmOnLock) { _ in prefs.save(notifyProfile: true) }

                    Picker("Auto-LPM ab Akkustand", selection: $prefs.autoLpmThreshold) {
                        Text("Aus").tag(0)
                        Text("Unter 20 %").tag(20)
                        Text("Unter 30 %").tag(30)
                        Text("Unter 40 %").tag(40)
                        Text("Unter 50 %").tag(50)
                    }
                    .onChange(of: prefs.autoLpmThreshold) { _ in prefs.save(notifyProfile: true) }

                    Toggle("Standby-Phasen aufzeichnen", isOn: $prefs.standbyTrackingEnabled)
                        .onChange(of: prefs.standbyTrackingEnabled) { _ in prefs.save() }
                }

                Section(
                    header: Text("Display & ProMotion (iPhone 14 Pro)"),
                    footer: Text("Das 120 Hz ProMotion OLED gehört neben 5G zu den größten Einzelverbrauchern. 'Bildrate beschränken' begrenzt das Display systemweit auf 60 Hz ohne Stromsparmodus.")
                ) {
                    let maxHz = UIScreen.main.maximumFramesPerSecond
                    HStack {
                        Label("Aktuelle Max-Bildrate", systemImage: "display")
                        Spacer()
                        Text("\(maxHz) Hz")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundColor(maxHz <= 60 ? .green : .cyan)
                    }

                    Toggle("Bewegung reduzieren (GPU sparen)", isOn: $prefs.reduceMotionEnabled)
                        .onChange(of: prefs.reduceMotionEnabled) { _ in prefs.save(notifyProfile: true) }

                    Button {
                        if let url = URL(string: "App-Prefs:root=ACCESSIBILITY&path=MOTION_TITLE") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("60 Hz „Bildrate beschränken“ öffnen", systemImage: "arrow.up.forward.app")
                    }
                }

                Section(
                    header: Text("SpringBoard Live-HUD"),
                    footer: Text("Zeigt eine verschiebbare mA/W/°C-Pille unter der Dynamic Island an. Pausiert bei gesperrtem Display automatisch (0 Standby-Wakeups). Wirkt sofort ohne Respring.")
                ) {
                    Toggle("Live-Strom HUD aktivieren", isOn: $prefs.hudEnabled)
                        .onChange(of: prefs.hudEnabled) { _ in prefs.save() }

                    if prefs.hudEnabled {
                        Toggle("Kompakt-Modus (nur mA)", isOn: $prefs.hudCompact)
                            .onChange(of: prefs.hudCompact) { _ in prefs.save() }

                        VStack(alignment: .leading) {
                            HStack {
                                Text("HUD-Intervall")
                                Spacer()
                                Text("\(Int(prefs.hudIntervalSec)) Sek.")
                                    .foregroundColor(.secondary)
                            }
                            Slider(value: $prefs.hudIntervalSec, in: 1...10, step: 1)
                                .onChange(of: prefs.hudIntervalSec) { _ in prefs.save() }
                        }
                    }
                }

                Section(
                    header: Text("App-Messung"),
                    footer: Text("Powerlog-Daten werden automatisch alle 60s oder beim manuellen Aktualisieren neu geladen.")
                ) {
                    Toggle("Auto-Refresh in der App", isOn: $telemetry.autoRefresh)

                    Picker("Aktualisierung", selection: $telemetry.refreshIntervalSec) {
                        Text("2 Sek.").tag(2.0)
                        Text("3 Sek.").tag(3.0)
                        Text("5 Sek.").tag(5.0)
                        Text("10 Sek.").tag(10.0)
                    }

                    Picker("Prozess-Messfenster", selection: $telemetry.sampleWindowMs) {
                        Text("300 ms").tag(UInt(300))
                        Text("500 ms").tag(UInt(500))
                        Text("1000 ms").tag(UInt(1000))
                    }
                }

                Section(header: Text("Diagnose-Bericht teilen")) {
                    Button {
                        UIPasteboard.general.string = telemetry.buildTextReport()
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            copiedFeedback = false
                        }
                    } label: {
                        Label(copiedFeedback ? "Bericht in Zwischenablage kopiert!" : "Text-Bericht kopieren",
                              systemImage: copiedFeedback ? "checkmark.circle.fill" : "doc.on.doc")
                            .foregroundColor(copiedFeedback ? .green : .accentColor)
                    }

                    Button {
                        guard let json = telemetry.buildJSONReport(daemonTests: daemonTests.state.recent) else { return }
                        shareItems = [json]
                        showShareSheet = true
                    } label: {
                        Label("Vollständigen JSON-Dump teilen", systemImage: "square.and.arrow.up")
                    }
                    .disabled(telemetry.rawJSONString.isEmpty)
                }

                Section(header: Text("System & CLI")) {
                    infoLine("Helper-Pfad", BPRootRunner.helperBinaryPath())
                    infoLine("CLI-Nutzung (SSH)", "battmon --pretty --powerlog --standby")
                    infoLine("Paket", "com.lukaswalzik.batterypulse v0.4.0")
                }
            }
            .navigationTitle("Steuerung")
            .sheet(isPresented: $showShareSheet) {
                ShareSheet(activityItems: shareItems)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func infoLine(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
