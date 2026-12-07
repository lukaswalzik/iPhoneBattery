import SwiftUI

struct TweaksView: View {
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var tweakManager: TweakManagerStore

    @State private var searchText: String = ""
    @State private var scopeFilter: String = "all"
    @State private var selectedTweak: TweakInfo?
    @State private var pendingToggleTweak: TweakInfo?
    @State private var pendingKillDaemon: LaunchDaemonInfo?
    @State private var showRestoreConfirmation: Bool = false
    @State private var showRespringConfirmation: Bool = false

    private var duplicateNormalizedNames: Set<String> {
        let enabled = (telemetry.snapshot?.tweaks ?? []).filter { $0.enabled }
        var counts: [String: Int] = [:]
        for t in enabled {
            let norm = Self.normalizedName(t.name)
            guard norm.count >= 4 else { continue }
            counts[norm, default: 0] += 1
        }
        return Set(counts.filter { $0.value >= 2 }.keys)
    }

    private static func normalizedName(_ name: String) -> String {
        let lower = name.lowercased()
            .replacingOccurrences(of: "1", with: "i")
            .replacingOccurrences(of: "0", with: "o")
        return String(lower.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private func isRecommendedPowerCandidate(_ t: TweakInfo, duplicates: Set<String>) -> Bool {
        guard t.enabled, t.isProtected != true else { return false }
        if duplicates.contains(Self.normalizedName(t.name)) { return true }
        if t.impactLevel == "high" { return true }
        if t.scope == "global_uikit" || t.scope == "daemon" { return true }
        if t.sizeKB >= 400.0 && t.matchedProcessCount > 0 { return true }
        return false
    }

    private var filteredTweaks: [TweakInfo] {
        let list = telemetry.snapshot?.tweaks ?? []
        let dups = duplicateNormalizedNames
        let scoped = list.filter { t in
            switch scopeFilter {
            case "recommended": return isRecommendedPowerCandidate(t, duplicates: dups)
            case "high":        return t.impactLevel == "high" || t.impactLevel == "medium"
            case "global":      return t.scope == "global_uikit" || t.scope == "global_system"
            case "springboard": return t.scope == "springboard" || t.scope == "springboard_multi"
            case "daemon":      return t.scope == "daemon"
            case "disabled":    return !t.enabled
            default:            return true
            }
        }
        guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return scoped }
        return scoped.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.targetBundles.contains(where: { $0.localizedCaseInsensitiveContains(searchText) }) ||
            $0.targetExecutables.contains(where: { $0.localizedCaseInsensitiveContains(searchText) })
        }
    }

    var body: some View {
        NavigationView {
            List {
                if let err = tweakManager.errorMessage {
                    Section {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }

                if let status = tweakManager.statusMessage {
                    Section {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.green)
                    }
                }

                if !tweakManager.managedChanges.isEmpty || tweakManager.respringPending {
                    Section(header: Text("BatteryPulse Tweak-Änderungen (Reversibel)")) {
                        if !tweakManager.managedChanges.isEmpty {
                            Text("\(tweakManager.managedChanges.count) Tweak(s) durch BatteryPulse umgeschaltet: \(tweakManager.managedChanges.map(\.name).prefix(4).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Button {
                            showRespringConfirmation = true
                        } label: {
                            Label(tweakManager.respringPending ? "Respring jetzt anwenden" : "SpringBoard neu laden (Respring)",
                                  systemImage: "arrow.triangle.2.circlepath")
                                .foregroundColor(.green)
                        }
                        .disabled(tweakManager.isBusy)

                        if !tweakManager.managedChanges.isEmpty {
                            Button(role: .destructive) {
                                showRestoreConfirmation = true
                            } label: {
                                Label("Alle Änderungen rückgängig machen", systemImage: "arrow.uturn.backward.circle")
                            }
                            .disabled(tweakManager.isBusy)
                        }
                    }
                }

                Section {
                    tweakSummary
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("Alle", key: "all")
                            chip("Empfohlen (Sparen)", key: "recommended")
                            chip("Hoher Einfluss", key: "high")
                            chip("Global UIKit/Sys", key: "global")
                            chip("SpringBoard", key: "springboard")
                            chip("Daemons", key: "daemon")
                            chip("Deaktiviert", key: "disabled")
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let daemons = telemetry.snapshot?.launchDaemons, !daemons.isEmpty {
                    Section(
                        header: Text("Jailbreak-LaunchDaemons (\(daemons.count))"),
                        footer: Text("Eigenständige Root-Dienste aus /var/jb/Library/LaunchDaemons (z. B. nicehelper). Laufen unabhängig von .dylib-Tweaks weiter.")
                    ) {
                        ForEach(daemons) { daemon in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(daemon.execName.isEmpty ? daemon.label : daemon.execName)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(daemon.running ? "AKTIV · PID \(daemon.pid)" : (daemon.enabled ? "BEREIT" : "AUS"))
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background((daemon.running ? (daemon.cpuPercent >= 25 ? Color.red : Color.green) : Color.gray).opacity(0.2))
                                            .foregroundColor(daemon.running ? (daemon.cpuPercent >= 25 ? .red : .green) : .secondary)
                                            .cornerRadius(4)
                                    }
                                    Text(daemon.label)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                    if daemon.running {
                                        Text(String(format: "CPU %.1f%% (Sys %.1f%%) · Gesamt %.0fs · RAM %.1f MB",
                                                    daemon.cpuPercent, daemon.systemCpuPercent, daemon.totalCpuSec, daemon.physFootprintMB))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(daemon.cpuPercent >= 25 ? .red : .secondary)
                                    }
                                }
                                if daemon.running && daemon.pid > 1 {
                                    Button {
                                        pendingKillDaemon = daemon
                                    } label: {
                                        Image(systemName: "xmark.octagon.fill")
                                            .font(.title3)
                                            .foregroundColor(.red)
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(tweakManager.isBusy)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }

                Section(
                    header: Text("Installierte Tweaks (\(filteredTweaks.count))"),
                    footer: Text("Deaktivieren benennt die Datei sicher in .dylib.disabled um und speichert ein Backup. Kern-Komponenten (ElleKit, Choicy, BatteryPulse) sind geschützt.")
                ) {
                    if filteredTweaks.isEmpty {
                        Text("Keine Tweaks im gewählten Filter gefunden.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(filteredTweaks) { tweak in
                            tweakRow(tweak)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Tweaks")
            .searchable(text: $searchText, prompt: "Tweak oder Ziel-Bundle suchen")
            .task {
                await tweakManager.loadManagedChanges()
            }
            .sheet(item: $selectedTweak) { tweak in
                TweakDetailSheet(tweak: tweak)
            }
            .confirmationDialog(
                pendingKillDaemon.map { "\($0.execName) (PID \($0.pid)) sofort beenden?" } ?? "",
                isPresented: Binding(
                    get: { pendingKillDaemon != nil },
                    set: { if !$0 { pendingKillDaemon = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let daemon = pendingKillDaemon {
                    Button("Beenden (SIGKILL)", role: .destructive) {
                        let d = daemon
                        pendingKillDaemon = nil
                        Task { await tweakManager.terminateProcess(pid: d.pid, name: d.execName, telemetry: telemetry) }
                    }
                }
            } message: {
                if let daemon = pendingKillDaemon {
                    Text("Sendet SIGKILL an \(daemon.execName) (PID \(daemon.pid)). Falls KeepAlive aktiv ist, startet der Daemon danach sauber neu.")
                }
            }
            .confirmationDialog(
                pendingToggleTweak.map { $0.enabled ? "\($0.name) deaktivieren?" : "\($0.name) wieder aktivieren?" } ?? "",
                isPresented: Binding(
                    get: { pendingToggleTweak != nil },
                    set: { if !$0 { pendingToggleTweak = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let tweak = pendingToggleTweak {
                    Button(tweak.enabled ? "Deaktivieren (.disabled)" : "Aktivieren (.dylib)", role: tweak.enabled ? .destructive : nil) {
                        let target = tweak
                        pendingToggleTweak = nil
                        Task { await tweakManager.toggle(tweak: target, enable: !target.enabled, telemetry: telemetry) }
                    }
                }
            } message: {
                if let tweak = pendingToggleTweak {
                    Text(tweak.enabled
                         ? "Die Datei \(tweak.fileName) wird in .disabled umbenannt und im Backup-Journal gemerkt. Wirkt nach einem Respring und kann jederzeit mit 1 Tipp rückgängig gemacht werden."
                         : "Die Datei \(tweak.fileName) wird wieder als .dylib aktiviert. Wirkt nach einem Respring.")
                }
            }
            .confirmationDialog("Alle BatteryPulse Tweak-Änderungen zurücksetzen?", isPresented: $showRestoreConfirmation, titleVisibility: .visible) {
                Button("Alle wiederherstellen", role: .destructive) {
                    Task { await tweakManager.restoreAll(telemetry: telemetry) }
                }
            } message: {
                Text("Stellt alle durch BatteryPulse umgeschalteten Tweaks exakt in ihren ursprünglichen Zustand zurück.")
            }
            .confirmationDialog("SpringBoard jetzt neu laden (Respring)?", isPresented: $showRespringConfirmation, titleVisibility: .visible) {
                Button("Respring starten") {
                    Task { await tweakManager.triggerRespring() }
                }
            } message: {
                Text("Führt sbreload aus, damit aktivierte oder deaktivierte Tweaks wirksam werden.")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var tweakSummary: some View {
        let all = telemetry.snapshot?.tweaks ?? []
        let enabledCount = all.filter { $0.enabled }.count
        let globalCount = all.filter { $0.enabled && ($0.scope == "global_uikit" || $0.scope == "global_system") }.count
        let highCount = all.filter { $0.enabled && $0.impactLevel == "high" }.count

        return HStack(spacing: 0) {
            metric("Aktiv", "\(enabledCount)/\(all.count)", .green)
            metric("Global-Injekt", "\(globalCount)", globalCount >= 6 ? .orange : .cyan)
            metric("Hoher Einfluss", "\(highCount)", highCount > 0 ? .red : .secondary)
        }
        .padding(.vertical, 4)
    }

    private func metric(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.headline.monospacedDigit()).foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
    }

    private func chip(_ title: String, key: String) -> some View {
        let active = scopeFilter == key
        return Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? Color.green : Color(UIColor.tertiarySystemFill))
            .foregroundColor(active ? .black : .primary)
            .cornerRadius(8)
            .contentShape(Rectangle())
            .onTapGesture {
                scopeFilter = key
            }
            .accessibilityAddTraits(.isButton)
    }

    private func tweakRow(_ tweak: TweakInfo) -> some View {
        HStack(spacing: 10) {
            Button {
                selectedTweak = tweak
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(tweak.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tweak.enabled ? .primary : .secondary)
                        if tweak.isProtected == true {
                            Image(systemName: "lock.shield.fill")
                                .font(.caption2)
                                .foregroundColor(.cyan)
                        }
                        Spacer()
                        Text(tweak.enabled ? tweak.impactLabelDE : "AUS")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tweak.impactColor.opacity(0.2))
                            .foregroundColor(tweak.impactColor)
                            .cornerRadius(5)
                    }

                    HStack(spacing: 10) {
                        Text(tweak.scopeLabelDE)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(UIColor.tertiarySystemFill))
                            .cornerRadius(4)

                        Text("\(tweak.matchedProcessCount) Prozesse")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        if tweak.sizeKB >= 400.0 {
                            Text(String(format: "%.1f MB", tweak.sizeKB / 1024.0))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.orange)
                        }

                        Spacer()

                        if tweak.enabled && tweak.matchedProcessCount > 0 {
                            Text(String(format: "Score %.0f", tweak.maxProcessDrainScore))
                                .font(.caption.monospacedDigit())
                                .foregroundColor(tweak.maxProcessDrainScore >= 20 ? .orange : .secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)

            if tweak.isProtected != true {
                Button {
                    pendingToggleTweak = tweak
                } label: {
                    Image(systemName: tweak.enabled ? "power.circle.fill" : "plus.circle.fill")
                        .font(.title3)
                        .foregroundColor(tweak.enabled ? .orange : .green)
                }
                .buttonStyle(.borderless)
                .disabled(tweakManager.isBusy)
            }
        }
        .padding(.vertical, 4)
    }
}

struct TweakDetailSheet: View {
    let tweak: TweakInfo
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var tweakManager: TweakManagerStore
    @Environment(\.dismiss) private var dismiss
    @State private var showToggleConfirm = false

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Steuerung")) {
                    if tweak.isProtected == true {
                        Label("Geschützte Kern-Komponente (kann nicht deaktiviert werden)", systemImage: "lock.shield.fill")
                            .font(.caption)
                            .foregroundColor(.cyan)
                    } else {
                        Button(role: tweak.enabled ? .destructive : nil) {
                            showToggleConfirm = true
                        } label: {
                            Label(tweak.enabled ? "Tweak deaktivieren (.dylib.disabled)" : "Tweak wieder aktivieren (.dylib)",
                                  systemImage: tweak.enabled ? "power" : "checkmark.circle")
                        }
                        .disabled(tweakManager.isBusy)
                    }
                }

                Section(header: Text("Tweak-Info")) {
                    row("Name", tweak.name)
                    row("Datei", tweak.fileName)
                    row("Status", tweak.enabled ? "Aktiviert" : "Deaktiviert (.disabled)")
                    row("Reichweite", tweak.scopeLabelDE)
                    row("Größe", String(format: "%.1f KB", tweak.sizeKB))
                    row("Max. Prozess-Drain", String(format: "%.1f", tweak.maxProcessDrainScore))
                    row("Summe CPU / Wakeups", String(format: "%.1f%% / %.0f/s", tweak.combinedCpuPercent, tweak.combinedWakeupsPerSec))
                }

                if !tweak.targetBundles.isEmpty {
                    Section(header: Text("Filter: Bundles (\(tweak.targetBundles.count))")) {
                        ForEach(tweak.targetBundles, id: \.self) { b in
                            Text(b).font(.system(.caption, design: .monospaced))
                        }
                    }
                }

                if !tweak.targetExecutables.isEmpty {
                    Section(header: Text("Filter: Executables (\(tweak.targetExecutables.count))")) {
                        ForEach(tweak.targetExecutables, id: \.self) { e in
                            Text(e).font(.system(.caption, design: .monospaced))
                        }
                    }
                }

                Section(header: Text("Betroffene laufende Prozesse (\(tweak.matchedProcesses.count))")) {
                    if tweak.matchedProcesses.isEmpty {
                        Text("Aktuell in keinem laufenden Prozess aktiv.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(tweak.matchedProcesses) { mp in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(mp.name).font(.subheadline.weight(.medium))
                                    Text("PID \(mp.pid)").font(.caption2).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(String(format: "%.1f%% · %.0f/s", mp.cpuPercent, mp.wakeupsPerSec))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(mp.drainScore >= 15 ? .orange : .secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(tweak.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
            .confirmationDialog(tweak.enabled ? "\(tweak.name) deaktivieren?" : "\(tweak.name) wieder aktivieren?",
                                isPresented: $showToggleConfirm,
                                titleVisibility: .visible) {
                Button(tweak.enabled ? "Deaktivieren (.disabled)" : "Aktivieren (.dylib)", role: tweak.enabled ? .destructive : nil) {
                    Task {
                        await tweakManager.toggle(tweak: tweak, enable: !tweak.enabled, telemetry: telemetry)
                        dismiss()
                    }
                }
            } message: {
                Text("Die Änderung wird im Backup-Journal gespeichert und ist jederzeit reversibel. Danach Respring anwenden.")
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundColor(.secondary)
            Spacer()
            Text(v).font(.subheadline.monospacedDigit())
        }
    }
}
