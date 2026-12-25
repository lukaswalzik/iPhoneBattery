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
    @State private var showGuideSheet: Bool = false
    @State private var showNanoTimeKitConfirm: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("Stromspar-Profile (1-Tap)"),
                    footer: Text("Empfehlung: „Alltag Sparsam“ aktiviert sofortigen Auto-Stromsparmodus im Standby und ab 40 % Akkustand — wirkt live ohne Respring.")
                ) {
                    HStack(spacing: 8) {
                        profileChip("Ausgeglichen", id: "balanced", subtitle: "2m · 30%", color: .cyan)
                        profileChip("Alltag Sparsam", id: "eco", subtitle: "Sofort · 40%", color: .green)
                        profileChip("Max Akku", id: "ultra", subtitle: "Sofort · 60%", color: .orange)
                    }
                    .padding(.vertical, 4)
                }

                Section(
                    header: Text("Apple-Watch-Dienst pausieren (Ohne Watch)"),
                    footer: Text("100 % sicher & umkehrbar: Verändert keine Systemdateien. Ein normaler iPhone-Neustart (Reboot) startet den Dienst jederzeit automatisch wieder.")
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("nanotimekitcompaniond", systemImage: "applewatch.slash")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            nanoTimeKitStatusBadge
                        }
                        Text("Gehört eigentlich zur Apple Watch, läuft auf iOS 16 aber teils auch ohne Watch regelmäßig an (~10 % Energie). Wenn du keine Apple Watch hast, kannst du ihn hier risikofrei pausieren.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 2)

                    if let notice = tweakManager.nanoTimeKitNotice {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.green)
                    }

                    if let err = tweakManager.errorMessage {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }

                    Button {
                        showNanoTimeKitConfirm = true
                    } label: {
                        Label(
                            tweakManager.nanoTimeKitPaused
                                ? "Watch-Dienst wieder starten"
                                : "Watch-Dienst jetzt pausieren",
                            systemImage: tweakManager.nanoTimeKitPaused ? "play.circle.fill" : "pause.circle.fill"
                        )
                        .foregroundColor(tweakManager.nanoTimeKitPaused ? .green : .orange)
                    }
                    .disabled(tweakManager.isBusy || !tweakManager.nanoTimeKitLaunchctlAvailable)
                }

                Section(
                    header: Text("iOS-Spar-Cockpit (Direktsprünge)"),
                    footer: Text("Öffnet direkt die wirksamsten Original-iOS-Einstellungen. Alles ganz normale iOS-Schalter ohne Risiko.")
                ) {
                    settingsJumpRow(
                        icon: "sparkles",
                        color: .purple,
                        title: "Siri & Suchen",
                        detail: "Vorschläge für Suche, Sperr- & Homescreen ausschalten (bremst duetexpertd).",
                        urlString: "App-Prefs:root=SIRI"
                    )
                    settingsJumpRow(
                        icon: "antenna.radiowaves.left.and.right",
                        color: .red,
                        title: "Mobilfunk (5G / LTE)",
                        detail: "Bei schwachem Netz auf LTE stellen & ganz unten „WLAN-Unterstützung“ ausschalten.",
                        urlString: "App-Prefs:root=MOBILE_DATA_SETTINGS_ID"
                    )
                    settingsJumpRow(
                        icon: "arrow.triangle.2.circlepath.circle",
                        color: .blue,
                        title: "Hintergrundaktualisierung",
                        detail: "Für Social-Media-Apps (Instagram, YouTube usw.) oder komplett ausschalten.",
                        urlString: "App-Prefs:root=General&path=AUTO_CONTENT_DOWNLOAD"
                    )
                    settingsJumpRow(
                        icon: "location.fill",
                        color: .green,
                        title: "Ortungsdienste & GPS",
                        detail: "Apps von „Immer“ auf „Beim Verwenden“ · unter Systemdienste „Wichtige Orte“ aus.",
                        urlString: "App-Prefs:root=Privacy&path=LOCATION"
                    )
                    settingsJumpRow(
                        icon: "display",
                        color: .cyan,
                        title: "60 Hz Bildrate beschränken",
                        detail: "Begrenzt 120 Hz ProMotion auf 60 Hz — entlastet backboardd & GPU im Alltag spürbar.",
                        urlString: "App-Prefs:root=ACCESSIBILITY&path=MOTION_TITLE"
                    )
                    settingsJumpRow(
                        icon: "photo.on.rectangle.angled",
                        color: .orange,
                        title: "Hintergrund & Sperrbildschirm",
                        detail: "Animierte Wetter-/Astronomie-Hintergründe & Sperrbildschirm-Widgets ziehen extra CPU.",
                        urlString: "App-Prefs:root=Wallpaper"
                    )
                }

                Section(
                    header: Text("Aktive Stromspar-Automatik (Tweak v0.7.1)"),
                    footer: Text("Standby-LPM schaltet beim Sperren automatisch in den Stromsparmodus und beim Entsperren zurück. Schaltest du LPM unter der Aktiv-Schwelle manuell aus (Kontrollzentrum/Einstellungen), respektiert BatteryPulse das dauerhaft — erst nach dem Aufladen über die Schwelle greift die Automatik wieder.")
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
                    footer: Text("Blockiert über Choicy nur Jailbreak-Tweaks in Hintergrund-Daemons (die iOS-Dienste selbst laufen normal weiter). Verhindert Crash-Loops und unnötige Tweak-Last.")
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
                    footer: Text("120 Hz ProMotion und Animationen belasten backboardd und GPU. Falls der direkte 60-Hz-Schalter auf deiner iOS-Version nicht greift, nutze oben im Spar-Cockpit „60 Hz Bildrate beschränken“.")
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
                    infoLine("Paket", "com.lukaswalzik.batterypulse v0.7.1")
                }
            }
            .navigationTitle("Steuerung")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showGuideSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                }
            }
            .task {
                await tweakManager.refreshNanoTimeKitStatus()
            }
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
            .confirmationDialog(
                tweakManager.nanoTimeKitPaused ? "nanotimekitcompaniond wieder starten?" : "nanotimekitcompaniond temporär pausieren?",
                isPresented: $showNanoTimeKitConfirm,
                titleVisibility: .visible
            ) {
                Button(
                    tweakManager.nanoTimeKitPaused ? "Jetzt wieder starten" : "Sicher pausieren (bis Reboot)",
                    role: tweakManager.nanoTimeKitPaused ? nil : .destructive
                ) {
                    let shouldPause = !tweakManager.nanoTimeKitPaused
                    Task { await tweakManager.setNanoTimeKitPaused(shouldPause, telemetry: telemetry) }
                }
            } message: {
                Text(tweakManager.nanoTimeKitPaused
                     ? "Lädt \(tweakManager.nanoTimeKitLabel) wieder in launchd. Falls iOS 16 den Cache-Neustart ablehnt, startet ein normaler iPhone-Neustart den Dienst automatisch."
                     : "Entlädt \(tweakManager.nanoTimeKitLabel) temporär per launchctl bootout. Es werden keine Systemdateien verändert — nach einem Neustart läuft der Dienst automatisch wieder normal.")
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showGuideSheet) {
            GuideSheetView()
        }
    }

    private var nanoTimeKitStatusBadge: some View {
        let label: String
        let color: Color
        if !tweakManager.nanoTimeKitStatusChecked {
            label = "Prüfe…"
            color = .secondary
        } else if !tweakManager.nanoTimeKitLaunchctlAvailable {
            label = "Kein launchctl"
            color = .orange
        } else if tweakManager.nanoTimeKitPaused {
            label = "Pausiert"
            color = .green
        } else if tweakManager.nanoTimeKitRunning {
            label = "Läuft · PID \(tweakManager.nanoTimeKitPID)"
            color = .orange
        } else {
            label = "Aktiv (Bereit)"
            color = .cyan
        }

        return Text(label)
            .font(.caption2.weight(.bold).monospacedDigit())
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.2))
            .foregroundColor(color)
            .cornerRadius(6)
    }

    private func settingsJumpRow(icon: String, color: Color, title: String, detail: String, urlString: String) -> some View {
        Button {
            openSettingsURL(urlString)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.body)
                    .frame(width: 22)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                    Text(detail)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "arrow.up.forward.app")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 3)
            }
            .padding(.vertical, 2)
        }
    }

    private func openSettingsURL(_ primary: String) {
        if let url = URL(string: primary) {
            UIApplication.shared.open(url, options: [:]) { success in
                if !success, let fallback = URL(string: "App-Prefs:root=General") {
                    UIApplication.shared.open(fallback)
                }
            }
        }
    }

    private func profileChip(_ title: String, id: String, subtitle: String, color: Color) -> some View {
        let active = prefs.powerProfile == id && prefs.autoLpmOnLock
        return VStack(spacing: 3) {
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
        .contentShape(Rectangle())
        .onTapGesture {
            prefs.applyPowerProfilePreset(id)
        }
        .accessibilityAddTraits(.isButton)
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
