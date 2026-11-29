import Foundation
import SwiftUI

@MainActor
final class TelemetryStore: ObservableObject {
    @Published var snapshot: TelemetrySnapshot?
    @Published var history: [LiveHistoryPoint] = []
    @Published var findings: [DiagnosticFinding] = []
    @Published var isLoading: Bool = false
    @Published var autoRefresh: Bool = true
    @Published var refreshIntervalSec: Double = 3.0
    @Published var sampleWindowMs: UInt = 500
    @Published var lastUpdated: Date?
    @Published var lastError: String?
    @Published var rawJSONString: String = ""

    private var pollingTask: Task<Void, Never>?
    private let maxHistoryPoints = 60

    func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self else { break }
                if self.autoRefresh {
                    await self.refreshNow()
                }
                let delayNs = UInt64(max(1.0, self.refreshIntervalSec) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: delayNs)
            }
        }
    }

    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refreshNow() async {
        guard !isLoading else { return }
        isLoading = true
        let sampleMs = self.sampleWindowMs

        let result: Result<(TelemetrySnapshot, String), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let rawData = try BPRootRunner.fetchTelemetryJSON(withSampleMs: sampleMs, limit: 60)
                // Defensively strip any stray non-JSON output before the root '{' object
                let jsonData: Data
                if let braceIdx = rawData.firstIndex(of: UInt8(ascii: "{")) {
                    jsonData = rawData.subdata(in: braceIdx..<rawData.endIndex)
                } else {
                    jsonData = rawData
                }
                let decoded = try JSONDecoder().decode(TelemetrySnapshot.self, from: jsonData)
                let rawText = String(data: jsonData, encoding: .utf8) ?? ""
                return .success((decoded, rawText))
            } catch {
                return .failure(error)
            }
        }.value

        isLoading = false
        switch result {
        case .success(let (snap, raw)):
            self.snapshot = snap
            self.rawJSONString = raw
            self.lastUpdated = Date()
            self.lastError = nil

            if let bat = snap.battery, bat.available {
                let point = LiveHistoryPoint(
                    date: Date(),
                    currentMA: bat.instantAmperageMA ?? 0,
                    watts: bat.powerWatts ?? 0.0,
                    tempC: bat.temperatureC ?? 0.0
                )
                self.history.append(point)
                if self.history.count > self.maxHistoryPoints {
                    self.history.removeFirst(self.history.count - self.maxHistoryPoints)
                }
            }
            self.findings = Self.evaluateDiagnostics(snap)

        case .failure(let err):
            self.lastError = Self.describeError(err)
        }
    }

    private static func describeError(_ error: Error) -> String {
        if let decErr = error as? DecodingError {
            switch decErr {
            case .typeMismatch(let type, let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                return "JSON Typfehler bei '\(path)' (erwartet \(type)): \(ctx.debugDescription)"
            case .keyNotFound(let key, let ctx):
                let path = (ctx.codingPath.map(\.stringValue) + [key.stringValue]).joined(separator: ".")
                return "JSON Feld fehlt: '\(path)'"
            case .valueNotFound(let type, let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                return "JSON Wert nil bei '\(path)' (erwartet \(type))"
            case .dataCorrupted(let ctx):
                let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
                return "JSON ungültig bei '\(path)': \(ctx.debugDescription)"
            @unknown default:
                return decErr.localizedDescription
            }
        }
        return error.localizedDescription
    }

    func buildTextReport() -> String {
        guard let snap = snapshot else { return "Keine Telemetrie-Daten vorhanden." }
        var lines: [String] = []
        lines.append("=== BatteryPulse Diagnosebericht ===")
        lines.append("Gerät: \(snap.deviceModel ?? "?") | iOS: \(snap.osVersion ?? "?") | Root: \(snap.runningAsRoot == true ? "Ja" : "Nein")")

        if let b = snap.battery, b.available {
            lines.append("")
            lines.append("[Akku Hardware]")
            lines.append("Stand: \(b.percent ?? 0)% | Strom: \(b.instantAmperageMA ?? 0) mA | Leistung: \(String(format: "%.2f", b.powerWatts ?? 0)) W | Spannung: \(b.voltageMV ?? 0) mV")
            lines.append("Temp: \(String(format: "%.1f", b.temperatureC ?? 0)) °C | Thermal: \(b.thermalDisplayDE) | Stromsparmodus: \(b.lowPowerMode == true ? "An" : "Aus")")
            lines.append("Kapazität: Design \(b.designCapacityMAh ?? 0) mAh | Nominal \(b.nominalCapacityMAh ?? 0) mAh (\(String(format: "%.1f", b.nominalHealthPercent ?? 0))%) | RohMax \(b.rawMaxCapacityMAh ?? 0) mAh (\(String(format: "%.1f", b.rawHealthPercent ?? 0))%)")
            lines.append("Zyklen: \(b.cycleCount ?? 0) | WeightedRa: \(b.weightedRa.map(String.init) ?? "-") | Qmax: \(b.qmaxMAh.map { "\($0) mAh" } ?? "-")")
        }

        if !findings.isEmpty {
            lines.append("")
            lines.append("[Automatische Hinweise]")
            for f in findings {
                lines.append("- \(f.title): \(f.detail)")
            }
        }

        if let procs = snap.processes, !procs.isEmpty {
            lines.append("")
            lines.append("[Top 10 Verbraucher]")
            for p in procs.prefix(10) {
                let tw = p.injectedTweaks.isEmpty ? "" : " | Tweaks: \(p.injectedTweaks.prefix(3).joined(separator: ", "))"
                lines.append("PID \(p.pid) \(p.name): CPU \(String(format: "%.1f", p.cpuPercent))% | Wkup \(String(format: "%.1f", p.wakeupsPerSec))/s | \(String(format: "%.0f", p.energyMw)) mW | RAM \(String(format: "%.0f", p.physFootprintMB)) MB\(tw)")
            }
        }

        if let crashes = snap.crashes, (crashes.crashLoopProcesses > 0 || crashes.totalCrashes24h > 0) {
            lines.append("")
            lines.append("[Crashes 24h] Gesamt: \(crashes.totalCrashes24h) | Jetsam: \(crashes.jetsamEvents24h) | Crash-Loops: \(crashes.crashLoopProcesses)")
            for c in crashes.entries.prefix(5) {
                lines.append("- \(c.processName): \(c.count24h)x (24h), \(c.count1h)x (1h)\(c.isCrashLoop ? " [CRASH-LOOP]" : "")")
            }
        }

        return lines.joined(separator: "\n")
    }

    private static func evaluateDiagnostics(_ snap: TelemetrySnapshot) -> [DiagnosticFinding] {
        var list: [DiagnosticFinding] = []

        if snap.runningAsRoot != true {
            list.append(DiagnosticFinding(
                severity: .warning,
                title: "Root-Helper läuft eingeschränkt",
                detail: "battmon hat aktuell keine Root-Rechte (UID != 0). Manche System-Daemons liefern daher keine CPU-/Wakeup-Werte."
            ))
        }

        if let bat = snap.battery, bat.available {
            let ma = bat.instantAmperageMA ?? 0
            let charging = bat.isCharging ?? false
            if !charging && ma <= -700 {
                list.append(DiagnosticFinding(
                    severity: .critical,
                    title: "Sehr hoher Entladestrom (\(ma) mA)",
                    detail: "Über 700 mA Entladung (\(String(format: "%.2f", abs(bat.powerWatts ?? 0))) W). Prüfe sofort den Tab 'Prozesse' auf CPU- oder Wakeup-Spitzen."
                ))
            } else if !charging && ma <= -400 {
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Erhöhter Stromverbrauch (\(ma) mA)",
                    detail: "Im ruhigen Betrieb sollte ein iPhone 14 Pro deutlich unter -250 mA liegen (mit aktivem Display ~180–320 mA)."
                ))
            }

            if let temp = bat.temperatureC, temp >= 38.0 {
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Akku ist warm (\(String(format: "%.1f", temp)) °C)",
                    detail: "Dauerhafte Temperaturen über 38 °C deuten auf Hintergrundlast oder Modem-/Tweak-Aktivität hin und beschleunigen Akkuverschleiß."
                ))
            }

            // Replacement battery sanity check
            if let design = bat.designCapacityMAh, design > 0 {
                let rawPct = bat.rawHealthPercent ?? 0
                let nomPct = bat.nominalHealthPercent ?? 0
                let cycles = bat.cycleCount ?? 0
                if rawPct > 0 && rawPct < 85.0 {
                    list.append(DiagnosticFinding(
                        severity: .warning,
                        title: "Roh-Kapazität unter Erwartung (\(String(format: "%.1f", rawPct))%)",
                        detail: "Roh-Max \(bat.rawMaxCapacityMAh ?? 0) mAh vs. Design \(design) mAh (Nominal \(String(format: "%.1f", nomPct))%, \(cycles) Zyklen). Bei einem frisch getauschten Akku könnte der BMS-Chip noch nicht kalibriert sein oder eine minderwertige Zelle verbaut sein."
                    ))
                }
                if let ra = bat.weightedRa, ra >= 220 {
                    list.append(DiagnosticFinding(
                        severity: .warning,
                        title: "Hoher Akku-Innenwiderstand (Ra = \(ra))",
                        detail: "Ein erhöhter Innenwiderstand führt zu stärkerem Spannungsabfall unter Last und kürzerer Laufzeit."
                    ))
                }
            }
        }

        // Crash-loop check
        if let crashes = snap.crashes {
            let loops = crashes.entries.filter { $0.isCrashLoop }
            if !loops.isEmpty {
                let names = loops.prefix(3).map { "\($0.processName) (\($0.count24h)x)" }.joined(separator: ", ")
                list.append(DiagnosticFinding(
                    severity: .critical,
                    title: "Crash-Loop erkannt (\(loops.count) Daemon(s))",
                    detail: "\(names) stürzt wiederholt ab und wird von launchd neu gestartet — einer der häufigsten versteckten Akkufresser unter Dopamine!"
                ))
            }
            if crashes.jetsamEvents24h >= 5 {
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Viele Jetsam-Events (\(crashes.jetsamEvents24h) in 24h)",
                    detail: "Hoher RAM-Druck erzwingt häufiges Neustarten von Apps/Daemons, was zusätzlich Energie kostet."
                ))
            }
        }

        // High wakeup process check
        if let procs = snap.processes {
            let wakeCulprits = procs.filter { $0.wakeupsPerSec >= 60.0 }
            if let top = wakeCulprits.first {
                let tweakHint = top.injectedTweaks.isEmpty ? "" : " (injizierte Tweaks: \(top.injectedTweaks.prefix(3).joined(separator: ", ")))"
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Hohe Wakeup-Rate: \(top.name) (\(String(format: "%.0f", top.wakeupsPerSec))/s)",
                    detail: "Viele CPU-Wakeups verhindern den Deep-Sleep des A16-Chips\(tweakHint)."
                ))
            }
        }

        if list.isEmpty {
            list.append(DiagnosticFinding(
                severity: .ok,
                title: "Aktuell keine kritischen Anomalien",
                detail: "Stromfluss, Temperatur, Wakeups und Crash-Logs sehen in dieser Momentaufnahme unauffällig aus."
            ))
        }

        return list
    }
}
