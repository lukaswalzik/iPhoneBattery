import SwiftUI
import UIKit

struct PowerSaverView: View {
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var prefs: PreferencesStore

    @State private var showShareSheet: Bool = false
    @State private var shareItems: [Any] = []
    @State private var copiedFeedback: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("SpringBoard Live-HUD (Tweak-Modul)"),
                    footer: Text("Zeigt eine verschiebbare mA/W/°C-Pille direkt unter der Dynamic Island an. Pausiert bei gesperrtem Display automatisch (0 Standby-Wakeups). Wirkt sofort ohne Respring.")
                ) {
                    HStack {
                        Label("Tweak-Status", systemImage: prefs.tweakInstalled ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundColor(prefs.tweakInstalled ? .green : .orange)
                        Spacer()
                        Text(prefs.tweakInstalled ? "Installiert (arm64e)" : "Nicht geladen")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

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
                    footer: Text("Ein längeres Prozess-Messfenster (z. B. 1000 ms) glättet kurze CPU-Spitzen; 500 ms bietet schnelle Live-Updates.")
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
                        let json = telemetry.rawJSONString.isEmpty ? telemetry.buildTextReport() : telemetry.rawJSONString
                        shareItems = [json]
                        showShareSheet = true
                    } label: {
                        Label("Vollständigen JSON-Dump teilen", systemImage: "square.and.arrow.up")
                    }
                }

                Section(
                    header: Text("Stromspar-Engine (Basis für v2)"),
                    footer: Text("Die IPC-Brücke zum SpringBoard-Tweak (Darwin-Notifications + Shared Plist) ist bereits aktiv. In v2 werden hier echte Stromspar-Module wie ProMotion 60Hz-Cap, Wakeup-Drosselung & Lade-Limit-Hooks angedockt.")
                ) {
                    Picker("Aktives Profil", selection: $prefs.powerProfile) {
                        Text("Diagnose / Ausgeglichen (v1)").tag("balanced")
                        Text("Eco-Profil (v2 Basis)").tag("eco")
                        Text("Ultra-Standby (v2 Basis)").tag("ultra")
                    }
                    .onChange(of: prefs.powerProfile) { _ in
                        prefs.save(notifyProfile: true)
                    }

                    roadmapRow("ProMotion 60/80 Hz Begrenzung (iPhone 14 Pro)", badge: "v2")
                    roadmapRow("Hintergrund-Daemon & Wakeup-Watchdog", badge: "v2")
                    roadmapRow("Overnight-Drain Logger & Powerlog-Auswertung", badge: "v2")
                    roadmapRow("Ladelimit-Steuerung (z. B. 80% Cut-off)", badge: "v2")
                }

                Section(header: Text("System & CLI")) {
                    infoLine("Helper-Pfad", BPRootRunner.helperBinaryPath())
                    infoLine("CLI-Nutzung (SSH)", "battmon --pretty --watch 2")
                    infoLine("Paket", "com.lukaswalzik.batterypulse v0.1.0")
                }
            }
            .navigationTitle("Steuerung")
            .sheet(isPresented: $showShareSheet) {
                ShareSheet(activityItems: shareItems)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func roadmapRow(_ title: String, badge: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(badge)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.purple.opacity(0.2))
                .foregroundColor(.purple)
                .cornerRadius(4)
        }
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
