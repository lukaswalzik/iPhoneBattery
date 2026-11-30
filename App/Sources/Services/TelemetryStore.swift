import Foundation
import SwiftUI

@MainActor
final class TelemetryStore: ObservableObject {
    @Published var snapshot: TelemetrySnapshot?
    @Published var cachedPowerlog: PowerlogSummary?
    @Published var history: [LiveHistoryPoint] = []
    @Published var findings: [DiagnosticFinding] = []
    @Published var isLoading: Bool = false
    @Published var autoRefresh: Bool = true
    @Published var refreshIntervalSec: Double = 3.0
    @Published var sampleWindowMs: UInt = 500
    @Published var lastUpdated: Date?
    @Published var lastPowerlogFetch: Date?
    @Published var lastError: String?
    @Published var rawJSONString: String = ""

    private var pollingTask: Task<Void, Never>?
    private let maxHistoryPoints = 60
    private var cachedPowerlogJSON: [String: Any]?

    var activePowerlog: PowerlogSummary? {
        snapshot?.powerlog ?? cachedPowerlog
    }

    func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self else { break }
                if self.autoRefresh {
                    await self.refreshNow(forcePowerlog: false)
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

    func refreshNow(forcePowerlog: Bool = true) async {
        guard !isLoading else { return }
        isLoading = true
        let sampleMs = self.sampleWindowMs
        let needPowerlog = forcePowerlog || lastPowerlogFetch == nil || Date().timeIntervalSince(lastPowerlogFetch!) >= 60.0

        let result: Result<(TelemetrySnapshot, String), Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try Self.readSnapshot(sampleMs: sampleMs, includePowerlog: needPowerlog))
            } catch {
                return .failure(error)
            }
        }.value

        isLoading = false
        switch result {
        case .success(let (snap, raw)):
            self.snapshot = snap
            if let pl = snap.powerlog,
               let object = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
               let block = object["powerlog"] as? [String: Any] {
                self.cachedPowerlog = pl
                self.cachedPowerlogJSON = block
                self.lastPowerlogFetch = Date()
            }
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
            self.findings = Self.evaluateDiagnostics(snap, powerlog: self.activePowerlog)

        case .failure(let err):
            self.lastError = Self.describeError(err)
        }
    }

    func captureDaemonTestSnapshot() async throws -> TelemetrySnapshot {
        guard !isLoading else { throw DaemonTestError.measurementBusy }
        isLoading = true
        defer { isLoading = false }
        let sampleMs = sampleWindowMs
        return try await Task.detached(priority: .userInitiated) {
            try Self.readSnapshot(sampleMs: sampleMs, includePowerlog: false).0
        }.value
    }

    private nonisolated static func readSnapshot(sampleMs: UInt, includePowerlog: Bool) throws -> (TelemetrySnapshot, String) {
        let rawData = try BPRootRunner.fetchTelemetryJSON(withSampleMs: sampleMs, limit: 0, includePowerlog: includePowerlog)
        let jsonData: Data
        if let braceIdx = rawData.firstIndex(of: UInt8(ascii: "{")) {
            jsonData = rawData.subdata(in: braceIdx..<rawData.endIndex)
        } else {
            jsonData = rawData
        }
        let snapshot = try JSONDecoder().decode(TelemetrySnapshot.self, from: jsonData)
        return (snapshot, String(data: jsonData, encoding: .utf8) ?? "")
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

    func buildJSONReport(daemonTests: [DaemonTestResult] = []) -> String? {
        guard var export = (try? JSONSerialization.jsonObject(with: Data(rawJSONString.utf8))) as? [String: Any] else {
            return nil
        }
        export["powerlog"] = cachedPowerlogJSON ?? ["available": false, "error": "Powerlog wurde noch nicht abgefragt."]
        if let lastPowerlogFetch {
            export["powerlogReadTimestamp"] = lastPowerlogFetch.timeIntervalSince1970
        }
        export["stale"] = lastError != nil
        if !daemonTests.isEmpty, let data = try? JSONEncoder().encode(daemonTests),
           let results = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            export["daemonTests"] = results
        }
        guard let data = try? JSONSerialization.data(withJSONObject: export, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func buildTextReport() -> String {
        guard let snap = snapshot else { return "Keine Telemetrie-Daten vorhanden." }
        var lines: [String] = []
        lines.append("=== BatteryPulse Diagnosebericht v\(snap.version ?? "0.4.0") ===")
        lines.append("Gerät: \(snap.deviceModel ?? "?") | iOS: \(snap.osVersion ?? "?") | Root: \(snap.runningAsRoot == true ? "Ja" : "Nein")")
        if let lastUpdated {
            lines.append("Messung: \(lastUpdated.formatted(date: .abbreviated, time: .standard))")
        }
        if lastError != nil {
            lines.append("Letzte Aktualisierung fehlgeschlagen. Bericht zeigt die vorige Messung.")
        }

        if let b = snap.battery, b.available {
            lines.append("")
            lines.append("[Akku Hardware]")
            lines.append("Stand: \(b.percent ?? 0)% | Strom: \(b.instantAmperageMA ?? 0) mA | Leistung: \(String(format: "%.2f", b.powerWatts ?? 0)) W | Spannung: \(b.voltageMV ?? 0) mV")
            let aodStr = b.alwaysOnDisplay.map { $0 ? "An" : "Aus" } ?? "-"
            lines.append("Temp: \(String(format: "%.1f", b.temperatureC ?? 0)) °C | Thermal: \(b.thermalDisplayDE) | LPM: \(b.lowPowerMode == true ? "An" : "Aus") | AOD: \(aodStr)")
            lines.append("Kapazität: Design \(b.designCapacityMAh ?? 0) mAh | Nominal \(b.nominalCapacityMAh ?? 0) mAh (\(String(format: "%.1f", b.nominalHealthPercent ?? 0))%) | RohMax \(b.rawMaxCapacityMAh ?? 0) mAh (\(String(format: "%.1f", b.rawHealthPercent ?? 0))%)")
            lines.append("Zyklen: \(b.cycleCount ?? 0) | WeightedRa: \(b.weightedRa.map(String.init) ?? "-") | Qmax: \(b.qmaxMAh.map { "\($0) mAh" } ?? "-")")
        }

        if let st = snap.standby, st.sessionCount > 0 {
            lines.append("")
            lines.append("[Standby]")
            lines.append("Auswertbar: \(st.validSessionCount ?? 0) von \(st.sessionCount) Phasen")
            if (st.validSessionCount ?? 0) > 0 {
                lines.append("Ø \(String(format: "%.1f", st.avgStandbyMA)) mA Entladung (\(String(format: "%.2f", st.avgPercentPerHour)) % der Designkapazität pro h)")
            }
            if let lpmMA = st.avgStandbyMALpm, let normMA = st.avgStandbyMANormal {
                lines.append("Gruppenmittel: Auto-LPM \(String(format: "%.1f", lpmMA)) mA · LPM an beiden Enden aus \(String(format: "%.1f", normMA)) mA")
            }
        }

        if let pl = activePowerlog, pl.available {
            lines.append("")
            lines.append("[Apple Powerlog · bis zu 24 h an protokollierten Daten]")
            if let subs = pl.subsystems, !subs.isEmpty {
                let subLine = subs.prefix(6).map { "\($0.name) \(String(format: "%.1f", $0.percent))%" }.joined(separator: " | ")
                lines.append("Subsysteme: \(subLine)")
            }
            if let nodes = pl.topNodes, !nodes.isEmpty {
                lines.append("Führende Powerlog-Einträge (Anteil an der erfassten Energie):")
                for n in nodes.prefix(8) {
                    lines.append("  - \(n.name): \(String(format: "%.1f", n.percent))%")
                }
            }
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
            lines.append("[Top 10 Live-Prozesse]")
            for p in procs.prefix(10) {
                let tw = p.injectedTweaks.isEmpty ? "" : " | Tweaks: \(p.injectedTweaks.prefix(3).joined(separator: ", "))"
                let mwPart = p.energyMw > 0.5 ? " | \(String(format: "%.0f", p.energyMw)) mW" : ""
                lines.append("PID \(p.pid) \(p.name): CPU \(String(format: "%.1f", p.cpuPercent))% | Wkup \(String(format: "%.1f", p.wakeupsPerSec))/s\(mwPart) | RAM \(String(format: "%.0f", p.physFootprintMB)) MB\(tw)")
            }
        }

        if let crashes = snap.crashes, (crashes.crashLoopProcesses > 0 || crashes.totalCrashes24h > 0) {
            lines.append("")
            lines.append("[Crashes 24h] Gesamt: \(crashes.totalCrashes24h) | Jetsam: \(crashes.jetsamEvents24h) | Crash-Loops: \(crashes.crashLoopProcesses)")
            for c in crashes.entries.prefix(6) {
                let exc = (c.exceptionType ?? "").isEmpty ? "" : " | \(c.exceptionType!)"
                let sus = (c.suspectTweaks ?? []).isEmpty ? "" : " | Backtrace-Tweaks: \((c.suspectTweaks ?? []).prefix(4).joined(separator: ", "))"
                lines.append("- \(c.processName): \(c.count24h)x (24h), \(c.count1h)x (1h)\(c.isCrashLoop ? " [CRASH-LOOP]" : "")\(exc)\(sus)")
            }
        }

        return lines.joined(separator: "\n")
    }

    private static func evaluateDiagnostics(_ snap: TelemetrySnapshot, powerlog: PowerlogSummary?) -> [DiagnosticFinding] {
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
                    detail: "Über 700 mA Entladung (\(String(format: "%.2f", abs(bat.powerWatts ?? 0))) W). Prüfe Powerlog 24h (Display/5G) und den Tab 'Prozesse'."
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
                    detail: "Dauerhafte Temperaturen über 38 °C deuten auf Hintergrundlast oder Modem-/Tweak-Aktivität hin."
                ))
            }

            if bat.alwaysOnDisplay == true {
                list.append(DiagnosticFinding(
                    severity: .info,
                    title: "Always-On Display ist aktiv",
                    detail: "Das Always-On Display des iPhone 14 Pro verbraucht im Standby typischerweise ~0,6–1,0 %/Stunde zusätzlich."
                ))
            }

            if let design = bat.designCapacityMAh, design > 0 {
                let rawPct = bat.rawHealthPercent ?? 0
                let nomPct = bat.nominalHealthPercent ?? 0
                let cycles = bat.cycleCount ?? 0
                if rawPct > 0 && rawPct < 85.0 {
                    list.append(DiagnosticFinding(
                        severity: .warning,
                        title: "Roh-Kapazität unter Erwartung (\(String(format: "%.1f", rawPct))%)",
                        detail: "Roh-Max \(bat.rawMaxCapacityMAh ?? 0) mAh vs. Design \(design) mAh (Nominal \(String(format: "%.1f", nomPct))%, \(cycles) Zyklen)."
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

        if let st = snap.standby, (st.validSessionCount ?? 0) > 0 {
            if st.avgStandbyMA >= 60.0 || st.avgPercentPerHour >= 2.0 {
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Erhöhter Standby-Verbrauch (-\(String(format: "%.0f", st.avgStandbyMA)) mA / \(String(format: "%.1f", st.avgPercentPerHour))%/h)",
                    detail: "Gesunder Screen-Off-Verbrauch liegt bei 15–35 mA (~0,5–1,1 %/h). Aktiviere im Tab 'Steuerung' den Auto-Stromsparmodus im Standby."
                ))
            }
        }

        if let crashes = snap.crashes {
            let loops = crashes.entries.filter { $0.isCrashLoop }
            if !loops.isEmpty {
                let desc = loops.prefix(2).map { entry -> String in
                    let sus = (entry.suspectTweaks ?? []).prefix(2).joined(separator: ", ")
                    return sus.isEmpty
                        ? "\(entry.processName) (\(entry.count24h)x)"
                        : "\(entry.processName) (\(entry.count24h)x · Tweaks: \(sus))"
                }.joined(separator: "; ")
                list.append(DiagnosticFinding(
                    severity: .critical,
                    title: "Crash-Loop erkannt (\(loops.count) Daemon(s))",
                    detail: "\(desc) — Tippe im Tab 'Prozesse' auf den Crash-Alarm für den vollständigen Backtrace."
                ))
            }
            if crashes.jetsamEvents24h >= 5 {
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Viele Jetsam-Events (\(crashes.jetsamEvents24h) in 24h)",
                    detail: "Hoher RAM-Druck erzwingt häufiges Neustarten von Apps/Daemons."
                ))
            }
        }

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

        if let powerlog, powerlog.available, let top = powerlog.topNodes?.first {
            let detail = top.name == "nanotimekitcompaniond"
                ? "iOS-Dienst für Watch-bezogene Aufgaben. Ein Eintrag allein belegt keine gekoppelte Watch. Anteil an den ausgewerteten Powerlog-Daten."
                : "Powerlog ordnet diesem Eintrag \(String(format: "%.1f", top.percent)) % der ausgewerteten Energie zu."
            list.append(DiagnosticFinding(severity: .info, title: "Powerlog: \(top.name)", detail: detail))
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
