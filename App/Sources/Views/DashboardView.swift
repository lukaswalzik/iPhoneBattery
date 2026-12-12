import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var telemetry: TelemetryStore
    @EnvironmentObject var tweakManager: TweakManagerStore

    @State private var powerlogRange: Int = 0 // 0 = 24h, 1 = 7 Tage
    @State private var showClearStandbyConfirm: Bool = false
    @State private var showGuideSheet: Bool = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    if let err = telemetry.lastError {
                        errorBanner(err)
                    }

                    if let bat = telemetry.snapshot?.battery, bat.available {
                        liveHeroCard(bat)
                        if telemetry.history.count >= 2 {
                            sparklineCard
                        }
                        findingsSection
                        standbyCard(telemetry.snapshot?.standby)
                        if let pl = telemetry.activePowerlog {
                            powerlogCard(pl)
                        }
                        batteryHealthCard(bat)
                        if let adapter = bat.adapter, (bat.externalConnected == true) {
                            adapterCard(adapter)
                        }
                        if let life = bat.lifetime {
                            lifetimeCard(life)
                        }
                    } else if telemetry.isLoading {
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.2)
                            Text("Lese IOKit-Akkuwerte, Powerlog & Prozesse…")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "battery.0")
                                .font(.system(size: 40))
                                .foregroundColor(.secondary)
                            Text("Keine Hardware-Daten verfügbar")
                                .font(.headline)
                            Text(telemetry.snapshot?.battery?.error ?? "Tippe auf Aktualisieren, um battmon abzufragen.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.vertical, 50)
                    }
                }
                .padding()
            }
            .background(Color(UIColor.systemGroupedBackground))
            .navigationTitle("BatteryPulse")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showGuideSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            telemetry.autoRefresh.toggle()
                        } label: {
                            Image(systemName: telemetry.autoRefresh ? "pause.circle.fill" : "play.circle.fill")
                                .foregroundColor(telemetry.autoRefresh ? .green : .orange)
                        }

                        Button {
                            Task { await telemetry.refreshNow(forcePowerlog: true) }
                        } label: {
                            if telemetry.isLoading {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showGuideSheet) {
                GuideSheetView()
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

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            Text(message)
                .font(.caption)
                .foregroundColor(.primary)
            Spacer()
        }
        .padding(12)
        .background(Color.orange.opacity(0.16))
        .cornerRadius(12)
    }

    private func liveHeroCard(_ bat: BatteryTelemetry) -> some View {
        let ma = bat.instantAmperageMA ?? 0
        let watts = bat.powerWatts ?? 0.0
        let charging = bat.isCharging == true || ma > 0
        let flowColor: Color = charging ? .cyan : (ma <= -700 ? .red : (ma <= -350 ? .orange : .green))
        let rating = ProcessExplainer.liveFlowRating(currentMA: ma, charging: charging)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(charging ? "LADESTROM LIVE" : "ENTLADESTROM LIVE")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(ma >= 0 ? "+" : "")\(ma)")
                            .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(flowColor)
                        Text("mA")
                            .font(.title3.weight(.semibold))
                            .foregroundColor(flowColor.opacity(0.85))
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: charging ? "battery.100.bolt" : "battery.75")
                            .foregroundColor(flowColor)
                        Text("\(bat.percent ?? 0)%")
                            .font(.title2.weight(.bold).monospacedDigit())
                    }
                    if bat.lowPowerMode == true {
                        Text("Stromsparmodus")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.yellow.opacity(0.22))
                            .foregroundColor(.yellow)
                            .cornerRadius(6)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(rating.label)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(flowColor)
                Text(rating.detail)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().opacity(0.3)

            HStack(spacing: 0) {
                metricPill(
                    title: "Leistung",
                    value: String(format: "%.2f W", abs(watts)),
                    color: flowColor
                )
                metricPill(
                    title: "Spannung",
                    value: String(format: "%.3f V", Double(bat.voltageMV ?? 0) / 1000.0),
                    color: .primary
                )
                metricPill(
                    title: "Temperatur",
                    value: String(format: "%.1f °C", bat.temperatureC ?? 0),
                    color: (bat.temperatureC ?? 0) >= 38 ? .orange : .primary
                )
                metricPill(
                    title: "Thermal",
                    value: bat.thermalDisplayDE,
                    color: bat.thermalColor
                )
            }

            if let updated = telemetry.lastUpdated {
                HStack {
                    Text("Ø Strom: \(bat.averageAmperageMA ?? ma) mA · \(UIScreen.main.maximumFramesPerSecond) Hz")
                    Spacer()
                    Text("Stand: \(updated, style: .time)")
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func metricPill(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    private var sparklineCard: some View {
        let values = telemetry.history.map { Double($0.currentMA) }
        let minVal = values.min() ?? -500
        let maxVal = values.max() ?? 0
        let avgVal = values.reduce(0, +) / Double(max(1, values.count))

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Live-Verlauf (mA)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Min \(Int(minVal)) · Ø \(Int(avgVal)) · Max \(Int(maxVal))")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            LiveSparklineView(values: values)
                .frame(height: 82)
        }
        .padding(14)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private var findingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Diagnose-Hinweise")
                .font(.headline)
                .padding(.horizontal, 4)

            ForEach(telemetry.findings) { finding in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: finding.severity.icon)
                        .foregroundColor(finding.severity.color)
                        .font(.title3)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(finding.title)
                            .font(.subheadline.weight(.semibold))
                        Text(finding.detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(finding.severity.color.opacity(0.12))
                .cornerRadius(12)
            }
        }
    }

    private func standbyCard(_ standby: StandbySummary?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "moon.zzz.fill")
                    .foregroundColor(.indigo)
                Text("Standby-Drain (Screen-Off)")
                    .font(.headline)
                Spacer()
                if let st = standby, st.sessionCount > 0 {
                    Text("\(st.sessionCount) Phasen")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Button {
                        showClearStandbyConfirm = true
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(tweakManager.isBusy)
                }
            }

            if let st = standby, st.sessionCount > 0 {
                if (st.validSessionCount ?? 0) > 0 {
                    let maColor: Color = st.avgStandbyMA >= 60 ? .red : (st.avgStandbyMA >= 38 ? .orange : .green)
                    HStack(spacing: 0) {
                        metricPill(title: "Ø Entladestrom", value: String(format: "%.0f mA", st.avgStandbyMA), color: maColor)
                        metricPill(title: "Designkapazität / h", value: String(format: "%.2f %%", st.avgPercentPerHour), color: maColor)
                        metricPill(title: "Ausgewertet", value: formatMinutes(st.totalStandbyMinutes), color: .primary)
                    }
                }
                Text("\(st.validSessionCount ?? 0) von \(st.sessionCount) Phasen im Mittelwert · Richtwert Screen-Off: gut < 40 mA · erhöht > 60 mA.")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                if let ovCount = st.overnightSessionCount, ovCount > 0,
                   let ovMA = st.overnightAvgMA, let ovPct = st.overnightAvgPercentPerHour,
                   let ovMin = st.overnightTotalMinutes {
                    let ovColor: Color = ovMA >= 60 ? .red : (ovMA >= 42 ? .orange : .green)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Nacht- / Langzeit-Standby (≥ 3h)")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.secondary)
                            Text("\(ovCount) Phase(n) · \(formatMinutes(ovMin))")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(String(format: "%.0f mA · %.2f %%/h", ovMA, ovPct))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundColor(ovColor)
                    }
                    .padding(8)
                    .background(ovColor.opacity(0.14))
                    .cornerRadius(8)
                }

                if let shCount = st.shortStandbySessionCount, shCount >= 2, let shMA = st.shortStandbyAvgMA {
                    let shColor: Color = shMA >= 80 ? .orange : .secondary
                    HStack {
                        Text("Kurz-Standby (10–30 Min. · \(shCount)x)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(String(format: "Ø %.0f mA", shMA))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundColor(shColor)
                    }
                }

                if let lpmMA = st.avgStandbyMALpm, let normMA = st.avgStandbyMANormal {
                    HStack {
                        Text("Gruppenmittel")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("Auto-LPM: \(Int(lpmMA)) mA · LPM an beiden Enden aus: \(Int(normMA)) mA")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundColor(.primary)
                    }
                    .padding(8)
                    .background(Color.indigo.opacity(0.14))
                    .cornerRadius(8)
                }

                Divider().opacity(0.25)

                ForEach(st.sessions.prefix(5)) { s in
                    let isOvernightLong = s.durationSec >= 10800 && s.quality != "capacityIncrease" && s.quality != "missingCapacity"
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(formatDuration(s.durationSec))
                                    .font(.caption.weight(.semibold))
                                if isOvernightLong {
                                    Text("Nacht")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.indigo.opacity(0.25))
                                        .foregroundColor(.indigo)
                                        .cornerRadius(4)
                                }
                                if s.standbyLpmUsed {
                                    Text("LPM")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.yellow.opacity(0.22))
                                        .foregroundColor(.yellow)
                                        .cornerRadius(4)
                                }
                            }
                            Text("\(s.startPercent)% → \(s.endPercent)% · Differenz \(Int(s.deltaMAh)) mAh")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            if let reason = standbyExclusionLabel(s.quality) {
                                Text(reason)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        if s.quality == "valid" || isOvernightLong {
                            Text(String(format: "%.0f mA", s.avgStandbyMA))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundColor(s.avgStandbyMA >= 60 ? .orange : .primary)
                        }
                    }
                }
            } else {
                Text("Sperre das iPhone ohne Ladekabel. BatteryPulse vergleicht die Akkuwerte beim Sperren und Entsperren.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func standbyExclusionLabel(_ quality: String?) -> String? {
        switch quality {
        case "valid": return nil
        case "underFiveMinutes": return "Unter 5 Min."
        case "underThirtyMinutes": return "Unter 30 Min."
        case "outsideChargeRange": return "Außerhalb von 30–85 %"
        case "missingCapacity": return "Kapazitätsmessung fehlt"
        case "capacityIncrease": return "Kapazität oder Ladestand gestiegen"
        default: return "Messqualität unbekannt"
        }
    }

    private func powerlogCard(_ pl: PowerlogSummary) -> some View {
        let has7d = (pl.dailyTrend7d?.count ?? 0) > 1
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .foregroundColor(.cyan)
                Text("Apple Powerlog")
                    .font(.headline)
                Spacer()
                if let ts = telemetry.lastPowerlogFetch {
                    Text(ts, style: .time)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            if !pl.available {
                Text(pl.error ?? "Powerlog aktuell nicht lesbar.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                if has7d {
                    Picker("Zeitraum", selection: $powerlogRange) {
                        Text("Letzte 24 h").tag(0)
                        Text("7-Tage-Trend").tag(1)
                    }
                    .pickerStyle(.segmented)
                }

                if powerlogRange == 1, let trend = pl.dailyTrend7d, !trend.isEmpty {
                    let spanStr = String(format: "%.1f", pl.spanDays ?? Double(trend.count))
                    Text("Tagesvergleich aus CurrentPowerlog.PLSQL (\(spanStr) Tage erfasst). Balken zeigen die relative Gesamtenergie pro Tag.")
                        .font(.caption2)
                        .foregroundColor(.secondary)

                    let maxDayEnergy = max(1.0, trend.map(\.totalEnergy).max() ?? 1.0)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(trend) { day in
                            let frac = max(0.05, min(1.0, day.totalEnergy / maxDayEnergy))
                            let barColor: Color = day.daysAgo == 0 ? .cyan : (frac >= 0.85 ? .orange : .indigo)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(day.dayLabelDE)
                                        .font(.caption.weight(day.daysAgo == 0 ? .bold : .semibold))
                                    Spacer()
                                    if !day.topConsumer.isEmpty {
                                        Text("\(day.topConsumer) (\(String(format: "%.0f", day.topConsumerPercent))%)")
                                            .font(.caption2)
                                            .foregroundColor(day.topConsumerPercent >= 20 ? .orange : .secondary)
                                            .lineLimit(1)
                                    }
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.gray.opacity(0.2))
                                        Capsule()
                                            .fill(barColor)
                                            .frame(width: geo.size.width * CGFloat(frac))
                                    }
                                }
                                .frame(height: 6)
                                if !day.topSubsystem.isEmpty {
                                    Text("Top-Subsystem: \(day.topSubsystem) (\(String(format: "%.0f", day.topSubsystemPercent))%)")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }

                    if let nodes7d = pl.topNodes7d, !nodes7d.isEmpty {
                        Divider().opacity(0.25)
                        Text("Top-Verbraucher gesamt (bis zu 7 Tage)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        ForEach(nodes7d.prefix(8)) { node in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(node.name)
                                        .font(.caption)
                                        .lineLimit(1)
                                    if let desc = ProcessExplainer.shortSummary(for: node.name) {
                                        Text(desc)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text(String(format: "%.1f%%", node.percent))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundColor(node.percent >= 15 ? .orange : .primary)
                            }
                        }
                    }
                } else {
                    Text("Anteile beziehen sich auf die erfasste Energie. Das Fenster endet am jüngsten Eintrag der jeweiligen Tabelle.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if let curve = pl.batteryCurve24h, curve.count >= 2 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Akku-Verlauf (bis zu 24 h)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            PowerlogCurveView(points: curve)
                                .frame(height: 68)
                        }
                    }

                    if let subs = pl.subsystems, !subs.isEmpty {
                        Divider().opacity(0.25)
                        Text("Hardware-Subsysteme (Anteil 24h)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        ForEach(subs.prefix(6)) { sub in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(sub.name)
                                        .font(.caption)
                                    Spacer()
                                    Text(String(format: "%.1f%%", sub.percent))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.gray.opacity(0.2))
                                        Capsule()
                                            .fill(subsystemColor(sub.name))
                                            .frame(width: geo.size.width * CGFloat(min(1.0, max(0.02, sub.percent / 100.0))))
                                    }
                                }
                                .frame(height: 5)
                            }
                        }
                    }

                    if let nodes = pl.topNodes, !nodes.isEmpty {
                        Divider().opacity(0.25)
                        Text("Führende Powerlog-Einträge (24h)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        ForEach(nodes.prefix(8)) { node in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(node.name)
                                        .font(.caption)
                                        .lineLimit(1)
                                    if let desc = ProcessExplainer.shortSummary(for: node.name) {
                                        Text(desc)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text(String(format: "%.1f%%", node.percent))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundColor(node.percent >= 15 ? .orange : .primary)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func subsystemColor(_ name: String) -> Color {
        let lower = name.lowercased()
        if lower.contains("display") || lower.contains("oled") { return .yellow }
        if lower.contains("mobilfunk") || lower.contains("5g") || lower.contains("baseband") { return .red }
        if lower.contains("cpu") || lower.contains("soc") { return .orange }
        if lower.contains("wlan") || lower.contains("wifi") { return .cyan }
        if lower.contains("bluetooth") { return .blue }
        if lower.contains("gps") { return .green }
        return .purple
    }

    private func batteryHealthCard(_ bat: BatteryTelemetry) -> some View {
        let design = bat.designCapacityMAh ?? 0
        let nominal = bat.nominalCapacityMAh ?? 0
        let rawMax = bat.rawMaxCapacityMAh ?? 0
        let rawNow = bat.rawCurrentCapacityMAh ?? 0

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "heart.text.square.fill")
                    .foregroundColor(.green)
                Text("Akku-Hardware & Tausch-Check")
                    .font(.headline)
                Spacer()
            }

            infoRow("Design-Kapazität", "\(design) mAh")
            infoRow("Nominale Kapazität", "\(nominal) mAh (\(String(format: "%.1f", bat.nominalHealthPercent ?? 0))%)")
            infoRow("Echte Roh-Max-Kapazität", "\(rawMax) mAh (\(String(format: "%.1f", bat.rawHealthPercent ?? 0))%)")
            infoRow("Aktuelle Roh-Ladung", "\(rawNow) mAh")
            infoRow("Ladezyklen", "\(bat.cycleCount ?? 0)")
            if let aod = bat.alwaysOnDisplay {
                infoRow("Always-On Display", aod ? "Aktiv" : "Aus")
            }

            if let ra = bat.weightedRa {
                infoRow("Innenwiderstand (WeightedRa)", "\(ra)")
            }
            if let qmax = bat.qmaxMAh {
                infoRow("Gas-Gauge Qmax", "\(qmax) mAh")
            }
            if let cells = bat.cellVoltagesMV, !cells.isEmpty {
                let text = cells.map { "\($0) mV" }.joined(separator: " / ")
                infoRow("Zellspannung", text)
            }
            if let chem = bat.chemID {
                infoRow("Chemie-ID", chem)
            }
            if let serial = bat.serial, !serial.isEmpty {
                infoRow("Seriennummer", serial)
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func adapterCard(_ adapter: AdapterTelemetry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: adapter.isWireless == true ? "wave.3.right.circle.fill" : "powerplug.fill")
                    .foregroundColor(.cyan)
                Text("Netzteil / Ladegerät")
                    .font(.headline)
            }
            if let watts = adapter.watts {
                infoRow("Nennleistung", "\(watts) W")
            }
            if let mv = adapter.voltageMV, let ma = adapter.currentMA {
                infoRow("Profil", String(format: "%.1f V @ %d mA", Double(mv) / 1000.0, ma))
            }
            if let desc = adapter.description ?? adapter.name {
                infoRow("Typ", desc)
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func lifetimeCard(_ life: BatteryLifetime) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundColor(.purple)
                Text("BMS Lebenszeit-Daten")
                    .font(.headline)
            }
            if let hours = life.totalOperatingHours {
                infoRow("Betriebszeit (BMS)", "\(hours) Std.")
            }
            if let maxT = life.maxTempC, let minT = life.minTempC {
                infoRow("Temp. Min / Max", String(format: "%.0f °C / %.0f °C", minT, maxT))
            }
            if let maxDis = life.maxDischargeCurrentMA {
                infoRow("Max. Entladestrom", "\(maxDis) mA")
            }
            if let maxChg = life.maxChargeCurrentMA {
                infoRow("Max. Ladestrom", "+\(maxChg) mA")
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private func formatDuration(_ sec: Double) -> String {
        let totalMin = Int(sec / 60.0)
        let h = totalMin / 60
        let m = totalMin % 60
        if h > 0 { return "\(h)h \(m)m Standby" }
        return "\(m) Min. Standby"
    }

    private func formatMinutes(_ mins: Double) -> String {
        if mins >= 60.0 {
            return String(format: "%.1f Std.", mins / 60.0)
        }
        return String(format: "%.0f Min.", mins)
    }
}

struct LiveSparklineView: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let minV = (values.min() ?? -500) - 30
            let maxV = (values.max() ?? 0) + 30
            let range = max(50.0, maxV - minV)

            let points: [CGPoint] = values.enumerated().map { idx, val in
                let x = values.count > 1 ? w * CGFloat(idx) / CGFloat(values.count - 1) : w
                let norm = (val - minV) / range
                let y = h * (1.0 - CGFloat(norm))
                return CGPoint(x: x, y: y)
            }

            let lineColor: Color = (values.last ?? 0) >= 0 ? .cyan : ((values.last ?? 0) <= -500 ? .orange : .green)

            ZStack {
                if minV < 0 && maxV > 0 {
                    let zeroY = h * (1.0 - CGFloat((0 - minV) / range))
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: zeroY))
                        p.addLine(to: CGPoint(x: w, y: zeroY))
                    }
                    .stroke(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }

                if points.count >= 2 {
                    Path { p in
                        p.move(to: CGPoint(x: points.first!.x, y: h))
                        for pt in points {
                            p.addLine(to: pt)
                        }
                        p.addLine(to: CGPoint(x: points.last!.x, y: h))
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [lineColor.opacity(0.28), lineColor.opacity(0.02)]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { p in
                        p.move(to: points[0])
                        for pt in points.dropFirst() {
                            p.addLine(to: pt)
                        }
                    }
                    .stroke(lineColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

struct PowerlogCurveView: View {
    let points: [PowerlogBatteryPoint]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let sorted = points.sorted { $0.hoursAgo > $1.hoursAgo }
            let coords: [CGPoint] = sorted.map { pt in
                let xFrac = max(0.0, min(1.0, (24.0 - pt.hoursAgo) / 24.0))
                let yFrac = max(0.0, min(1.0, pt.level / 100.0))
                return CGPoint(x: w * CGFloat(xFrac), y: h * CGFloat(1.0 - yFrac))
            }

            ZStack {
                // 50% reference line
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.5))
                    p.addLine(to: CGPoint(x: w, y: h * 0.5))
                }
                .stroke(Color.gray.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if coords.count >= 2 {
                    Path { p in
                        p.move(to: CGPoint(x: coords.first!.x, y: h))
                        for c in coords { p.addLine(to: c) }
                        p.addLine(to: CGPoint(x: coords.last!.x, y: h))
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [Color.cyan.opacity(0.28), Color.cyan.opacity(0.02)]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { p in
                        p.move(to: coords[0])
                        for c in coords.dropFirst() { p.addLine(to: c) }
                    }
                    .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}
