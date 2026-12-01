import Foundation

@MainActor
final class PreferencesStore: ObservableObject {
    @Published var hudEnabled: Bool = false
    @Published var hudCompact: Bool = false
    @Published var hudIntervalSec: Double = 3.0
    @Published var powerProfile: String = "balanced"
    @Published var autoLpmOnLock: Bool = false
    @Published var autoLpmDelaySec: Int = 120
    @Published var autoLpmNightOnly: Bool = false
    @Published var autoLpmNightStartHour: Int = 22
    @Published var autoLpmNightEndHour: Int = 7
    @Published var autoLpmMaxPercent: Int = 0
    @Published var autoLpmThreshold: Int = 0
    @Published var reduceMotionEnabled: Bool = false
    @Published var limitFrameRate60Hz: Bool = false
    @Published var standbyTrackingEnabled: Bool = true
    @Published var tweakInstalled: Bool = false

    init() {
        load()
    }

    func load() {
        tweakInstalled = BPRootRunner.isTweakInstalled()
        let path = BPRootRunner.preferencesFilePath()
        guard let dict = NSDictionary(contentsOfFile: path) as? [String: Any] else {
            return
        }
        hudEnabled = (dict["hudEnabled"] as? Bool) ?? false
        hudCompact = (dict["hudCompact"] as? Bool) ?? false
        if let interval = dict["hudIntervalSec"] as? Double, interval >= 1.0, interval <= 30.0 {
            hudIntervalSec = interval
        }
        if let profile = dict["powerProfile"] as? String {
            powerProfile = profile
        }
        autoLpmOnLock = (dict["autoLpmOnLock"] as? Bool) ?? false
        if let delay = dict["autoLpmDelaySec"] as? Int, delay >= 0, delay <= 1800 {
            autoLpmDelaySec = delay
        }
        autoLpmNightOnly = (dict["autoLpmNightOnly"] as? Bool) ?? false
        if let startH = dict["autoLpmNightStartHour"] as? Int, (0...23).contains(startH) {
            autoLpmNightStartHour = startH
        }
        if let endH = dict["autoLpmNightEndHour"] as? Int, (0...23).contains(endH) {
            autoLpmNightEndHour = endH
        }
        autoLpmMaxPercent = (dict["autoLpmMaxPercent"] as? Int) ?? 0
        autoLpmThreshold = (dict["autoLpmThreshold"] as? Int) ?? 0
        reduceMotionEnabled = (dict["reduceMotionEnabled"] as? Bool) ?? false
        limitFrameRate60Hz = (dict["limitFrameRate60Hz"] as? Bool) ?? false
        if let track = dict["standbyTrackingEnabled"] as? Bool {
            standbyTrackingEnabled = track
        }
    }

    func applyPowerProfilePreset(_ preset: String) {
        powerProfile = preset
        switch preset {
        case "balanced":
            autoLpmOnLock = true
            autoLpmDelaySec = 300
            autoLpmNightOnly = false
            autoLpmMaxPercent = 85
            autoLpmThreshold = 30
            reduceMotionEnabled = false
            limitFrameRate60Hz = false
        case "eco":
            autoLpmOnLock = true
            autoLpmDelaySec = 120
            autoLpmNightOnly = false
            autoLpmMaxPercent = 0
            autoLpmThreshold = 40
            reduceMotionEnabled = true
            limitFrameRate60Hz = false
        case "ultra":
            autoLpmOnLock = true
            autoLpmDelaySec = 60
            autoLpmNightOnly = false
            autoLpmMaxPercent = 0
            autoLpmThreshold = 60
            reduceMotionEnabled = true
            limitFrameRate60Hz = true
        default:
            break
        }
        save(notifyProfile: true)
    }

    func save(notifyProfile: Bool = false) {
        let path = BPRootRunner.preferencesFilePath()
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)

        var dict = (NSDictionary(contentsOfFile: path) as? [String: Any]) ?? [:]
        dict["hudEnabled"] = hudEnabled
        dict["hudCompact"] = hudCompact
        dict["hudIntervalSec"] = hudIntervalSec
        dict["powerProfile"] = powerProfile
        dict["autoLpmOnLock"] = autoLpmOnLock
        dict["autoLpmDelaySec"] = autoLpmDelaySec
        dict["autoLpmNightOnly"] = autoLpmNightOnly
        dict["autoLpmNightStartHour"] = autoLpmNightStartHour
        dict["autoLpmNightEndHour"] = autoLpmNightEndHour
        dict["autoLpmMaxPercent"] = autoLpmMaxPercent
        dict["autoLpmThreshold"] = autoLpmThreshold
        dict["reduceMotionEnabled"] = reduceMotionEnabled
        dict["limitFrameRate60Hz"] = limitFrameRate60Hz
        dict["standbyTrackingEnabled"] = standbyTrackingEnabled

        _ = (dict as NSDictionary).write(toFile: path, atomically: true)
        BPRootRunner.postPreferencesChangedNotification()
        if notifyProfile {
            BPRootRunner.postPowerProfileChangedNotification()
        }
    }
}
