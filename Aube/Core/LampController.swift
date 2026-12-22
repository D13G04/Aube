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

extension LampController {
    /// Remet les lampes comme avant ; tente chacune même si l'une échoue.
    func restore(_ initial: [UUID: LampState], except: Set<UUID>, home: UUID) async throws {
        var failure: Error?
        for (id, state) in initial where !except.contains(id) {
            do {
                try await setBrightness(state.brightness, lamp: id, home: home)
                try await setPower(state.isOn, lamp: id, home: home)
            } catch { failure = error }
        }
        if let failure { throw failure }
    }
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
            try? await lamps.restore(initial, except: [], home: home)
            throw error
        }
        try await lamps.restore(initial, except: turnedOff, home: home)
        return outcome
    }
}

/// Montre la lumière finale et suit le curseur en direct, puis remet les lampes comme avant.
final class LightPreview {
    private static let poll = Duration.milliseconds(250)
    /// Les lampes ne doivent pas rester à fond si l'on oublie l'aperçu.
    private static let idleLimit = 240 // une minute sans toucher au curseur
    private static let readEvery = 8 // deux secondes

    private let lamps: LampController
    private let sleep: (Duration) async -> Void

    init(lamps: LampController, sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.lamps = lamps
        self.sleep = sleep
    }

    func run(lampIDs: Set<UUID>, home: UUID, level: () -> Int) async throws {
        var initial: [UUID: LampState] = [:]
        for id in lampIDs { initial[id] = try await lamps.read(lamp: id, home: home) }
        var turnedOff: Set<UUID> = []
        do {
            var shown = level()
            for id in lampIDs {
                try await lamps.setBrightness(shown, lamp: id, home: home)
                try await lamps.setPower(true, lamp: id, home: home)
            }
            var idle = 0
            while !Task.isCancelled, idle < Self.idleLimit, turnedOff.isEmpty {
                await sleep(Self.poll)
                idle += 1
                // Lire avant d'écrire : régler la luminosité rallumerait une lampe éteinte à la main.
                let wanted = level()
                if wanted != shown || idle % Self.readEvery == 0 { turnedOff = try await lampsOff(lampIDs, home: home) }
                guard wanted != shown, turnedOff.isEmpty, !Task.isCancelled else { continue }
                for id in lampIDs { try await lamps.setBrightness(wanted, lamp: id, home: home) }
                shown = wanted
                idle = 0
            }
            if turnedOff.isEmpty { turnedOff = try await lampsOff(lampIDs, home: home) }
        } catch {
            try? await lamps.restore(initial, except: [], home: home)
            throw error
        }
        try await lamps.restore(initial, except: turnedOff, home: home)
    }

    private func lampsOff(_ ids: Set<UUID>, home: UUID) async throws -> Set<UUID> {
        var off: Set<UUID> = []
        for id in ids where try await !lamps.read(lamp: id, home: home).isOn { off.insert(id) }
        return off
    }
}
