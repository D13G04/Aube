import Foundation

struct LampState: Equatable {
    var isOn: Bool
    var brightness: Int
}

protocol LampController: AnyObject {
    func read(lamp: UUID, home: UUID) async throws -> LampState
    func setBrightness(_ value: Int, lamp: UUID, home: UUID) async throws
    func setPower(_ on: Bool, lamp: UUID, home: UUID) async throws
}

/// Joue la montée en accéléré, directement depuis l'iPhone, puis remet les lampes comme avant.
/// Montre le rendu ; ne passe pas par le concentrateur.
final class RampTester {
    enum Outcome { case finished, lampTurnedOff, cancelled }

    private let lamps: LampController
    private let sleep: (Duration) async -> Void

    init(lamps: LampController, sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.lamps = lamps
        self.sleep = sleep
    }

    func run(
        steps: [RampStep], lampIDs: Set<UUID>, home: UUID, total: Duration = .seconds(60),
        onStep: (Int) -> Void = { _ in }
    ) async throws -> Outcome {
        guard let last = steps.last, last.offset > 0 else { return .finished }
        // Tout lire avant d'écrire : sans l'état initial, on ne saurait pas revenir en arrière.
        var initial: [UUID: LampState] = [:]
        for id in lampIDs { initial[id] = try await lamps.read(lamp: id, home: home) }

        var turnedOff: Set<UUID> = []
        var outcome = Outcome.finished
        do {
            for (index, step) in steps.enumerated() {
                if Task.isCancelled { outcome = .cancelled; break }
                if index > 0 {
                    for id in lampIDs where try await !lamps.read(lamp: id, home: home).isOn { turnedOff.insert(id) }
                    if !turnedOff.isEmpty { outcome = .lampTurnedOff; break }
                }
                for id in lampIDs {
                    try await lamps.setBrightness(step.level, lamp: id, home: home)
                    if index == 0 { try await lamps.setPower(true, lamp: id, home: home) }
                }
                onStep(index)
                let gap = index + 1 < steps.count ? steps[index + 1].offset - step.offset : 1
                await sleep(total * gap / last.offset)
            }
        } catch {
            try? await restore(initial, except: [], home: home)
            throw error
        }
        try await restore(initial, except: turnedOff, home: home)
        return outcome
    }

    private func restore(_ initial: [UUID: LampState], except: Set<UUID>, home: UUID) async throws {
        var failure: Error?
        for (id, state) in initial where !except.contains(id) {
            do {
                try await lamps.setBrightness(state.brightness, lamp: id, home: home)
                try await lamps.setPower(state.isOn, lamp: id, home: home)
            } catch { failure = error }
        }
        if let failure { throw failure }
    }
}
