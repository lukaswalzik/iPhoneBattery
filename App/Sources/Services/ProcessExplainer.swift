import Foundation

struct ProcessExplanation: Identifiable {
    let key: String
    let title: String
    let shortDE: String
    let detailDE: String
    let savingTipDE: String?

    var id: String { key }
}

enum ProcessExplainer {

    static let entries: [ProcessExplanation] = [
        ProcessExplanation(
            key: "backboardd",
            title: "backboardd",
            shortDE: "Steuert Display, Touch & 120 Hz ProMotion",
            detailDE: "Nimmt alle Touch-Eingaben entgegen und koordiniert den Bildschirm-Refresh (120 Hz ProMotion). Bei aktivem Scrollen oder Videos sind 20–50 % CPU normal; im Stillstand sollte es unter 5 % fallen.",
            savingTipDE: "Display-Helligkeit senken, 60 Hz („Bildrate beschränken“) testen oder „Bewegung reduzieren“ aktivieren."
        ),
        ProcessExplanation(
            key: "springboard",
            title: "SpringBoard",
            shortDE: "Home-Bildschirm, Sperrbildschirm & Widgets",
            detailDE: "Die iOS-Benutzeroberfläche für Homescreen, Sperrbildschirm, Kontrollzentrum und fast alle visuellen Jailbreak-Tweaks.",
            savingTipDE: "Viele aktive SpringBoard-Tweaks summieren sich. Im Tab „Tweaks“ über den Filter „Empfohlen“ unnötige Tweaks testen."
        ),
        ProcessExplanation(
            key: "nanotimekitcompaniond",
            title: "nanotimekitcompaniond",
            shortDE: "Apple-Watch-Zifferblatt- & Sperrbildschirm-Dienst",
            detailDE: "Synchronisiert eigentlich Apple-Watch-Zifferblätter und Sperrbildschirm-Komplikationen. Auf iOS 16 läuft er teils auch ganz ohne Apple Watch regelmäßig im Hintergrund an.",
            savingTipDE: "Ohne Apple Watch kannst du ihn im Tab „Steuerung“ risikofrei pausieren (Neustart stellt ihn automatisch wieder her) und animierte Sperrbildschirm-Widgets entfernen."
        ),
        ProcessExplanation(
            key: "duetexpertd",
            title: "duetexpertd",
            shortDE: "Siri-Vorschläge & App-Verhaltensanalyse",
            detailDE: "Lernt im Hintergrund, welche Apps, Kontakte und Kurzbefehle du wann nutzt, um Siri-Vorschläge auf Sperrbildschirm, Suche und Homescreen anzuzeigen.",
            savingTipDE: "In iOS Einstellungen → „Siri & Suchen“ (Direktsprung im Tab „Steuerung“) die Vorschläge für Suche, Sperrbildschirm und Homescreen ausschalten."
        ),
        ProcessExplanation(
            key: "coreduetd",
            title: "coreduetd",
            shortDE: "iOS-Kontext & Hintergrund-Planung",
            detailDE: "Sammelt Nutzungsstatistiken für Bildschirmzeit, Siri-Intelligenz und Hintergrund-Zeitpläne.",
            savingTipDE: "Siri-Vorschläge reduzieren und unnötige Hintergrundaktualisierung abschalten."
        ),
        ProcessExplanation(
            key: "mediaserverd",
            title: "mediaserverd",
            shortDE: "Audio-, Video- & Kamera-Engine",
            detailDE: "Verarbeitet jede Audio-, Video-, YouTube-, Sprachnachrichten- und Kamera-Wiedergabe. Bei laufendem Video oder Musik normal aktiv; ohne Medien sollte es unter 1 % liegen.",
            savingTipDE: "Falls aktiv ohne laufendes Audio/Video: hängende Media-Apps schließen oder Media-Tweaks prüfen."
        ),
        ProcessExplanation(
            key: "commcenter",
            title: "CommCenter",
            shortDE: "Mobilfunk-Modem (5G / LTE / Telefonie)",
            detailDE: "Steuert das Mobilfunk-Modem, Netzsuche, 5G/LTE-Wechsel und mobile Daten. Bei schwachem 5G-Empfang einer der größten Stromverbraucher.",
            savingTipDE: "Bei schwachem Netz in den Mobilfunk-Einstellungen auf „LTE“ statt „5G aktiviert“ umstellen."
        ),
        ProcessExplanation(
            key: "wifid",
            title: "wifid",
            shortDE: "WLAN-Verbindung & Netzwerk-Suche",
            detailDE: "Verwaltet WLAN-Verbindungen, Roaming und WLAN-Suche im Hintergrund.",
            savingTipDE: "Bei aktivem Choicy-Schutz bleiben Tweaks aus wifid fern."
        ),
        ProcessExplanation(
            key: "com.apple.driverkit-applebcmwlan",
            title: "AppleBCMWLAN",
            shortDE: "WLAN-Hardware-Treiber",
            detailDE: "Direkter Treiber für den WLAN-Chip. Hohe Wakeups entstehen bei aktivem Streaming, Downloads oder AirDrop.",
            savingTipDE: "Normal bei Downloads/Streaming; im Standby hilft Auto-LPM."
        ),
        ProcessExplanation(
            key: "locationd",
            title: "locationd",
            shortDE: "GPS & Ortungsdienste",
            detailDE: "Verarbeitet Standortabfragen von Apps, Wetter-Widgets und Systemdiensten.",
            savingTipDE: "In Ortungsdiensten Apps von „Immer“ auf „Beim Verwenden“ stellen und unnötige Systemdienste (z. B. Wichtige Orte) deaktivieren."
        ),
        ProcessExplanation(
            key: "gpsd",
            title: "gpsd",
            shortDE: "GPS-Empfänger-Dienst",
            detailDE: "Kommuniziert direkt mit dem GPS-Chip, wenn eine App genauen Standort anfordert.",
            savingTipDE: "Prüfe, ob ein GPS-Spoofer-Tweak oder eine Karten-App im Hintergrund aktiv ist."
        ),
        ProcessExplanation(
            key: "assetsd",
            title: "assetsd",
            shortDE: "iOS-Fotomediathek-Datenbank",
            detailDE: "Verwaltet die Fotos-Bibliothek, iCloud-Fotos und Medien-Zugriffe anderer Apps. Crash-Loops hier kosten viel Akku.",
            savingTipDE: "Wenn assetsd abstürzt, Tweak-Injektion für assetsd im Choicy Daemon-Schutz blockieren."
        ),
        ProcessExplanation(
            key: "photoanalysisd",
            title: "photoanalysisd",
            shortDE: "Foto-KI (Gesichter, Objekte, Rückblicke)",
            detailDE: "Analysiert Fotos im Hintergrund für Personen-, Text- und Objekterkennung.",
            savingTipDE: "Sollte vor allem am Ladegerät laufen; Auto-LPM bremst Hintergrund-Jobs im Akkubetrieb."
        ),
        ProcessExplanation(
            key: "bluetoothd",
            title: "bluetoothd",
            shortDE: "Bluetooth-Verbindungen (AirPods, Ringe, Zubehör)",
            detailDE: "Steuert klassisches Bluetooth und BLE-Zubehör wie AirPods, Kopfhörer oder Smart-Ringe.",
            savingTipDE: "Normal bei gekoppeltem BLE-Zubehör. Bei Problemen Tweak-Injektion über Choicy prüfen."
        ),
        ProcessExplanation(
            key: "sharingd",
            title: "sharingd",
            shortDE: "AirDrop, Handoff & Kopfhörer-Popups",
            detailDE: "Zuständig für AirDrop, universelle Zwischenablage, Handoff und AirPods-Erkennung.",
            savingTipDE: "AirDrop auf „Empfangen aus“ oder „Nur für Kontakte“ stellen spart BLE-Scans."
        ),
        ProcessExplanation(
            key: "nearbyd",
            title: "nearbyd",
            shortDE: "Ultrabreitband (U1) & Nähe-Erkennung",
            detailDE: "Nutzt den U1-Chip für AirTags, Wo ist? und präzises AirDrop.",
            savingTipDE: "Normalerweise sehr sparsam; Choicy-Schutz verhindert unnötige Tweak-Last."
        ),
        ProcessExplanation(
            key: "searchd",
            title: "searchd",
            shortDE: "Spotlight-Suche & App-Indexierung",
            detailDE: "Indiziert Apps, Nachrichten und Dateien für die Spotlight-Suche.",
            savingTipDE: "In „Siri & Suchen“ die Indizierung für selten genutzte Apps deaktivieren."
        ),
        ProcessExplanation(
            key: "searchpartyd",
            title: "searchpartyd",
            shortDE: "„Wo ist?“-Netzwerk (AirTags / Offline-Suche)",
            detailDE: "Scannt periodisch im Hintergrund nach Bluetooth-Signalen für Apples „Wo ist?“-Netzwerk.",
            savingTipDE: "Normal im niedrigen Bereich; über Choicy von Tweaks geschützt halten."
        ),
        ProcessExplanation(
            key: "accessibilityuiserver",
            title: "AccessibilityUIServer",
            shortDE: "Bedienungshilfen-Overlay (z. B. AssistiveTouch)",
            detailDE: "Zeichnet Overlays von Bedienungshilfen oder bestimmten UIKit-Tweaks.",
            savingTipDE: "Lädt globale UIKit-Tweaks mit — weniger globale Tweaks halten ihn ruhig."
        ),
        ProcessExplanation(
            key: "kbd",
            title: "kbd / Tastatur",
            shortDE: "iOS-Tastatur & Autokorrektur-Lernen",
            detailDE: "Verarbeitet Tastatur-Eingaben, Textvorschläge und Wörterbuch-Synchronisation.",
            savingTipDE: "Bei normalem Tippen unauffällig."
        ),
        ProcessExplanation(
            key: "apsd",
            title: "apsd",
            shortDE: "Apple Push-Benachrichtigungen",
            detailDE: "Hält die Verbindung zu Apples Push-Servern für WhatsApp, Mail und Benachrichtigungen offen.",
            savingTipDE: "Mitteilungen für unwichtige Apps abschalten reduziert dauerhafte Aufwach-Impulse."
        ),
        ProcessExplanation(
            key: "runningboardd",
            title: "runningboardd",
            shortDE: "iOS-Prozess- & Hintergrund-Verwaltung",
            detailDE: "Entscheidet, welche Apps im Hintergrund weiterlaufen oder eingefroren werden.",
            savingTipDE: "System-Kernprozess — nicht beenden."
        ),
        ProcessExplanation(
            key: "cloudd",
            title: "cloudd",
            shortDE: "iCloud Drive & App-Sync",
            detailDE: "Synchronisiert App-Daten, Notizen und Dateien über iCloud.",
            savingTipDE: "Auto-LPM pausiert nicht dringende iCloud-Syncs im Standby automatisch."
        ),
        ProcessExplanation(
            key: "symptomsd",
            title: "symptomsd",
            shortDE: "Netzwerk- & Verbindungs-Diagnose",
            detailDE: "Überwacht WLAN/Mobilfunk-Qualität (z. B. WLAN-Unterstützung) und App-Datenverbrauch.",
            savingTipDE: "„WLAN-Unterstützung“ in den Mobilfunk-Einstellungen ausschalten spart Mobilfunk-Wechsel."
        ),
        ProcessExplanation(
            key: "aggregated",
            title: "aggregated",
            shortDE: "iOS-Batterie- & Powerlog-Aufzeichnung",
            detailDE: "Schreibt die offiziellen iOS-Akku-Statistiken in die Powerlog-Datenbank.",
            savingTipDE: "Normalerweise sehr sparsam."
        ),
        ProcessExplanation(
            key: "cfprefsd",
            title: "cfprefsd",
            shortDE: "Einstellungs-Speicher (Plist-Dienst)",
            detailDE: "Verwaltet das Lesen und Schreiben von App- und Tweak-Einstellungen.",
            savingTipDE: "Sehr hohe Last deutet oft auf einen Tweak hin, der ständig Einstellungen schreibt."
        ),
        ProcessExplanation(
            key: "mdnsresponder",
            title: "mDNSResponder",
            shortDE: "DNS-Auflösung & lokales Netzwerk",
            detailDE: "Löst alle Internet-Domains auf (auch bei Adblockern wie LetMeBlock).",
            savingTipDE: "Normal bei Internet-Nutzung."
        ),
        ProcessExplanation(
            key: "batterypulse",
            title: "BatteryPulse",
            shortDE: "Diese Diagnose-App (nur aktiv solange offen)",
            detailDE: "Verbraucht nur etwas CPU, solange du die App aktiv geöffnet hast und Live-Werte alle paar Sekunden abfragst. Geschlossen verbraucht sie 0 %.",
            savingTipDE: "Für ruhige Live-Messung Aktualisierung in „Steuerung“ auf 5 Sek. oder Pause stellen."
        ),
        ProcessExplanation(
            key: "reynard",
            title: "Reynard",
            shortDE: "Alternativer Browser (WebKit / Tabs)",
            detailDE: "Browser-Prozesse und Web-Helper für geöffnete Tabs. Viele offene Tabs verbrauchen RAM (DRAM) und CPU.",
            savingTipDE: "Nicht benötigte Tabs schließen oder Browser nach langer Nutzung einmal komplett beenden."
        ),
        ProcessExplanation(
            key: "com.burbn.instagram",
            title: "Instagram",
            shortDE: "Social-Media-App (Reels / Videos)",
            detailDE: "Auto-Play-Videos (Reels), 120 Hz Scrollen und Mobilfunk-Nachladen ziehen bei aktiver Nutzung typischerweise viel Energie.",
            savingTipDE: "Hintergrundaktualisierung für Instagram ausschalten und in der App „Weniger mobile Daten“ aktivieren."
        ),
        ProcessExplanation(
            key: "com.google.ios.youtube",
            title: "YouTube",
            shortDE: "Video-Streaming-App",
            detailDE: "Video-Dekodierung, Audio und Display-Helligkeit dominieren den Verbrauch während der Wiedergabe.",
            savingTipDE: "OLED-Dark-Mode nutzen und bei mobilem Netz 720p/1080p statt 4K wählen."
        ),
        ProcessExplanation(
            key: "com.apple.mobilesafari",
            title: "Safari",
            shortDE: "Apple Webbrowser",
            detailDE: "Webseiten-Rendering, JavaScript und Video-Einbettungen.",
            savingTipDE: "Viele offene Tabs mit Skripten/Werbung gelegentlich schließen."
        ),
        ProcessExplanation(
            key: "com.google.gemini",
            title: "Gemini",
            shortDE: "KI-App",
            detailDE: "Aktive Chat-/Sprach-Nutzung und Netzwerk-Streaming.",
            savingTipDE: "Verbrauch entsteht vor allem bei aktiver Nutzung im Vordergrund."
        ),
        ProcessExplanation(
            key: "net.whatsapp.whatsapp",
            title: "WhatsApp",
            shortDE: "Messenger (Chats, Medien, Backups)",
            detailDE: "Nachrichten, Sprachnachrichten und Medien-Downloads.",
            savingTipDE: "Auto-Download für Videos im Mobilfunk deaktivieren."
        ),
        ProcessExplanation(
            key: "wifi-idle",
            title: "WiFi-Idle",
            shortDE: "WLAN-Chip im Bereitschaftsmodus",
            detailDE: "Grundverbrauch des WLAN-Chips im Ruhebetrieb — völlig normal, wenn WLAN dauerhaft an ist.",
            savingTipDE: "Im Vergleich zu 5G/Mobilfunk ist WLAN fast immer deutlich sparsamer."
        )
    ]

    static let glossaryEntries: [ProcessExplanation] = [
        entries[0],  // backboardd
        entries[1],  // SpringBoard
        entries[2],  // nanotimekitcompaniond
        entries[3],  // duetexpertd
        entries[5],  // mediaserverd
        entries[6],  // CommCenter
        entries[9],  // locationd
        entries[11], // assetsd
        entries[13], // bluetoothd
        entries[16], // searchd
        entries[19], // apsd
        entries[22]  // cloudd
    ]

    static func info(for rawName: String) -> ProcessExplanation? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        if let exact = entries.first(where: { $0.key == lower }) {
            return exact
        }
        if lower.contains("nanotimekit") {
            return entries.first(where: { $0.key == "nanotimekitcompaniond" })
        }
        if lower.contains("duetexpert") {
            return entries.first(where: { $0.key == "duetexpertd" })
        }
        if lower.contains("reynard") {
            return entries.first(where: { $0.key == "reynard" })
        }
        if lower.contains("instagram") {
            return entries.first(where: { $0.key == "com.burbn.instagram" })
        }
        if lower.contains("youtube") {
            return entries.first(where: { $0.key == "com.google.ios.youtube" })
        }
        if lower.contains("mobilesafari") || lower == "safari" {
            return entries.first(where: { $0.key == "com.apple.mobilesafari" })
        }
        if lower.contains("gemini") {
            return entries.first(where: { $0.key == "com.google.gemini" })
        }
        if lower.contains("whatsapp") {
            return entries.first(where: { $0.key == "net.whatsapp.whatsapp" })
        }
        if lower.contains("applebcmwlan") {
            return entries.first(where: { $0.key == "com.apple.driverkit-applebcmwlan" })
        }
        if lower.contains("textinput") || lower == "kbd" {
            return entries.first(where: { $0.key == "kbd" })
        }
        if lower.contains("wifi") && lower.contains("idle") {
            return entries.first(where: { $0.key == "wifi-idle" })
        }
        return nil
    }

    static func shortSummary(for rawName: String) -> String? {
        info(for: rawName)?.shortDE
    }

    static func liveFlowRating(currentMA: Int, charging: Bool) -> (label: String, detail: String) {
        if charging {
            if currentMA >= 1500 {
                return ("Schnellladen aktiv", "Hoher Ladestrom — leichte Erwärmung ist normal.")
            }
            if currentMA > 0 {
                return ("Lädt gleichmäßig", "Schonende Ladung am Netzteil.")
            }
            return ("Am Strom · Erhaltung", "Akku ist voll oder das Netzteil versorgt das Gerät direkt.")
        }

        let drain = abs(currentMA)
        switch drain {
        case 0..<220:
            return ("Sehr sparsam", "Ideal für ruhige Display-Nutzung (Richtwert: unter 250 mA).")
        case 220..<400:
            return ("Normal bei aktivem Display", "Typisch beim Lesen, Scrollen oder bei mittlerer Helligkeit.")
        case 400..<700:
            return ("Erhöhter Verbrauch", "Typisch bei 5G, Videos, Kamera, hoher Helligkeit oder Hintergrund-Aktivität.")
        default:
            return ("Sehr hoher Verbrauch", "Über 700 mA — prüfe im Tab „Prozesse“ (Sortierung „CPU %“), ob etwas hängen bleibt.")
        }
    }

    static func scopeExplanation(for scope: String) -> String {
        switch scope {
        case "global_system":
            return "Wird in fast alle iOS-Prozesse und System-Daemons geladen. Nur für unverzichtbare System-Tools (wie Choicy oder Crane) sinnvoll."
        case "global_uikit":
            return "Wird in jede einzelne App mit Oberfläche (UIKit) sowie SpringBoard geladen. Viele Global-UIKit-Tweaks erhöhen RAM- und Grundlast spürbar."
        case "daemon":
            return "Hakt sich gezielt in Hintergrund-Systemdienste (Daemons) ein. Kann im Standby Akku kosten, wenn der Daemon häufig aufwacht."
        case "springboard":
            return "Lädt ausschließlich im Home-/Sperrbildschirm (SpringBoard). Einzeln meist leicht, viele gleichzeitig erhöhen aber die SpringBoard-Last."
        case "springboard_multi":
            return "Lädt in SpringBoard plus einzelne Systemdienste (z. B. mediaserverd oder runningboardd)."
        case "app_specific":
            return "Lädt nur in bestimmte Ziel-Apps und kostet im Ruhebetrieb fast keinen Akku, solange diese Apps geschlossen sind."
        default:
            return "Hat keine feste Filter-Plist und kann dadurch breit geladen werden — lohnt sich besonders genau zu prüfen."
        }
    }
}
