import SwiftUI

struct DaemonTestsView: View {
    @EnvironmentObject private var telemetry: TelemetryStore
    @EnvironmentObject private var tests: DaemonTestStore
    @State private var target = DaemonTestTarget.watch
    @State private var showPauseConfirmation = false
    @State private var showCancelConfirmation = false

    var body: some View {
        List {
            if let error = tests.error {
                Section {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundColor(.orange)
                }
            }

            if let active = tests.state.active {
                Section {
                    Text(active.target.rawValue).font(.headline)
                    Text("Start \(Date(timeIntervalSince1970: active.baseline.timestamp).formatted(date: .abbreviated, time: .shortened)) · \(active.baseline.batteryPercent) %")
                    if active.injectionOverride != nil {
                        Text(active.restartObserved ? "Dienstneustart bei der Startmessung erkannt." : "Der Dienst muss neu starten, bevor Choicy die Einstellung anwendet. Danach die Startmessung erneut aufnehmen.")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }

                    Button("Startmessung erneut aufnehmen") {
                        Task { await tests.recaptureBaseline(telemetry: telemetry) }
                    }
                    Button("Abschluss messen und Einstellung wiederherstellen") {
                        Task { await tests.finish(telemetry: telemetry) }
                    }
                    Button("Test abbrechen und Einstellung wiederherstellen", role: .destructive) {
                        showCancelConfirmation = true
                    }
                } header: {
                    Text("Laufender Test")
                } footer: {
                    Text("Lass das iPhone für die gesamte Messung vom Ladegerät getrennt. Die Messung liest den Akkustand am Anfang und am Ende.")
                }
            } else {
                Section {
                    Picker("Dienst", selection: $target) {
                        ForEach(DaemonTestTarget.allCases) { candidate in
                            Text(candidate.title).tag(candidate)
                        }
                    }
                    Button("Nur beobachten") {
                        Task { await tests.begin(target: target, pauseInjection: false, telemetry: telemetry) }
                    }
                    Button("Tweak-Injektion pausieren") {
                        showPauseConfirmation = true
                    }
                    .disabled(!tests.choicyAvailable)
                } header: {
                    Text("Neue Messung")
                } footer: {
                    Text(tests.choicyAvailable
                         ? "Für einen Vergleich zwei ähnliche Phasen von mindestens 30 Minuten zwischen 30 und 85 % Akkustand messen."
                         : "Für den Eingriff braucht BatteryPulse eine vorhandene Choicy-Konfiguration. Beobachtungen sind bereits möglich.")
                }
                .disabled(!tests.storageAvailable)
            }

            if let pair = comparison, let baselineRate = pair.baseline.rate, let interventionRate = pair.intervention.rate {
                Section {
                    Text("Beobachtung · \(baselineRate.formatted(.number.precision(.fractionLength(1)))) mAh/h")
                    Text("Choicy-Pause · \(interventionRate.formatted(.number.precision(.fractionLength(1)))) mAh/h")
                } header: {
                    Text("Vergleich für \(pair.baseline.target.rawValue)")
                } footer: {
                    Text("Für die Einordnung dieselben Bedingungen verwenden, etwa WLAN, Always-On-Display und Stromsparmodus.")
                }
            }

            if !tests.state.recent.isEmpty {
                Section("Letzte Messungen") {
                    ForEach(tests.state.recent) { result in
                        resultRow(result)
                    }
                }
            }
        }
        .navigationTitle("Daemon-Tests")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(tests.busy)
        .overlay(alignment: .bottom) {
            if tests.busy {
                ProgressView("Messung läuft")
                    .padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .padding()
            }
        }
        .confirmationDialog("Tweak-Injektion für \(target.rawValue) pausieren?", isPresented: $showPauseConfirmation, titleVisibility: .visible) {
            Button("Für diesen Test pausieren") {
                Task { await tests.begin(target: target, pauseInjection: true, telemetry: telemetry) }
            }
        } message: {
            Text("BatteryPulse ändert den einzelnen Schalter in Choicy. Der Dienst selbst bleibt aktiv. Nach einem Neustart des Dienstes gilt die Einstellung, bis du sie über den Test wiederherstellst.")
        }
        .confirmationDialog("Messung verwerfen?", isPresented: $showCancelConfirmation, titleVisibility: .visible) {
            Button("Wiederherstellen und abbrechen", role: .destructive) {
                tests.cancel()
            }
        } message: {
            Text("Eine geänderte Choicy-Einstellung wird auf den vorherigen Wert zurückgesetzt.")
        }
    }

    private var comparison: (baseline: DaemonTestResult, intervention: DaemonTestResult)? {
        let service = tests.state.active?.target ?? target
        let eligible = tests.state.recent.filter { $0.target == service && $0.rate != nil }
        guard let baseline = eligible.first(where: { !$0.pausedInjection }),
              let intervention = eligible.first(where: { $0.pausedInjection && $0.restartObserved }) else { return nil }
        return (baseline, intervention)
    }

    private func resultRow(_ result: DaemonTestResult) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(result.target.rawValue).font(.headline)
            Text(result.pausedInjection
                 ? (result.restartObserved ? "Choicy-Pause · Neustart beobachtet" : "Choicy-Pause · Neustart nicht bestätigt")
                 : "Beobachtung")
                .foregroundColor(.secondary)
            Text("\(Int(result.duration / 60)) Min. · \(result.baseline.batteryPercent) → \(result.end.batteryPercent) %")
            if let rate = result.rate {
                Text("\(rate.formatted(.number.precision(.fractionLength(1)))) mAh/h Entladung")
            }
            if let cpu = result.cpuDelta {
                Text("\(cpu.formatted(.number.precision(.fractionLength(1)))) s CPU-Zeit im Messfenster")
            } else {
                Text(result.processRestarted ? "Dienst wechselte die Prozessinstanz." : "CPU-Differenz nicht verfügbar.")
                    .foregroundColor(.secondary)
            }
        }
        .font(.subheadline)
        .padding(.vertical, 3)
    }
}
