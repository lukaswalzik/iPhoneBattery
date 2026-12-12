import Foundation
import SwiftUI

struct TelemetrySnapshot: Codable {
    let version: String?
    let timestamp: Double?
    let deviceModel: String?
    let osVersion: String?
    let runningAsRoot: Bool?
    let rootlessPrefix: String?
    let battery: BatteryTelemetry?
    let processSummary: ProcessSummary?
    let processes: [ProcessTelemetry]?
    let tweaks: [TweakInfo]?
    let launchDaemons: [LaunchDaemonInfo]?
    let crashes: CrashReport?
    let standby: StandbySummary?
    let powerlog: PowerlogSummary?
}

struct BatteryTelemetry: Codable {
    let available: Bool
    let error: String?
    let lowPowerMode: Bool?
    let alwaysOnDisplay: Bool?
    let thermalPressureLevel: Int?
    let thermalPressure: String?

    let percent: Int?
    let voltageMV: Int?
    let bootVoltageMV: Int?
    let instantAmperageMA: Int?
    let averageAmperageMA: Int?
    let powerWatts: Double?
    let temperatureC: Double?
    let cycleCount: Int?
    let designCapacityMAh: Int?
    let nominalCapacityMAh: Int?
    let rawMaxCapacityMAh: Int?
    let rawCurrentCapacityMAh: Int?
    let nominalHealthPercent: Double?
    let rawHealthPercent: Double?
    let isCharging: Bool?
    let externalConnected: Bool?
    let fullyCharged: Bool?
    let atCriticalLevel: Bool?

    let cellVoltagesMV: [Int]?
    let weightedRa: Int?
    let qmaxMAh: Int?
    let serial: String?
    let chemID: String?
    let adapter: AdapterTelemetry?
    let lifetime: BatteryLifetime?

    var thermalDisplayDE: String {
        switch (thermalPressure ?? "nominal").lowercased() {
        case "nominal":  return "Normal"
        case "moderate": return "Erhöht"
        case "heavy":    return "Hoch"
        case "trapping", "critical": return "Kritisch"
        case "sleeping": return "Drosselung"
        default:         return thermalPressure ?? "Unbekannt"
        }
    }

    var thermalColor: Color {
        switch (thermalPressure ?? "nominal").lowercased() {
        case "nominal":  return .green
        case "moderate": return .yellow
        case "heavy":    return .orange
        default:         return .red
        }
    }
}

struct AdapterTelemetry: Codable {
    let watts: Int?
    let currentMA: Int?
    let voltageMV: Int?
    let name: String?
    let description: String?
    let isWireless: Bool?
}

struct BatteryLifetime: Codable {
    let maxTempC: Double?
    let minTempC: Double?
    let avgTempC: Double?
    let totalOperatingHours: Int?
    let maxChargeCurrentMA: Int?
    let maxDischargeCurrentMA: Int?
    let maxPackVoltageMV: Int?
    let minPackVoltageMV: Int?
}

struct ProcessSummary: Codable {
    let totalProcesses: Int
    let sampleDurationMs: Double
    let totalCpuPercent: Double
    let totalWakeupsPerSec: Double
    let totalEnergyMw: Double
    let highWakeupProcesses: Int
    let rusageDeniedCount: Int
    let runningAsRoot: Bool
}

struct ProcessTelemetry: Codable, Identifiable {
    let pid: Int
    let ppid: Int
    let uid: Int
    let name: String
    let path: String
    let bundleId: String
    let category: String
    let cpuPercent: Double
    let userCpuPercent: Double
    let systemCpuPercent: Double
    let bgCpuPercent: Double
    let wakeupsPerSec: Double
    let idleWakeupsPerSec: Double
    let interruptWakeupsPerSec: Double
    let energyMw: Double
    let diskReadKBPerSec: Double
    let diskWriteKBPerSec: Double
    let physFootprintMB: Double
    let totalCpuSec: Double
    let processStartEpoch: Double?
    let rusageAvailable: Bool?
    let uptimeSec: Double
    let drainScore: Double
    let injectedTweaks: [String]

    var id: Int { pid }

    var categoryLabelDE: String {
        switch category {
        case "springboard": return "SpringBoard"
        case "jailbreak":   return "Jailbreak"
        case "app":         return "App"
        default:            return "Daemon"
        }
    }

    var categoryColor: Color {
        switch category {
        case "springboard": return .purple
        case "jailbreak":   return .orange
        case "app":         return .blue
        default:            return .gray
        }
    }

    var isProtectedFromKill: Bool {
        if pid <= 1 { return true }
        let protectedNames: Set<String> = [
            "kernel_task", "launchd", "springboard", "backboardd", "runningboardd",
            "windowserver", "securityd", "powerd", "usereventagent", "fseventsd",
            "notifyd", "cfprefsd", "configd", "watchdogd", "thermalmonitord",
            "trustd", "amfid", "batterypulse", "battmon"
        ]
        return protectedNames.contains(name.lowercased())
    }
}

struct TweakMatchedProcess: Codable, Identifiable {
    let pid: Int
    let name: String
    let cpuPercent: Double
    let wakeupsPerSec: Double
    let drainScore: Double

    var id: Int { pid }
}

struct TweakInfo: Codable, Identifiable {
    let name: String
    let fileName: String
    let enabled: Bool
    let isProtected: Bool?
    let scope: String
    let impactLevel: String
    let sizeKB: Double
    let targetBundles: [String]
    let targetExecutables: [String]
    let matchedProcessCount: Int
    let maxProcessDrainScore: Double
    let combinedCpuPercent: Double
    let combinedWakeupsPerSec: Double
    let matchedProcesses: [TweakMatchedProcess]

    var id: String { name }

    var scopeLabelDE: String {
        switch scope {
        case "global_system":     return "System-weit"
        case "global_uikit":      return "Global UIKit"
        case "daemon":            return "System-Daemon"
        case "springboard":       return "SpringBoard"
        case "springboard_multi": return "SpringBoard +"
        case "app_specific":      return "App-spezifisch"
        default:                  return "Ungefiltert"
        }
    }

    var impactColor: Color {
        switch impactLevel {
        case "high":   return .red
        case "medium": return .orange
        case "low":    return .green
        default:       return .gray
        }
    }

    var impactLabelDE: String {
        switch impactLevel {
        case "high":   return "Hoch"
        case "medium": return "Mittel"
        case "low":    return "Gering"
        default:       return "Inaktiv"
        }
    }
}

struct TweakChangeRecord: Codable, Identifiable {
    let key: String
    let name: String
    let originalFileName: String
    let currentFileName: String
    let originalEnabled: Bool
    let currentEnabled: Bool
    let updatedAt: Double

    var id: String { key }
}

struct LaunchDaemonInfo: Codable, Identifiable {
    let label: String
    let fileName: String
    let program: String
    let execName: String
    let enabled: Bool
    let runAtLoad: Bool
    let keepAlive: Bool
    let running: Bool
    let pid: Int
    let cpuPercent: Double
    let systemCpuPercent: Double
    let totalCpuSec: Double
    let uptimeSec: Double
    let physFootprintMB: Double

    var id: String { fileName }
}

struct TweakActionResponse: Codable {
    let ok: Bool
    let error: String?
    let changed: Bool?
    let name: String?
    let fileName: String?
    let enabled: Bool?
    let respringRequired: Bool?
    let managedChangesCount: Int?
    let restoredCount: Int?
    let remainingCount: Int?
    let failed: [String]?
    let method: String?
    let count: Int?
    let pid: Int?
    let signal: String?
    let cleared: Bool?
    let label: String?
    let plistPath: String?
    let launchctlAvailable: Bool?
    let loaded: Bool?
    let running: Bool?
    let paused: Bool?
    let changes: [TweakChangeRecord]?
}

struct CrashReport: Codable {
    let totalCrashes24h: Int
    let jetsamEvents24h: Int
    let crashLoopProcesses: Int
    let entries: [CrashEntry]
}

struct CrashEntry: Codable, Identifiable {
    let processName: String
    let count24h: Int
    let count1h: Int
    let isJetsam: Bool
    let isCrashLoop: Bool
    let latestTimestamp: Double
    let latestFile: String
    let exceptionType: String?
    let terminationReason: String?
    let suspectTweaks: [String]?
    let topFrames: [String]?

    var id: String { processName }
}

struct StandbySummary: Codable {
    let sessionCount: Int
    let validSessionCount: Int?
    let totalStandbyMinutes: Double
    let avgStandbyMA: Double
    let avgPercentPerHour: Double
    let avgStandbyMALpm: Double?
    let avgStandbyMANormal: Double?
    let overnightSessionCount: Int?
    let overnightTotalMinutes: Double?
    let overnightAvgMA: Double?
    let overnightAvgPercentPerHour: Double?
    let shortStandbySessionCount: Int?
    let shortStandbyAvgMA: Double?
    let sessions: [StandbySession]
}

struct StandbySession: Codable, Identifiable {
    let startTimestamp: Double
    let endTimestamp: Double
    let durationSec: Double
    let startPercent: Int
    let endPercent: Int
    let deltaPercent: Int
    let deltaMAh: Double
    let avgStandbyMA: Double
    let percentPerHour: Double
    let startTempC: Double
    let endTempC: Double
    let standbyLpmUsed: Bool
    let quality: String?

    var id: Double { startTimestamp }
}

struct PowerlogDaySummary: Codable, Identifiable {
    let daysAgo: Int
    let totalEnergy: Double
    let topSubsystem: String
    let topSubsystemPercent: Double
    let topConsumer: String
    let topConsumerPercent: Double

    var id: Int { daysAgo }

    var dayLabelDE: String {
        switch daysAgo {
        case 0: return "Letzte 24h"
        case 1: return "Vor 1 Tag"
        default: return "Vor \(daysAgo) Tagen"
        }
    }
}

struct PowerlogSummary: Codable {
    let available: Bool
    let error: String?
    let path: String?
    let totalEnergy24h: Double?
    let spanDays: Double?
    let subsystems: [PowerlogSubsystem]?
    let topNodes: [PowerlogNode]?
    let dailyTrend7d: [PowerlogDaySummary]?
    let topNodes7d: [PowerlogNode]?
    let batteryCurve24h: [PowerlogBatteryPoint]?
}

struct PowerlogSubsystem: Codable, Identifiable {
    let name: String
    let energy: Double
    let percent: Double

    var id: String { name }
}

struct PowerlogNode: Codable, Identifiable {
    let name: String
    let energy: Double
    let percent: Double

    var id: String { name }
}

struct PowerlogBatteryPoint: Codable, Identifiable {
    let hoursAgo: Double
    let level: Double
    let charging: Bool

    var id: Double { hoursAgo }
}

struct LiveHistoryPoint: Identifiable {
    let id = UUID()
    let date: Date
    let currentMA: Int
    let watts: Double
    let tempC: Double
}

struct DiagnosticFinding: Identifiable {
    enum Severity {
        case critical, warning, info, ok

        var color: Color {
            switch self {
            case .critical: return .red
            case .warning:  return .orange
            case .info:     return .cyan
            case .ok:       return .green
            }
        }

        var icon: String {
            switch self {
            case .critical: return "exclamationmark.octagon.fill"
            case .warning:  return "exclamationmark.triangle.fill"
            case .info:     return "info.circle.fill"
            case .ok:       return "checkmark.seal.fill"
            }
        }
    }

    let id = UUID()
    let severity: Severity
    let title: String
    let detail: String
}
