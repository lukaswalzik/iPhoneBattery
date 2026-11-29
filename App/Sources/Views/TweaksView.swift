import SwiftUI

struct TweaksView: View {
    @EnvironmentObject var telemetry: TelemetryStore

    @State private var searchText: String = ""
    @State private var scopeFilter: String = "all"
    @State private var selectedTweak: TweakInfo?

    private var filteredTweaks: [TweakInfo] {
        let list = telemetry.snapshot?.tweaks ?? []
        let scoped = list.filter { t in
            switch scopeFilter {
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
                Section {
                    tweakSummary
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("Alle", key: "all")
                            chip("Hoher Einfluss", key: "high")
                            chip("Global UIKit/Sys", key: "global")
                            chip("SpringBoard", key: "springboard")
                            chip("Daemons", key: "daemon")
                            chip("Deaktiviert", key: "disabled")
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section(header: Text("Installierte Tweaks (\(filteredTweaks.count))")) {
                    if filteredTweaks.isEmpty {
                        Text("Keine Tweaks im gewählten Filter gefunden.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(filteredTweaks) { tweak in
                            Button {
                                selectedTweak = tweak
                            } label: {
                                tweakRow(tweak)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Tweak-Inspektor")
            .searchable(text: $searchText, prompt: "Tweak oder Ziel-Bundle suchen")
            .sheet(item: $selectedTweak) { tweak in
                TweakDetailSheet(tweak: tweak)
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
        return Button {
            scopeFilter = key
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(active ? Color.green : Color(UIColor.tertiarySystemFill))
                .foregroundColor(active ? .black : .primary)
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }

    private func tweakRow(_ tweak: TweakInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tweak.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tweak.enabled ? .primary : .secondary)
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

                Text("\(tweak.matchedProcessCount) aktive Prozesse")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Spacer()

                if tweak.enabled && tweak.matchedProcessCount > 0 {
                    Text(String(format: "Score %.0f", tweak.maxProcessDrainScore))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(tweak.maxProcessDrainScore >= 20 ? .orange : .secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct TweakDetailSheet: View {
    let tweak: TweakInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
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
