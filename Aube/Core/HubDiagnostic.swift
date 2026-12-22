import Foundation

/// Une forme de condition à essayer sur le concentrateur.
enum Probe: String, CaseIterable {
    // Lampes éteintes
    case offControl, offCurrent, offSingle, offInteger, offNotOn, offMustNotRun
    // Lampes allumées
    case onControl, onCurrent, onSingle, onInteger, onBrightness, onMustNotRun

    var lampsOn: Bool { rawValue.hasPrefix("on") }
    /// Les témoins négatifs doivent rester bloqués : sinon la condition n'est pas évaluée.
    var shouldRun: Bool { self != .offMustNotRun && self != .onMustNotRun }

    var label: String {
        switch self {
        case .offControl, .onControl: "sans condition"
        case .offCurrent, .onCurrent: "condition actuelle d’Aube"
        case .offSingle: "éteinte, une lampe"
        case .onSingle: "allumée, une lampe"
        case .offInteger: "éteinte, valeur 0"
        case .onInteger: "allumée, valeur 1"
        case .offNotOn: "différent d’allumée"
        case .onBrightness: "luminosité seule"
        case .offMustNotRun, .onMustNotRun: "état contraire (doit rester bloquée)"
        }
    }
}

protocol ProbeStore: HomeStore {
    /// Crée une automatisation activée dont la scène redemande l'état actuel des lampes. Renvoie la scène.
    func addProbe(_ probe: Probe, named name: String, at time: ClockTime, weekday: Int, lamps: Set<UUID>, home: UUID) async throws -> UUID
    func hasRun(_ scene: UUID, home: UUID) -> Bool
    func technicalDetails(lamps: Set<UUID>, home: UUID) -> String
}

/// Programme de courtes automatisations, regarde lesquelles le concentrateur exécute, puis efface tout.
final class HubDiagnostic {
    private let store: any ProbeStore
    private let lamps: LampController
    private let programmer: WakeProgrammer
    private let now: () -> Date
    private let sleep: (Duration) async throws -> Void

    init(
        store: any ProbeStore, lamps: LampController, programmer: WakeProgrammer,
        now: @escaping () -> Date = { .now },
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.lamps = lamps
        self.programmer = programmer
        self.now = now
        self.sleep = sleep
    }

    func run(lampIDs: Set<UUID>, home: UUID, onProgress: (String) -> Void) async throws -> String {
        var initial: [UUID: LampState] = [:]
        for id in lampIDs { initial[id] = try await lamps.read(lamp: id, home: home) }
        do {
            var lines = ["Diagnostic Aube, \(lampIDs.count) lampe(s)"]
            lines += try await phase(on: false, title: "Lampes éteintes (1/2)", lampIDs: lampIDs, home: home, onProgress: onProgress)
            lines += try await phase(on: true, title: "Lampes allumées (2/2)", lampIDs: lampIDs, home: home, onProgress: onProgress)
            lines += ["", store.technicalDetails(lamps: lampIDs, home: home)]
            await finish(initial, home: home)
            return lines.joined(separator: "\n")
        } catch {
            await finish(initial, home: home)
            throw error
        }
    }

    private func phase(on: Bool, title: String, lampIDs: Set<UUID>, home: UUID, onProgress: (String) -> Void) async throws -> [String] {
        onProgress("\(title) : création…")
        for id in lampIDs {
            if on { try await lamps.setBrightness(10, lamp: id, home: home) }
            try await lamps.setPower(on, lamp: id, home: home)
        }
        let probes = Probe.allCases.filter { $0.lampsOn == on }
        let names = try programmer.reserveTemporary(count: probes.count, home: home)
        // HomeKit demande au moins une minute d'avance ; on en laisse deux pour la création.
        let fire = Date(timeIntervalSinceReferenceDate: ((now().timeIntervalSinceReferenceDate + 120) / 60).rounded(.up) * 60)
        let parts = Calendar.current.dateComponents([.hour, .minute, .weekday], from: fire)
        let time = ClockTime(hour: parts.hour!, minute: parts.minute!)
        var scenes: [(Probe, UUID)] = []
        for (probe, name) in zip(probes, names) {
            scenes.append((probe, try await store.addProbe(probe, named: name, at: time, weekday: parts.weekday!, lamps: lampIDs, home: home)))
        }
        let margin = fire.timeIntervalSince(now())
        onProgress("\(title) : déclenchement à \(time.text), n’y touche pas")
        // Le déclenchement peut prendre jusqu'à une minute de retard.
        try await sleep(.seconds(max(0, margin) + 75))
        var stateText: [String] = []
        for id in lampIDs {
            let state = try? await lamps.read(lamp: id, home: home)
            stateText.append(state.map { "\($0.isOn ? "allumée" : "éteinte") \($0.brightness) %" } ?? "illisible")
        }
        let results = scenes.map { probe, scene in
            "\(store.hasRun(scene, home: home) ? "OUI" : "NON")  \(probe.label)"
        }
        await programmer.removeTemporary()
        return ["", title, "Exécutée ?"] + results + ["État final : \(stateText.joined(separator: ", ")) ; avance \(Int(margin)) s"]
    }

    private func finish(_ initial: [UUID: LampState], home: UUID) async {
        await programmer.removeTemporary()
        for (id, state) in initial {
            try? await lamps.setBrightness(state.brightness, lamp: id, home: home)
            try? await lamps.setPower(state.isOn, lamp: id, home: home)
        }
    }
}
