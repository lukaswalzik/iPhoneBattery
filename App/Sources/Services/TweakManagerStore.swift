import Foundation
import SwiftUI

@MainActor
final class TweakManagerStore: ObservableObject {
    @Published private(set) var managedChanges: [TweakChangeRecord] = []
    @Published private(set) var respringPending: Bool = false
    @Published private(set) var isBusy: Bool = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    func loadManagedChanges() async {
        let result: Result<TweakActionResponse, Error> = await Task.detached(priority: .utility) {
            do {
                let raw = try BPRootRunner.fetchManagedTweakChanges()
                let decoded = try Self.decodeResponse(raw)
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }.value

        if case .success(let resp) = result, resp.ok {
            managedChanges = resp.changes ?? []
        }
    }

    func toggle(tweak: TweakInfo, enable: Bool, telemetry: TelemetryStore) async {
        guard !isBusy else { return }
        if !enable && (tweak.isProtected == true) {
            errorMessage = "\(tweak.name) ist eine geschützte System-/Jailbreak-Komponente."
            return
        }

        isBusy = true
        errorMessage = nil
        statusMessage = nil

        let fileName = tweak.fileName
        let result: Result<TweakActionResponse, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let raw = try BPRootRunner.toggleTweakFileName(fileName, enable: enable)
                let decoded = try Self.decodeResponse(raw)
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }.value

        isBusy = false

        switch result {
        case .success(let resp):
            if resp.ok {
                if let list = resp.changes {
                    managedChanges = list
                } else {
                    await loadManagedChanges()
                }
                if resp.respringRequired == true {
                    respringPending = true
                }
                let actionLabel = enable ? "aktiviert" : "deaktiviert"
                statusMessage = "\(tweak.name) \(actionLabel). Respring anwenden, damit die Änderung aktiv wird."
                await telemetry.refreshNow(forcePowerlog: false)
            } else {
                errorMessage = resp.error ?? "Tweak konnte nicht umgeschaltet werden."
            }
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }

    func restoreAll(telemetry: TelemetryStore) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = nil

        let result: Result<TweakActionResponse, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let raw = try BPRootRunner.restoreManagedTweaks()
                let decoded = try Self.decodeResponse(raw)
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }.value

        isBusy = false

        switch result {
        case .success(let resp):
            if let list = resp.changes {
                managedChanges = list
            } else {
                await loadManagedChanges()
            }
            let restored = resp.restoredCount ?? 0
            if resp.respringRequired == true || restored > 0 {
                respringPending = true
            }
            if resp.ok {
                statusMessage = restored > 0
                    ? "\(restored) Tweak(s) in den Originalzustand zurückgesetzt. Respring anwenden."
                    : "Alle Tweaks befinden sich bereits im Originalzustand."
            } else {
                let failDetail = (resp.failed ?? []).joined(separator: "; ")
                errorMessage = resp.error ?? (failDetail.isEmpty ? "Wiederherstellung teilweise fehlgeschlagen." : failDetail)
            }
            await telemetry.refreshNow(forcePowerlog: false)
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }

    func triggerRespring() async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = "SpringBoard wird neu geladen…"

        let result: Result<TweakActionResponse, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let raw = try BPRootRunner.triggerRespring()
                let decoded = try Self.decodeResponse(raw)
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }.value

        isBusy = false

        switch result {
        case .success(let resp):
            if resp.ok {
                respringPending = false
                statusMessage = "Respring ausgelöst (\(resp.method ?? "sbreload"))."
            } else {
                errorMessage = resp.error ?? "Respring fehlgeschlagen."
            }
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }

    @discardableResult
    func terminateProcess(pid: Int, name: String, telemetry: TelemetryStore) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        errorMessage = nil
        statusMessage = nil

        let targetPid = Int32(pid)
        let result: Result<TweakActionResponse, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let raw = try BPRootRunner.terminateProcess(withPID: targetPid)
                let decoded = try Self.decodeResponse(raw)
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }.value

        isBusy = false

        switch result {
        case .success(let resp):
            if resp.ok {
                statusMessage = "\(resp.name ?? name) (PID \(pid)) wurde beendet (\(resp.signal ?? "SIGKILL"))."
                await telemetry.refreshNow(forcePowerlog: false)
                return true
            } else {
                errorMessage = resp.error ?? "Prozess konnte nicht beendet werden."
                return false
            }
        case .failure(let err):
            errorMessage = err.localizedDescription
            return false
        }
    }

    func clearStandbyHistory(telemetry: TelemetryStore) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = nil

        let result: Result<TweakActionResponse, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let raw = try BPRootRunner.clearStandbyLog()
                let decoded = try Self.decodeResponse(raw)
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }.value

        isBusy = false

        switch result {
        case .success(let resp):
            if resp.ok {
                statusMessage = "Standby-Verlauf wurde geleert. Neue Phasen werden ab sofort frisch erfasst."
                await telemetry.refreshNow(forcePowerlog: false)
            } else {
                errorMessage = resp.error ?? "Standby-Verlauf konnte nicht geleert werden."
            }
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }

    private nonisolated static func decodeResponse(_ raw: Data) throws -> TweakActionResponse {
        let jsonData: Data
        if let braceIdx = raw.firstIndex(of: UInt8(ascii: "{")) {
            jsonData = raw.subdata(in: braceIdx..<raw.endIndex)
        } else {
            jsonData = raw
        }
        return try JSONDecoder().decode(TweakActionResponse.self, from: jsonData)
    }
}
