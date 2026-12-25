import SwiftUI
import UIKit

struct ProcessesView: View {
    @EnvironmentObject var telemetry: TelemetryStore

    enum SortMode: String, CaseIterable, Identifiable {
        case drain = "Drain"
        case cpu = "CPU %"
        case cpuTime = "CPU-Zeit"
        case wakeups = "Wakeups"
        case ram = "RAM"
        var id: String { rawValue }
    }

    @State private var searchText: String = ""
    @State private var selectedCategory: String = "all"
    @State private var sortMode: SortMode = .drain
    @State private var selectedProcess: ProcessTelemetry?
    @State private var showCrashSheet: Bool = false
    @State private var showGuideSheet: Bool = false

    private var filteredProcesses: [ProcessTelemetry] {
        let base = telemetry.snapshot?.processes ?? []
        let catFiltered = base.filter { proc in
            if selectedCategory == "all" { return true }
            if selectedCategory == "tweaked" { return !proc.injectedTweaks.isEmpty }
            return proc.category == selectedCategory
        }
        let searchFiltered = searchText.trimmingCharacters(in: .whitespaces).isEmpty
            ? catFiltered
            : catFiltered.filter {
                $0.name.localizedCaseInsensitiveContains(searchText) ||
                $0.bundleId.localizedCaseInsensitiveContains(searchText) ||
                $0.injectedTweaks.contains(where: { $0.localizedCaseInsensitiveContains(searchText) })
            }

        return searchFiltered.sorted { a, b in
            switch sortMode {
            case .drain:   return a.drainScore > b.drainScore
            case .cpu:     return a.cpuPercent > b.cpuPercent
            case .cpuTime: return a.totalCpuSec > b.totalCpuSec
            case .wakeups: return a.wakeupsPerSec > b.wakeupsPerSec
            case .ram:     return a.physFootprintMB > b.physFootprintMB
            }
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    NavigationLink {
                        DaemonTestsView()
                    } label: {
                        Label("Choicy Daemon-Schutz & Tests", systemImage: "waveform.path.ecg")
                    }
                }

                if let sum = telemetry.snapshot?.processSummary {
                    Section {
                        summaryBar(sum)
                    }
                }

                if let crashes = telemetry.snapshot?.crashes,
                   (crashes.crashLoopProcesses > 0 || crashes.totalCrashes24h > 0 || crashes.jetsamEvents24h > 0) {
                    Section {
                        crashBanner(crashes)
                    }
                }

                Section {
                    controlsBar
                    Text(sortMode == .cpuTime
                         ? "CPU-Zeit seit dem Start des jeweiligen Prozesses — ideal, um stille Langzeit-Fresser zu finden. Tippe auf eine Zeile für Erklärung."
                         : "Tipp: Sortiere nach „CPU-Zeit“ für Langzeit-Fresser oder „CPU %“ für akute Spitzen. Tippe auf eine Zeile für Erklärung & Aktionen.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("Aktive Prozesse (\(filteredProcesses.count))")) {
                    if filteredProcesses.isEmpty {
                        Text("Keine passenden Prozesse gefunden.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(filteredProcesses) { proc in
                            Button {
                                selectedProcess = proc
                            } label: {
                                processRow(proc)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Prozesse & Wakeups")
            .searchable(text: $searchText, prompt: "Prozess, Bundle oder Tweak suchen")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showGuideSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await telemetry.refreshNow(forcePowerlog: false) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .sheet(item: $selectedProcess) { proc in
                ProcessDetailSheet(proc: proc)
            }
            .sheet(isPresented: $showCrashSheet) {
                if let crashes = telemetry.snapshot?.crashes {
                    CrashReportSheet(report: crashes)
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showGuideSheet) {
            GuideSheetView()
        }
    }

    private func summaryBar(_ sum: ProcessSummary) -> some View {
        VStack(spacing: 10) {
            HStack {
                Label(sum.runningAsRoot ? "Root-Telemetrie aktiv" : "Ohne Root (eingeschränkt)",
                      systemImage: sum.runningAsRoot ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(sum.runningAsRoot ? .green : .orange)
                Spacer()
                Text("\(sum.totalProcesses) Prozesse · \(Int(sum.sampleDurationMs)) ms")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 0) {
                statBox("Gesamt CPU", String(format: "%.1f%%", sum.totalCpuPercent), color: sum.totalCpuPercent > 80 ? .orange : .green)
                statBox("Wakeups/s", String(format: "%.0f", sum.totalWakeupsPerSec), color: sum.totalWakeupsPerSec > 250 ? .orange : .cyan)
                statBox("High-Wkup", "\(sum.highWakeupProcesses)", color: sum.highWakeupProcesses > 0 ? .red : .secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func statBox(_ title: String, _ value: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
    }

    private func crashBanner(_ crashes: CrashReport) -> some View {
        Button {
            showCrashSheet = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: crashes.crashLoopProcesses > 0 ? "flame.fill" : "doc.text.magnifyingglass")
                    .font(.title3)
                    .foregroundColor(crashes.crashLoopProcesses > 0 ? .red : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(crashes.crashLoopProcesses > 0
                         ? "Crash-Loop Alarm: \(crashes.crashLoopProcesses) Daemon(s)"
                         : "CrashReporter (24h): \(crashes.totalCrashes24h) Crashes")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                    Text("Jetsam: \(crashes.jetsamEvents24h) · Tippen für Backtrace & Tweak-Hinweise")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var controlsBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip("Alle", key: "all")
                    filterChip("Daemons", key: "daemon")
                    filterChip("SpringBoard", key: "springboard")
                    filterChip("Apps", key: "app")
                    filterChip("Jailbreak", key: "jailbreak")
                    filterChip("Mit Tweaks", key: "tweaked")
                }
            }

            Picker("Sortierung", selection: $sortMode) {
                ForEach(SortMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.menu)
        }
        .padding(.vertical, 4)
    }

    private func filterChip(_ title: String, key: String) -> some View {
        let active = selectedCategory == key
        return Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? Color.green : Color(UIColor.tertiarySystemFill))
            .foregroundColor(active ? .black : .primary)
            .cornerRadius(8)
            .contentShape(Rectangle())
            .onTapGesture {
                selectedCategory = key
            }
            .accessibilityAddTraits(.isButton)
    }

    private func processRow(_ proc: ProcessTelemetry) -> some View {
        let scoreColor: Color = proc.drainScore >= 35 ? .red : (proc.drainScore >= 12 ? .orange : .green)
        let explanation = ProcessExplainer.shortSummary(for: proc.name) ?? ProcessExplainer.shortSummary(for: proc.bundleId)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(proc.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("#\(proc.pid)")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
                Spacer()
                Text(proc.categoryLabelDE)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(proc.categoryColor.opacity(0.2))
                    .foregroundColor(proc.categoryColor)
                    .cornerRadius(5)
            }

            if let explanation {
                Text(explanation)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 12) {
                Label(String(format: "%.1f%%", proc.cpuPercent), systemImage: "cpu")
                    .foregroundColor(proc.cpuPercent >= 15 ? .orange : .primary)
                Label(String(format: "%.0f/s", proc.wakeupsPerSec), systemImage: "bell.badge")
                    .foregroundColor(proc.wakeupsPerSec >= 40 ? .red : .secondary)
                if proc.diskWriteKBPerSec >= 10.0 {
                    Text(String(format: "W %.0f KB/s", proc.diskWriteKBPerSec))
                        .foregroundColor(.cyan)
                }
                Spacer()
                Text(String(format: "%.0f MB", proc.physFootprintMB))
                    .foregroundColor(.secondary)
            }
            .font(.caption.monospacedDigit())

            if !proc.injectedTweaks.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.caption2)
                        .foregroundColor(.orange)
                    Text("\(proc.injectedTweaks.count) Tweaks: \(proc.injectedTweaks.prefix(3).joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundColor(.orange)
                        .lineLimit(1)
                }
            }

            GeometryReader { geo in
                let fraction = min(1.0, max(0.03, proc.drainScore / 60.0))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.2))
                    Capsule().fill(scoreColor).frame(width: geo.size.width * CGFloat(fraction))
                }
            }
            .frame(height: 4)
        }
        .padding(.vertical, 4)
    }
}

struct ProcessDetailSheet: View {
    let proc: ProcessTelemetry
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var tweakManager: TweakManagerStore
    @Environment(\.dismiss) private var dismiss
    @State private var showKillConfirm: Bool = false

    private var explanation: ProcessExplanation? {
        ProcessExplainer.info(for: proc.name) ?? ProcessExplainer.info(for: proc.bundleId)
    }

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Was macht dieser Prozess?")) {
                    if let exp = explanation {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(exp.shortDE)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.cyan)
                            Text(exp.detailDE)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            if let tip = exp.savingTipDE {
                                Label(tip, systemImage: "lightbulb.fill")
                                    .font(.caption)
                                    .foregroundColor(.green)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 3)
                    } else {
                        Text(genericCategoryDescription(for: proc.category))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("Prozess-Steuerung")) {
                    if proc.isProtectedFromKill {
                        Label("Geschützter Systemprozess (kann nicht direkt beendet werden)", systemImage: "lock.shield.fill")
                            .font(.caption)
                            .foregroundColor(.cyan)
                    } else {
                        if proc.cpuPercent >= 50.0 || proc.systemCpuPercent >= 25.0 {
                            Label("Runaway-CPU erkannt (\(String(format: "%.0f", proc.cpuPercent))% CPU · \(String(format: "%.0f", proc.systemCpuPercent))% Kernel)", systemImage: "flame.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.red)
                        }
                        Button(role: .destructive) {
                            showKillConfirm = true
                        } label: {
                            Label("Prozess sofort beenden (SIGKILL)", systemImage: "xmark.octagon.fill")
                        }
                        .disabled(tweakManager.isBusy)
                    }
                }

                Section(header: Text("Identität")) {
                    row("Prozess", proc.name)
                    row("PID / PPID / UID", "\(proc.pid) / \(proc.ppid) / \(proc.uid)")
                    row("Kategorie", proc.categoryLabelDE)
                    if !proc.bundleId.isEmpty {
                        row("Bundle ID", proc.bundleId)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pfad").font(.caption).foregroundColor(.secondary)
                        Text(proc.path.isEmpty ? "-" : proc.path)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }

                Section(header: Text("Live-Last & Wakeups")) {
                    row("Drain-Score", String(format: "%.1f", proc.drainScore))
                    row("CPU Gesamt", String(format: "%.2f%% (User %.1f%% / Sys %.1f%%)", proc.cpuPercent, proc.userCpuPercent, proc.systemCpuPercent))
                    row("Background QoS CPU", String(format: "%.2f%%", proc.bgCpuPercent))
                    row("Wakeups Gesamt", String(format: "%.1f /s", proc.wakeupsPerSec))
                    row("Idle / Interrupt Wakeups", String(format: "%.1f / %.1f /s", proc.idleWakeupsPerSec, proc.interruptWakeupsPerSec))
                    if proc.energyMw > 0.5 {
                        row("Verrechnete Energie", String(format: "%.1f mW", proc.energyMw))
                    }
                    row("Disk I/O (Read / Write)", String(format: "%.1f / %.1f KB/s", proc.diskReadKBPerSec, proc.diskWriteKBPerSec))
                    row("RAM (Phys Footprint)", String(format: "%.1f MB", proc.physFootprintMB))
                    row("Kumulierte CPU-Zeit", String(format: "%.1f s", proc.totalCpuSec))
                    row("Laufzeit (Uptime)", formatUptime(proc.uptimeSec))
                }

                Section(header: Text("Passende Tweak-Filter (\(proc.injectedTweaks.count))")) {
                    if proc.injectedTweaks.isEmpty {
                        Text("Keine passenden Tweak-Filter für diesen Prozess gefunden.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(proc.injectedTweaks, id: \.self) { tweak in
                            Label(tweak, systemImage: "puzzlepiece.extension.fill")
                                .foregroundColor(.orange)
                        }
                    }
                }
            }
            .navigationTitle(proc.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
            .confirmationDialog("\(proc.name) (PID \(proc.pid)) sofort beenden?", isPresented: $showKillConfirm, titleVisibility: .visible) {
                Button("Beenden (SIGKILL)", role: .destructive) {
                    Task {
                        let killed = await tweakManager.terminateProcess(pid: proc.pid, name: proc.name, telemetry: telemetry)
                        if killed {
                            dismiss()
                        }
                    }
                }
            } message: {
                Text("Sendet SIGKILL als Root an PID \(proc.pid). LaunchDaemons mit KeepAlive starten danach sauber frisch neu; deinstallierte Daemons (wie ein hängender nicehelper) verschwinden dauerhaft.")
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value).font(.subheadline.monospacedDigit())
        }
    }

    private func genericCategoryDescription(for category: String) -> String {
        switch category {
        case "app":
            return "Installierte App oder App-Erweiterung. Wenn sie im Hintergrund ungewöhnlich viel CPU zieht, kannst du sie normal über den App-Switcher schließen."
        case "jailbreak":
            return "Eigenständiger Jailbreak-Prozess aus /var/jb. Wenn er dauerhaft hohe CPU-Last erzeugt, prüfe das zugehörige Paket in Sileo."
        case "springboard":
            return "Zentrale iOS-Oberflächenkomponente für Display, Homescreen und Sperrbildschirm."
        default:
            return "iOS-Hintergrunddienst (Daemon). Ein kurzer CPU-Ausschlag ist normal; nur dauerhafte Spitzen über längere Zeit sind auffällig."
        }
    }

    private func formatUptime(_ sec: Double) -> String {
        let s = Int(sec)
        let h = s / 3600
        let m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(s % 60)s" }
        return "\(s)s"
    }
}

struct CrashReportSheet: View {
    let report: CrashReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Übersicht (letzte 24 Stunden)")) {
                    HStack {
                        Text("Abstürze gesamt")
                        Spacer()
                        Text("\(report.totalCrashes24h)").bold()
                    }
                    HStack {
                        Text("Jetsam (RAM-Kills)")
                        Spacer()
                        Text("\(report.jetsamEvents24h)").bold()
                    }
                    HStack {
                        Text("Crash-Looping Daemons")
                        Spacer()
                        Text("\(report.crashLoopProcesses)")
                            .bold()
                            .foregroundColor(report.crashLoopProcesses > 0 ? .red : .green)
                    }
                }

                Section(header: Text("Betroffene Prozesse (antippen für Backtrace)")) {
                    ForEach(report.entries) { entry in
                        NavigationLink(destination: CrashDetailView(entry: entry)) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(entry.processName)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    if entry.isCrashLoop {
                                        Text("CRASH-LOOP")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.red.opacity(0.25))
                                            .foregroundColor(.red)
                                            .cornerRadius(4)
                                    }
                                }
                                Text("24h: \(entry.count24h)x · Letzte Stunde: \(entry.count1h)x")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                if let exc = entry.exceptionType, !exc.isEmpty {
                                    Text(exc)
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                        .lineLimit(1)
                                }
                                if let suspects = entry.suspectTweaks, !suspects.isEmpty {
                                    HStack(spacing: 4) {
                                        Image(systemName: "puzzlepiece.extension.fill")
                                            .font(.caption2)
                                            .foregroundColor(.red)
                                        Text("Verdächtig: \(suspects.prefix(3).joined(separator: ", "))")
                                            .font(.caption2)
                                            .foregroundColor(.red)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("Crash-Analyse (24h)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}

struct CrashDetailView: View {
    let entry: CrashEntry
    @State private var copied: Bool = false

    var body: some View {
        List {
            Section(header: Text("Crash-Zusammenfassung")) {
                row("Prozess", entry.processName)
                row("Häufigkeit (24h / 1h)", "\(entry.count24h)x / \(entry.count1h)x")
                if let exc = entry.exceptionType, !exc.isEmpty {
                    row("Exception", exc)
                }
                if let term = entry.terminationReason, !term.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ursache").font(.caption).foregroundColor(.secondary)
                        Text(term).font(.caption).textSelection(.enabled)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Letzte Log-Datei").font(.caption).foregroundColor(.secondary)
                    Text(entry.latestFile)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }

            Section(header: Text("Beteiligte Tweaks / Dylibs im Crash-Log")) {
                let suspects = entry.suspectTweaks ?? []
                if suspects.isEmpty {
                    Text("Keine Jailbreak-Dylibs direkt im Crash-Stack gefunden.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(suspects, id: \.self) { tw in
                        Label(tw, systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                    }
                }
            }

            if let frames = entry.topFrames, !frames.isEmpty {
                Section(header: Text("Faulting Thread Backtrace (Top Frames)")) {
                    ForEach(Array(frames.enumerated()), id: \.offset) { _, frame in
                        Text(frame)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }

            Section {
                Button {
                    UIPasteboard.general.string = buildCrashCopyText()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copied = false }
                } label: {
                    Label(copied ? "Crash-Details kopiert!" : "Crash-Details kopieren",
                          systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .foregroundColor(copied ? .green : .accentColor)
                }
            }
        }
        .navigationTitle(entry.processName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundColor(.secondary)
            Spacer()
            Text(v).font(.subheadline)
        }
    }

    private func buildCrashCopyText() -> String {
        var lines: [String] = []
        lines.append("Crash-Inspektor: \(entry.processName) (\(entry.count24h)x/24h, \(entry.count1h)x/1h)")
        lines.append("Datei: \(entry.latestFile)")
        if let exc = entry.exceptionType, !exc.isEmpty { lines.append("Exception: \(exc)") }
        if let term = entry.terminationReason, !term.isEmpty { lines.append("Ursache: \(term)") }
        if let sus = entry.suspectTweaks, !sus.isEmpty { lines.append("Tweaks: \(sus.joined(separator: ", "))") }
        if let frames = entry.topFrames, !frames.isEmpty {
            lines.append("Frames:")
            lines.append(contentsOf: frames)
        }
        return lines.joined(separator: "\n")
    }
}
