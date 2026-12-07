import SwiftUI
import UIKit

struct PowerSaverView: View {
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var prefs: PreferencesStore
    @EnvironmentObject private var daemonTests: DaemonTestStore
    @EnvironmentObject private var tweakManager: TweakManagerStore

    @State private var showShareSheet: Bool = false
    @State private var shareItems: [Any] = []
    @State private var copiedFeedback: Bool = false
    @State private var showClearStandbyConfirm: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("Stromspar-Profile (1-Tap)"),
                    footer: Text("Profile setzen Auto-LPM, Verzögerung, Schwellenwert und Display-Optionen sofort live ohne Respring.")
                ) {
                    HStack(spacing: 8) {
                        profileChip("Ausgeglichen", id: "balanced", subtitle: "2m · 30%", color: .cyan)
                        profileChip("Alltag Sparsam", id: "eco", subtitle: "Sofort · 40%", color: .green)
                        profileChip("Max Akku", id: "ultra", subtitle: "Sofort · 60%", color: .orange)
                    }
                    .padding(.vertical, 4)
                }

                Section(
                    header: Text("Aktive Stromspar-Automatik (Tweak v0.6)"),
                    footer: Text("Nutzt auf iOS 16 direkt _PMLowPowerMode und sleep-sichere Timer (PCPersistentTimer), reagiert automatisch auf Akkustand-Änderungen und stellt beim Entsperren sauber wieder her.")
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

                    if prefs.autoLpmOnLock {
                        Picker("Verzögerung nach Sperren", selection: $prefs.autoLpmDelaySec) {
                            Text("Sofort (0 Sek. · Empfohlen)").tag(0)
                            Text("1 Min.").tag(60)
                            Text("2 Min.").tag(120)
                            Text("5 Min.").tag(300)
                            Text("10 Min.").tag(600)
                        }
                        .onChange(of: prefs.autoLpmDelaySec) { _ in prefs.save(notifyProfile: true) }

                        Picker("Standby-LPM nur unter Akku", selection: $prefs.autoLpmMaxPercent) {
                            Text("Immer aktiv").tag(0)
                            Text("Unter 85 %").tag(85)
                            Text("Unter 80 %").tag(80)
                            Text("Unter 70 %").tag(70)
                            Text("Unter 60 %").tag(60)
                        }
                        .onChange(of: prefs.autoLpmMaxPercent) { _ in prefs.save(notifyProfile: true) }

                        Toggle("Nur im Nachtfenster", isOn: $prefs.autoLpmNightOnly)
                            .onChange(of: prefs.autoLpmNightOnly) { _ in prefs.save(notifyProfile: true) }

                        if prefs.autoLpmNightOnly {
                            HStack {
                                Picker("Von", selection: $prefs.autoLpmNightStartHour) {
                                    ForEach(0..<24, id: \.self) { h in
                                        Text(String(format: "%02d:00", h)).tag(h)
                                    }
                                }
                                .onChange(of: prefs.autoLpmNightStartHour) { _ in prefs.save(notifyProfile: true) }

                                Picker("Bis", selection: $prefs.autoLpmNightEndHour) {
                                    ForEach(0..<24, id: \.self) { h in
                                        Text(String(format: "%02d:00", h)).tag(h)
                                    }
                                }
                                .onChange(of: prefs.autoLpmNightEndHour) { _ in prefs.save(notifyProfile: true) }
                            }
                        }
                    }

                    Picker("Auto-LPM ab Akkustand (aktiv)", selection: $prefs.autoLpmThreshold) {
                        Text("Aus").tag(0)
                        Text("Unter 20 %").tag(20)
                        Text("Unter 30 %").tag(30)
                        Text("Unter 40 %").tag(40)
                        Text("Unter 50 %").tag(50)
                        Text("Unter 60 %").tag(60)
                        Text("Unter 80 %").tag(80)
                    }
                    .onChange(of: prefs.autoLpmThreshold) { _ in prefs.save(notifyProfile: true) }

                    Toggle("Standby-Phasen aufzeichnen (bis 500)", isOn: $prefs.standbyTrackingEnabled)
                        .onChange(of: prefs.standbyTrackingEnabled) { _ in prefs.save() }

                    Button(role: .destructive) {
                        showClearStandbyConfirm = true
                    } label: {
                        Label("Standby-Verlauf zurücksetzen", systemImage: "trash")
                    }
                    .disabled(tweakManager.isBusy)
                }

                Section(
                    header: Text("Daemon- & Tweak-Schutz"),
                    footer: Text("Pausiere Tweak-Injektion in Hintergrund-Daemons wie nanotimekitcompaniond, duetexpertd oder wifid komplett reversibel über Choicy.")
                ) {
                    NavigationLink {
                        DaemonTestsView()
                    } label: {
                        HStack {
                            Label("Choicy Daemon-Schutz & Tests", systemImage: "shield.lefthalf.filled")
                            Spacer()
                            if daemonTests.choicyDisabledDaemons.count > 0 {
                                Text("\(daemonTests.choicyDisabledDaemons.count) geschützt")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.green)
                            }
                        }
                    }
                }

                Section(
                    header: Text("Display & ProMotion (iPhone 14 Pro)"),
                    footer: Text("120 Hz ProMotion und Animationen belasten backboardd und GPU. Falls der direkte 60-Hz-Schalter auf deiner iOS-Version nicht greift, öffne direkt den iOS-Schalter unten.")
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

                    Toggle("60 Hz Bildrate begrenzen (Experimentell)", isOn: $prefs.limitFrameRate60Hz)
                        .onChange(of: prefs.limitFrameRate60Hz) { _ in prefs.save(notifyProfile: true) }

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
                    infoLine("Paket", "com.lukaswalzik.batterypulse v0.6.0")
                }
            }
            .navigationTitle("Steuerung")
            .sheet(isPresented: $showShareSheet) {
                ShareSheet(activityItems: shareItems)
            }
            .confirmationDialog("Standby-Verlauf zurücksetzen?", isPresented: $showClearStandbyConfirm, titleVisibility: .visible) {
                Button("Verlauf leeren", role: .destructive) {
                    Task { await tweakManager.clearStandbyHistory(telemetry: telemetry) }
                }
            } message: {
                Text("Löscht alle bisherigen Standby-Phasen, damit nach Änderungen sofort eine saubere neue Messung startet.")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func profileChip(_ title: String, id: String, subtitle: String, color: Color) -> some View {
        let active = prefs.powerProfile == id && prefs.autoLpmOnLock
        return Button {
            prefs.applyPowerProfilePreset(id)
        } label: {
            VStack(spacing: 3) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .opacity(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(active ? color.opacity(0.26) : Color(UIColor.tertiarySystemFill))
            .foregroundColor(active ? color : .primary)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(active ? color : Color.clear, lineWidth: 1.2)
            )
            .cornerRadius(10)
        }
        .buttonStyle(.plain)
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
