import Foundation

enum PairingCodeFailure: Error, Equatable {
    case unavailable, updateRequired

    var message: String {
        switch self {
        case .unavailable: return "Pairing info unavailable"
        case .updateRequired: return "Update the companion (meterkat install)"
        }
    }
}

/// One visible session. Starting a new run resets the expiration and retry counts.
@MainActor
struct PairingCodeLifecycle<Code> {
    enum Event {
        case received(Code)
        case expired(exhausted: Bool)
        case failed(PairingCodeFailure, stopped: Bool)
    }

    var fetch: () async -> Result<Code, PairingCodeFailure>
    var now: () -> ContinuousClock.Instant
    var sleep: (ContinuousClock.Instant) async throws -> Void
    var publish: (Event) -> Void

    func run() async {
        var expired = 0
        var failures = 0
        while !Task.isCancelled {
            let requestedAt = now()
            let result = await fetch()
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let code):
                let deadline = requestedAt.advanced(by: .seconds(300))
                failures = 0
                publish(.received(code))
                do { try await sleep(deadline) } catch { return }
                guard !Task.isCancelled else { return }
                expired += 1
                let exhausted = expired >= 3
                publish(.expired(exhausted: exhausted))
                if exhausted { return }
            case .failure(let error):
                failures += 1
                let stopped = error == .updateRequired || failures >= 3
                publish(.failed(error, stopped: stopped))
                if stopped { return }
                let delay = failures == 1 ? 5 : 10
                do { try await sleep(now().advanced(by: .seconds(delay))) } catch { return }
            }
        }
    }
}
