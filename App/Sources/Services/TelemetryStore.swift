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
        lines.append("=== BatteryPulse Diagnosebericht v\(snap.version ?? "0.6.2") ===")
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
            if let ovCount = st.overnightSessionCount, ovCount > 0,
               let ovMA = st.overnightAvgMA, let ovPct = st.overnightAvgPercentPerHour, let ovMin = st.overnightTotalMinutes {
                lines.append("Nacht-/Langzeit-Standby (≥3h): \(ovCount) Phase(n), \(String(format: "%.1f", ovMin / 60.0)) h · Ø \(String(format: "%.1f", ovMA)) mA (\(String(format: "%.2f", ovPct)) %/h)")
            }
            if let shCount = st.shortStandbySessionCount, shCount > 0, let shMA = st.shortStandbyAvgMA {
                lines.append("Kurz-Standby (10–30 Min.): \(shCount) Phase(n) · Ø \(String(format: "%.1f", shMA)) mA")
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
            if let trend = pl.dailyTrend7d, trend.count > 1 {
                lines.append("[Powerlog 7-Tage-Trend (\(String(format: "%.1f", pl.spanDays ?? Double(trend.count))) Tage)]")
                for day in trend {
                    lines.append("  - \(day.dayLabelDE): Top-Eintrag \(day.topConsumer) (\(String(format: "%.1f", day.topConsumerPercent))%) · \(day.topSubsystem) (\(String(format: "%.0f", day.topSubsystemPercent))%)")
                }
            }
        }

        if let daemons = snap.launchDaemons?.filter({ $0.running }), !daemons.isEmpty {
            lines.append("")
            lines.append("[Laufende Jailbreak-LaunchDaemons (\(daemons.count))]")
            for ld in daemons.prefix(6) {
                lines.append("  - \(ld.execName) (PID \(ld.pid)): Live \(String(format: "%.1f", ld.cpuPercent))% (Sys \(String(format: "%.1f", ld.systemCpuPercent))%) | Gesamt \(String(format: "%.0f", ld.totalCpuSec))s")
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

    private static func normalizedGroupName(for procName: String) -> String {
        let suffixes = [" Helper", " (GPU)", " (Networking)", " WebContent", " Extension", "Service"]
        for suffix in suffixes {
            if let range = procName.range(of: suffix, options: .caseInsensitive), range.lowerBound > procName.startIndex {
                return String(procName[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        return procName
    }

    private static func normalizedTweakKey(_ name: String) -> String {
        let lower = name.lowercased()
            .replacingOccurrences(of: "1", with: "i")
            .replacingOccurrences(of: "0", with: "o")
        return String(lower.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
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

        if let st = snap.standby {
            if (st.validSessionCount ?? 0) > 0 && (st.avgStandbyMA >= 60.0 || st.avgPercentPerHour >= 2.0) {
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Erhöhter Standby-Verbrauch (-\(String(format: "%.0f", st.avgStandbyMA)) mA / \(String(format: "%.1f", st.avgPercentPerHour))%/h)",
                    detail: "Gesunder Screen-Off-Verbrauch liegt bei 15–35 mA (~0,5–1,1 %/h). Aktiviere im Tab 'Steuerung' den Auto-Stromsparmodus im Standby."
                ))
            }
            if let shCount = st.shortStandbySessionCount, shCount >= 3, let shMA = st.shortStandbyAvgMA, shMA >= 80.0 {
                let nightInfo: String
                if let ovMA = st.overnightAvgMA, (st.overnightSessionCount ?? 0) > 0 {
                    nightInfo = " Langzeit-/Nacht-Standby liegt hingegen bei \(String(format: "%.0f", ovMA)) mA."
                } else {
                    nightInfo = ""
                }
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Hoher Kurz-Standby-Nachlauf (Ø \(String(format: "%.0f", shMA)) mA)",
                    detail: "In den ersten 10–30 Min. nach dem Sperren (\(shCount) Phasen) zieht das Gerät stark nach.\(nightInfo) Auto-LPM mit 1–2 Min. Verzögerung dämpft genau diese Phasen."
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
                    title: "Crash-Loop erkannt (\(loops.count) Prozess(e))",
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
            // Watchdog: Critical Runaway-CPU / Kernel-Loop detector (e.g., nicehelper at 99% sys-CPU with 0 wakeups!)
            let runaways = procs.filter { p in
                (p.cpuPercent >= 50.0 || p.systemCpuPercent >= 25.0) && p.name != "BatteryPulse"
            }.sorted { $0.cpuPercent > $1.cpuPercent }
            if let runner = runaways.first {
                let sysNote = runner.systemCpuPercent >= 25.0
                    ? " (davon \(String(format: "%.0f", runner.systemCpuPercent))% Kernel-CPU — möglicher Busy-Loop!)"
                    : ""
                let killHint = runner.isProtectedFromKill
                    ? " Prüfe im Tab 'Prozesse' die Ursache."
                    : " Tippe im Tab 'Prozesse' auf \(runner.name), um den Prozess direkt zu beenden."
                list.append(DiagnosticFinding(
                    severity: .critical,
                    title: "Runaway-Prozess: \(runner.name) (\(String(format: "%.0f", runner.cpuPercent))% CPU)",
                    detail: "PID \(runner.pid) hängt auf extrem hoher CPU-Last\(sysNote).\(killHint)"
                ))
            }

            let wakeCulprits = procs.filter { $0.wakeupsPerSec >= 60.0 }
            if let top = wakeCulprits.first {
                let tweakHint = top.injectedTweaks.isEmpty ? "" : " (injizierte Tweaks: \(top.injectedTweaks.prefix(3).joined(separator: ", ")))"
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Hohe Wakeup-Rate: \(top.name) (\(String(format: "%.0f", top.wakeupsPerSec))/s)",
                    detail: "Viele CPU-Wakeups verhindern den Deep-Sleep des A16-Chips\(tweakHint)."
                ))
            }

            // Watchdog: Sustained high average CPU over process uptime (e.g., backboardd / mediaserverd)
            let sustainedCpu = procs.filter { p in
                p.uptimeSec >= 3600.0 && p.totalCpuSec >= 600.0 && (p.totalCpuSec / p.uptimeSec) >= 0.05
            }.sorted { $0.totalCpuSec > $1.totalCpuSec }
            if let heavy = sustainedCpu.first {
                let avgPct = (heavy.totalCpuSec / max(1.0, heavy.uptimeSec)) * 100.0
                let mins = Int(heavy.totalCpuSec / 60.0)
                let tweakHint = heavy.injectedTweaks.isEmpty ? "" : " · Tweaks: \(heavy.injectedTweaks.prefix(3).joined(separator: ", "))"
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Hohe Dauer-CPU: \(heavy.name) (\(mins) Min. · Ø \(String(format: "%.1f", avgPct))%)",
                    detail: "Verbraucht dauerhaft viel CPU-Zeit über die Laufzeit\(tweakHint). Prüfe im Tab 'Tweaks' oder über 'Daemon-Tests'."
                ))
            }

            // Watchdog: Grouped RAM hog >= 1.0 GB (e.g., Reynard + Reynard Helper)
            var ramGroups: [String: (mb: Double, count: Int)] = [:]
            for p in procs where p.physFootprintMB >= 15.0 {
                let group = normalizedGroupName(for: p.name)
                let prev = ramGroups[group] ?? (0.0, 0)
                ramGroups[group] = (prev.mb + p.physFootprintMB, prev.count + 1)
            }
            if let topRam = ramGroups.max(by: { $0.value.mb < $1.value.mb }), topRam.value.mb >= 1024.0 {
                let gb = topRam.value.mb / 1024.0
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Hoher RAM-Verbrauch: \(topRam.key) (\(String(format: "%.2f", gb)) GB · \(topRam.value.count) Prozesse)",
                    detail: "Große Prozessgruppen erhöhen den DRAM-Energieanteil und erzwingen Hintergrund-Neustarts anderer Apps. Offene Tabs/App gelegentlich beenden."
                ))
            }
        }

        // Watchdog: Duplicate enabled tweaks (e.g. Xinam1ne + Xinamine) or heavy SpringBoard injection
        if let tweaks = snap.tweaks {
            let enabledTweaks = tweaks.filter { $0.enabled }
            var byNorm: [String: [String]] = [:]
            for t in enabledTweaks {
                let norm = normalizedTweakKey(t.name)
                guard norm.count >= 4 else { continue }
                byNorm[norm, default: []].append(t.name)
            }
            let duplicates = byNorm.values.filter { $0.count >= 2 }
            if let dup = duplicates.first {
                list.append(DiagnosticFinding(
                    severity: .warning,
                    title: "Mögliches Tweak-Duplikat: \(dup.joined(separator: " & "))",
                    detail: "Beide Tweaks sind gleichzeitig aktiv. Du kannst eine Variante im Tab 'Tweaks' reversibel deaktivieren."
                ))
            }

            let sbCount = enabledTweaks.filter {
                $0.scope == "springboard" || $0.scope == "springboard_multi" ||
                $0.scope == "global_uikit" || $0.scope == "global_system"
            }.count
            if sbCount >= 25 {
                list.append(DiagnosticFinding(
                    severity: .info,
                    title: "Hohe SpringBoard-Tweak-Last (\(sbCount) aktive Tweaks)",
                    detail: "Viele gleichzeitig injizierte Tweaks erhöhen CPU- und Wakeup-Grundlast. Nutze im Tab 'Tweaks' den Filter 'Empfohlen (Sparen)'."
                ))
            }
        }

        if let powerlog, powerlog.available, let top = powerlog.topNodes?.first {
            let detail = top.name == "nanotimekitcompaniond"
                ? "iOS-Dienst für Watch-bezogene Aufgaben (\(String(format: "%.1f", top.percent)) % im Powerlog). Über 'Daemon-Tests' kannst du die Tweak-Injektion dort reversibel über Choicy pausieren."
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
