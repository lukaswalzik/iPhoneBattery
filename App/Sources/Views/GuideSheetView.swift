import SwiftUI

struct GuideSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("In 3 Schritten Stromfresser finden")) {
                    stepRow(
                        number: "1",
                        color: .green,
                        title: "Übersicht prüfen (Ampel & Powerlog)",
                        detail: "Schau zuerst auf „Standby-Drain“ (gut: unter 40 mA) und „Apple Powerlog → 7-Tage-Trend“. Dort siehst du sofort, was über Tage wirklich Akku gekostet hat."
                    )
                    stepRow(
                        number: "2",
                        color: .orange,
                        title: "Tab „Prozesse“ sortieren",
                        detail: "Sortiere nach „CPU-Zeit“ für stille Dauer-Fresser (z. B. duetexpertd oder hängende Daemons) oder nach „CPU %“ bei akut hohem Entladestrom. Tippe auf jede Zeile für eine Erklärung."
                    )
                    stepRow(
                        number: "3",
                        color: .cyan,
                        title: "Sicher gegensteuern",
                        detail: "Nutze im Tab „Steuerung“ das Profil „Alltag Sparsam“, das iOS-Spar-Cockpit und — falls du keine Apple Watch hast — die Watch-Dienst-Pause. Unnötige Tweaks pausierst du sicher im Tab „Tweaks“."
                    )
                }

                Section(header: Text("Messwerte einfach erklärt")) {
                    metricRow(
                        term: "Entladestrom (mA)",
                        color: .green,
                        meaning: "Aktueller Stromfluss aus dem Akku. Display an & ruhig: 150–300 mA gut · Videos/5G: 400–650 mA normal · dauerhaft über 700 mA im Stillstand = verdächtig."
                    )
                    metricRow(
                        term: "Standby-Drain (Screen-Off)",
                        color: .indigo,
                        meaning: "Durchschnittlicher Verbrauch bei gesperrtem Bildschirm. Gut: 15–40 mA (~0,5–1,2 %/h) · Erhöht: über 60 mA (~2 %/h)."
                    )
                    metricRow(
                        term: "Wakeups / s",
                        color: .orange,
                        meaning: "Wie oft pro Sekunde ein Prozess den Prozessor aufweckt. Beim Scrollen/Video sind 100–400/s normal; im Stillstand sollten Hintergrund-Daemons unter 15/s bleiben."
                    )
                    metricRow(
                        term: "CPU-Zeit (kumuliert)",
                        color: .cyan,
                        meaning: "Gesamte Rechenzeit eines Prozesses seit seinem Start. Enttarnt stille Dauer-Verbraucher, die in einer 0,5-Sekunden-Momentaufnahme gerade schlafen."
                    )
                    metricRow(
                        term: "Roh-Kapazität & WeightedRa",
                        color: .purple,
                        meaning: "Echte Hardware-Gesundheit deines Akkus (ohne iOS-Schönrechnung). WeightedRa zeigt den Innenwiderstand: unter 120 = sehr frischer Akku."
                    )
                }

                Section(header: Text("Was macht welcher Schalter?")) {
                    featureRow(
                        icon: "bolt.shield.fill",
                        color: .green,
                        title: "Auto-Stromsparmodus (Steuerung)",
                        detail: "Schaltet beim Sperren und unter deiner Akku-Schwelle automatisch den Stromsparmodus ein. Wenn du ihn manuell ausschaltest (Kontrollzentrum/Einstellungen), respektiert BatteryPulse das bis zum nächsten Aufladen über die Schwelle."
                    )
                    featureRow(
                        icon: "slider.horizontal.3",
                        color: .cyan,
                        title: "iOS-Spar-Cockpit (Steuerung)",
                        detail: "Direktsprünge zu den wirksamsten iOS-Einstellungen (Siri-Vorschläge, LTE/5G, Hintergrundaktualisierung, Ortung, 60 Hz). Alles ganz normale iOS-Schalter."
                    )
                    featureRow(
                        icon: "applewatch.slash",
                        color: .indigo,
                        title: "Watch-Dienst pausieren (Steuerung)",
                        detail: "Pausiert nanotimekitcompaniond temporär, wenn du keine Apple Watch besitzt. 100 % sicher: Ein Neustart des iPhones stellt ihn automatisch wieder her."
                    )
                    featureRow(
                        icon: "shield.lefthalf.filled",
                        color: .blue,
                        title: "Choicy Daemon-Schutz",
                        detail: "Schaltet KEINE iOS-Dienste ab, sondern verhindert nur, dass Jailbreak-Tweaks in empfindliche System-Daemons geladen werden. Völlig harmlos & jederzeit rückgängig."
                    )
                    featureRow(
                        icon: "puzzlepiece.extension.fill",
                        color: .orange,
                        title: "Tweaks deaktivieren (Tweaks)",
                        detail: "Benennt ein Tweak sicher in .disabled um und speichert ein Backup. Wirkt erst nach dem grünen „Respring“-Button. Im Filter „Aus“ jederzeit wieder aktivierbar."
                    )
                    featureRow(
                        icon: "xmark.octagon.fill",
                        color: .red,
                        title: "Prozess beenden (SIGKILL)",
                        detail: "Nur für hängende Amok-Prozesse (z. B. dauerhaft 80–100 % CPU). Kritische iOS-Kernprozesse sind gesperrt, damit nichts kaputtgehen kann."
                    )
                }

                Section(
                    header: Text("Wichtige iOS-Namen im Klartext"),
                    footer: Text("Tipp: Im Tab „Prozesse“ steht direkt unter bekannten Einträgen eine Kurz-Erklärung, und beim Antippen erhältst du konkrete Spartipps.")
                ) {
                    ForEach(ProcessExplainer.glossaryEntries) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                            Text(item.shortDE)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.cyan)
                            Text(item.detailDE)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Hilfe & Erklärung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }

    private func stepRow(number: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .background(color.opacity(0.22))
                .foregroundColor(color)
                .clipShape(Circle())
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func metricRow(term: String, color: Color, meaning: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(term)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(color)
            Text(meaning)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func featureRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundColor(color)
                .font(.body)
                .frame(width: 22)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
