import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var telemetry: TelemetryStore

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
                            Text("Lese IOKit-Akkuwerte & Prozess-Telemetrie…")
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
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            telemetry.autoRefresh.toggle()
                        } label: {
                            Image(systemName: telemetry.autoRefresh ? "pause.circle.fill" : "play.circle.fill")
                                .foregroundColor(telemetry.autoRefresh ? .green : .orange)
                        }

                        Button {
                            Task { await telemetry.refreshNow() }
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
                    Text("Ø Strom: \(bat.averageAmperageMA ?? ma) mA")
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
                // Zero-mA reference line if within visible range
                if minV < 0 && maxV > 0 {
                    let zeroY = h * (1.0 - CGFloat((0 - minV) / range))
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: zeroY))
                        p.addLine(to: CGPoint(x: w, y: zeroY))
                    }
                    .stroke(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }

                // Shaded gradient area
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

                    // Stroke line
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
