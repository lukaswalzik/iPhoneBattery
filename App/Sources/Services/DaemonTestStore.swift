import Combine
import CoreFoundation
import Foundation

enum DaemonTestTarget: String, CaseIterable, Codable, Identifiable {
    case watch = "nanotimekitcompaniond"
    case photos = "assetsd"
    case media = "mediaserverd"
    case spotlight = "searchd"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .watch: return "nanotimekitcompaniond · Watch"
        case .photos: return "assetsd · Fotos"
        case .media: return "mediaserverd · Medien"
        case .spotlight: return "searchd · Spotlight"
        }
    }
}

struct DaemonTestReading: Codable {
    let timestamp: Double
    let batteryPercent: Int
    let batteryMAh: Int?
    let process: DaemonTestProcess?

    init(_ snapshot: TelemetrySnapshot, target: DaemonTestTarget) throws {
        guard let timestamp = snapshot.timestamp,
              let battery = snapshot.battery, battery.available,
              let percent = battery.percent, (0...100).contains(percent),
              let connected = battery.externalConnected else {
            throw DaemonTestError.batteryUnavailable
        }
        guard !connected else { throw DaemonTestError.chargerConnected }
        self.timestamp = timestamp
        self.batteryPercent = percent
        self.batteryMAh = battery.rawCurrentCapacityMAh.flatMap { $0 > 0 ? $0 : nil }

        let matches = snapshot.processes?.filter {
            $0.name == target.rawValue && $0.bundleId.isEmpty &&
            ($0.path.hasPrefix("/System/Library/") || $0.path.hasPrefix("/usr/libexec/"))
        } ?? []
        if matches.count == 1, let match = matches.first, let started = match.processStartEpoch,
           match.rusageAvailable == true, started > 0 {
            process = DaemonTestProcess(pid: match.pid, started: started, cpuSeconds: match.totalCpuSec)
        } else {
            process = nil
        }
    }
}

struct DaemonTestProcess: Codable {
    let pid: Int
    let started: Double
    let cpuSeconds: Double
}

struct DaemonTestSession: Codable {
    var id = UUID()
    let target: DaemonTestTarget
    var baseline: DaemonTestReading
    let injectionOverride: DaemonTestOverride?
    var restartObserved = false
}

struct DaemonTestOverride: Codable {
    let previousValue: Bool?
    let initialProcess: DaemonTestProcess?
}

struct DaemonTestResult: Codable, Identifiable {
    let id: UUID
    let target: DaemonTestTarget
    let baseline: DaemonTestReading
    let end: DaemonTestReading
    let pausedInjection: Bool
    let restartObserved: Bool

    var duration: Double { end.timestamp - baseline.timestamp }
    var percentagePoints: Int { baseline.batteryPercent - end.batteryPercent }

    var rate: Double? {
        guard duration >= 30 * 60, let a = baseline.batteryMAh, let b = end.batteryMAh,
              (30...85).contains(baseline.batteryPercent), (30...85).contains(end.batteryPercent),
              a >= b, percentagePoints >= 0 else { return nil }
        return Double(a - b) * 3600 / duration
    }

    var cpuDelta: Double? {
        guard let a = baseline.process, let b = end.process, a.pid == b.pid,
              a.started == b.started, b.cpuSeconds >= a.cpuSeconds else { return nil }
        return b.cpuSeconds - a.cpuSeconds
    }

    var processRestarted: Bool {
        guard let a = baseline.process, let b = end.process else { return false }
        return a.pid != b.pid || a.started != b.started
    }
}

enum DaemonTestError: LocalizedError {
    case batteryUnavailable, chargerConnected, timeInvalid, choicyUnavailable, measurementBusy
    case unsupportedPreferences, alreadyPaused, changedPreferences

    var errorDescription: String? {
        switch self {
        case .batteryUnavailable: return "Akkudaten konnten nicht vollständig gelesen werden."
        case .measurementBusy: return "Die laufende Messung dauert noch. Versuche es gleich erneut."
        case .chargerConnected: return "Ziehe das Ladekabel für die Messung ab."
        case .timeInvalid: return "Der Endzeitpunkt muss nach dem Messbeginn liegen."
        case .choicyUnavailable: return "Choicy-Einstellungen fehlen. Öffne Choicy und speichere dort zuerst eine Einstellung."
        case .unsupportedPreferences: return "Dieses Format der Choicy-Einstellungen wird nicht unterstützt."
        case .alreadyPaused: return "Choicy hat die Injektion für diesen Dienst bereits ausgeschaltet. Du kannst eine Beobachtung starten."
        case .changedPreferences: return "Die Choicy-Einstellung wurde zwischenzeitlich geändert. Prüfe den Dienst in Choicy, bevor du den Test fortsetzt."
        }
    }
}

struct ChoicyDaemonPreferences {
    private static let flag = "tweakInjectionDisabled"
    private static let domain = "daemonSettings"

    let url: URL
    let target: DaemonTestTarget
    private let originalBytes: Data
    private let root: [String: Any]
    let value: Bool?

    init(url: URL, target: DaemonTestTarget) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DaemonTestError.choicyUnavailable
        }
        let data = try Data(contentsOf: url)
        guard let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let version = root["preferenceVersion"] as? NSNumber, version.intValue == 1 else {
            throw DaemonTestError.unsupportedPreferences
        }
        let daemons = try Self.dictionary(root[Self.domain])
        let configuration = try Self.dictionary(daemons[target.rawValue])
        if let flag = configuration[Self.flag] {
            guard let bool = flag as? NSNumber, CFGetTypeID(bool) == CFBooleanGetTypeID() else {
                throw DaemonTestError.unsupportedPreferences
            }
            value = bool.boolValue
        } else {
            value = nil
        }
        self.url = url
        self.target = target
        self.originalBytes = data
        self.root = root
    }

    func write(_ newValue: Bool?) throws {
        var updated = root
        var daemons = try Self.dictionary(updated[Self.domain])
        var configuration = try Self.dictionary(daemons[target.rawValue])
        configuration[Self.flag] = newValue.map { $0 as Any }
        daemons[target.rawValue] = configuration.isEmpty ? nil : configuration
        updated[Self.domain] = daemons.isEmpty ? nil : daemons
        let data = try PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0)
        guard try Data(contentsOf: url) == originalBytes else {
            throw DaemonTestError.changedPreferences
        }
        try data.write(to: url, options: .atomic)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(rawValue: "com.opa334.choicyprefs/ReloadPrefs" as CFString),
                                             nil, nil, true)
    }

    private static func dictionary(_ value: Any?) throws -> [String: Any] {
        guard let value else { return [:] }
        guard let dictionary = value as? [String: Any] else { throw DaemonTestError.unsupportedPreferences }
        return dictionary
    }
}

@MainActor
final class DaemonTestStore: ObservableObject {
    struct State: Codable {
        var active: DaemonTestSession?
        var recent: [DaemonTestResult] = []
    }

    @Published private(set) var state = State()
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var storageAvailable = true

    var choicyAvailable: Bool { FileManager.default.fileExists(atPath: choicyURL.path) }

    private let directory = URL(fileURLWithPath: BPRootRunner.preferencesFilePath()).deletingLastPathComponent()
    private var journalURL: URL { directory.appendingPathComponent("com.lukaswalzik.batterypulse.daemon-test.json") }
    private var choicyURL: URL { directory.appendingPathComponent("com.opa334.choicyprefs.plist") }

    init() {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: journalURL))
        } catch {
            storageAvailable = false
            self.error = "Der gespeicherte Test konnte nicht geladen werden. Prüfe eine offene Änderung direkt in Choicy."
        }
    }

    func begin(target: DaemonTestTarget, pauseInjection: Bool, telemetry: TelemetryStore) async {
        guard !busy, storageAvailable, state.active == nil else { return }
        busy = true
        error = nil
        defer { busy = false }

        do {
            let snapshot = try await telemetry.captureDaemonTestSnapshot()
            let reading = try DaemonTestReading(snapshot, target: target)
            var settings: ChoicyDaemonPreferences?
            if pauseInjection {
                let current = try ChoicyDaemonPreferences(url: choicyURL, target: target)
                guard current.value != true else { throw DaemonTestError.alreadyPaused }
                settings = current
            }
            var updated = state
            updated.active = DaemonTestSession(target: target, baseline: reading,
                                               injectionOverride: settings.map { DaemonTestOverride(previousValue: $0.value, initialProcess: reading.process) })
            // Keep the recovery record before applying the setting.
            try persist(updated)
            try settings?.write(true)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func recaptureBaseline(telemetry: TelemetryStore) async {
        guard !busy, var active = state.active else { return }
        busy = true
        error = nil
        defer { busy = false }

        do {
            let snapshot = try await telemetry.captureDaemonTestSnapshot()
            let reading = try DaemonTestReading(snapshot, target: active.target)
            if let override = active.injectionOverride {
                let settings = try ChoicyDaemonPreferences(url: choicyURL, target: active.target)
                guard settings.value == true else { throw DaemonTestError.changedPreferences }
                if let initial = override.initialProcess, let current = reading.process {
                    active.restartObserved = initial.pid != current.pid || initial.started != current.started
                }
            }
            active.baseline = reading
            var updated = state
            updated.active = active
            try persist(updated)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func finish(telemetry: TelemetryStore) async {
        guard !busy, let active = state.active else { return }
        busy = true
        error = nil
        defer { busy = false }

        do {
            let snapshot = try await telemetry.captureDaemonTestSnapshot()
            let end = try DaemonTestReading(snapshot, target: active.target)
            guard end.timestamp > active.baseline.timestamp else { throw DaemonTestError.timeInvalid }
            if active.injectionOverride != nil {
                let settings = try ChoicyDaemonPreferences(url: choicyURL, target: active.target)
                guard settings.value == true else { throw DaemonTestError.changedPreferences }
            }
            try restore(active)
            var updated = state
            updated.active = nil
            updated.recent.insert(DaemonTestResult(id: active.id, target: active.target, baseline: active.baseline,
                                                  end: end, pausedInjection: active.injectionOverride != nil,
                                                  restartObserved: active.restartObserved), at: 0)
            updated.recent = Array(updated.recent.prefix(12))
            try persist(updated)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func cancel() {
        guard !busy, let active = state.active else { return }
        error = nil
        do {
            try restore(active)
            var updated = state
            updated.active = nil
            try persist(updated)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func restore(_ session: DaemonTestSession) throws {
        guard let override = session.injectionOverride else { return }
        let settings = try ChoicyDaemonPreferences(url: choicyURL, target: session.target)
        if settings.value == override.previousValue { return }
        guard settings.value == true else { throw DaemonTestError.changedPreferences }
        try settings.write(override.previousValue)
    }

    private func persist(_ updated: State) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: journalURL, options: .atomic)
        state = updated
    }
}
