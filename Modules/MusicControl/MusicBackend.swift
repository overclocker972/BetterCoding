import Foundation
import AppKit

/// Accès aux lecteurs. Remplaçable dans les tests.
public protocol MusicBackend: Sendable {
    func isRunning(_ source: MusicSource) -> Bool
    func status(of source: MusicSource) async -> MusicStatus
    @discardableResult
    func perform(_ command: MusicCommand, on source: MusicSource) async -> Bool
}

/// Pilote Musique et Spotify par AppleScript, sur une file à part :
/// un lecteur qui ne répond pas ne bloque jamais l'interface.
public final class AppleScriptMusicBackend: MusicBackend {
    private let queue = DispatchQueue(label: "app.bettercoding.music", qos: .utility)

    public init() {}

    public func isRunning(_ source: MusicSource) -> Bool {
        // On ne s'adresse jamais à un lecteur fermé : AppleScript le lancerait.
        !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier).isEmpty
    }

    public func status(of source: MusicSource) async -> MusicStatus {
        guard isRunning(source) else { return .notRunning }
        switch await run(MusicScripts.status(for: source)) {
        case .success(let text): return MusicScripts.parseStatus(text, source: source)
        case .failure(let failure): return failure.status
        }
    }

    @discardableResult
    public func perform(_ command: MusicCommand, on source: MusicSource) async -> Bool {
        guard isRunning(source) else { return false }
        if case .success = await run(MusicScripts.command(command, for: source)) { return true }
        return false
    }

    private struct Failure: Error {
        let code: Int
        let message: String

        var status: MusicStatus {
            switch code {
            case -1743, -1744: .notAuthorized   // refus de l'utilisateur (Confidentialité > Automatisation)
            case -600, -609: .notRunning        // l'app vient de se fermer
            default: .unavailable(message)
            }
        }
    }

    private func run(_ source: String) async -> Result<String, Failure> {
        await withCheckedContinuation { continuation in
            queue.async {
                var info: NSDictionary?
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(returning: .failure(Failure(code: 0, message: "script")))
                    return
                }
                let output = script.executeAndReturnError(&info)
                if let info {
                    let code = (info[NSAppleScript.errorNumber] as? Int) ?? 0
                    let message = (info[NSAppleScript.errorMessage] as? String) ?? ""
                    continuation.resume(returning: .failure(Failure(code: code, message: message)))
                } else {
                    continuation.resume(returning: .success(output.stringValue ?? ""))
                }
            }
        }
    }
}
