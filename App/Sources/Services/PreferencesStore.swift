import Foundation

@MainActor
final class PreferencesStore: ObservableObject {
    @Published var hudEnabled: Bool = false
    @Published var hudCompact: Bool = false
    @Published var hudIntervalSec: Double = 3.0
    @Published var powerProfile: String = "balanced"
    @Published var autoLpmOnLock: Bool = false
    @Published var autoLpmThreshold: Int = 0
    @Published var reduceMotionEnabled: Bool = false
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
        autoLpmThreshold = (dict["autoLpmThreshold"] as? Int) ?? 0
        reduceMotionEnabled = (dict["reduceMotionEnabled"] as? Bool) ?? false
        if let track = dict["standbyTrackingEnabled"] as? Bool {
            standbyTrackingEnabled = track
        }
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
        dict["autoLpmThreshold"] = autoLpmThreshold
        dict["reduceMotionEnabled"] = reduceMotionEnabled
        dict["standbyTrackingEnabled"] = standbyTrackingEnabled

        _ = (dict as NSDictionary).write(toFile: path, atomically: true)
        BPRootRunner.postPreferencesChangedNotification()
        if notifyProfile {
            BPRootRunner.postPowerProfileChangedNotification()
        }
    }
}
