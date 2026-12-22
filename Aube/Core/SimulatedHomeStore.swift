#if DEBUG
import Foundation
import Observation

/// Faux Maison en mémoire, pour les tests et le mode démonstration (`-demo`).
@Observable
class SimulatedHomeStore: HomeStore {
    struct Failure: LocalizedError { var errorDescription: String? { "Panne simulée" } }

    let homeID: UUID
    private(set) var content = HomeInventory()
    private(set) var specs: [UUID: TriggerSpec] = [:]
    private(set) var writes: [UUID: (lamps: Set<UUID>, level: Int, turnOn: Bool)] = [:]
    private(set) var callCount = 0
    /// Numéros d'appel (à partir de 1) qui échouent.
    @ObservationIgnored var failsAt: (Int) -> Bool = { _ in false }
    /// Appelé après chaque opération réussie, pour vérifier les invariants.
    @ObservationIgnored var afterEachCall: () -> Void = {}
    var delay: Duration?

    init(homeID: UUID = UUID()) { self.homeID = homeID }

    func addForeign(name: String) {
        let scene = UUID(), trigger = UUID()
        content.scenes[scene] = .init(name: name, actionCount: 1)
        content.triggers[trigger] = .init(name: name, isEnabled: true, sceneIDs: [scene])
    }

    func corruptScenes() { for id in content.scenes.keys { content.scenes[id]?.actionCount = 0 } }

    private func call<T>(_ body: () -> T) async throws -> T {
        if let delay { try? await Task.sleep(for: delay) }
        callCount += 1
        if failsAt(callCount) { throw Failure() }
        let result = body()
        afterEachCall()
        return result
    }

    func inventory(home: UUID) -> HomeInventory? { home == homeID ? content : nil }

    func addScene(named name: String, home: UUID) async throws -> UUID {
        try await call { let id = UUID(); content.scenes[id] = .init(name: name, actionCount: 0); return id }
    }
    func fillScene(_ scene: UUID, lamps: Set<UUID>, level: Int, turnOn: Bool, home: UUID) async throws {
        try await call {
            content.scenes[scene]?.actionCount = lamps.count * (turnOn ? 2 : 1)
            writes[scene] = (lamps, level, turnOn)
        }
    }
    func addTrigger(_ spec: TriggerSpec, home: UUID) async throws -> UUID {
        try await call {
            let id = UUID()
            content.triggers[id] = .init(name: spec.name, isEnabled: false, sceneIDs: [])
            specs[id] = spec
            return id
        }
    }
    func link(trigger: UUID, to scene: UUID, home: UUID) async throws {
        try await call { content.triggers[trigger]?.sceneIDs.append(scene) }
    }
    func setEnabled(_ enabled: Bool, trigger: UUID, home: UUID) async throws {
        try await call { content.triggers[trigger]?.isEnabled = enabled }
    }
    func removeTrigger(_ id: UUID, home: UUID) async throws {
        try await call { content.triggers[id] = nil }
    }
    func removeScene(_ id: UUID, home: UUID) async throws {
        try await call { content.scenes[id] = nil }
    }
}
/// Domicile fictif complet pour `-demo`. D'autres arguments montrent un état précis :
/// `acces-refuse`, `sans-domicile`, `concentrateur-absent`, `concentrateur-deconnecte`,
/// `lampe-injoignable`, `panne`, et ceux d'`AppModel.showDemoState()`.
final class DemoHome: SimulatedHomeStore, HomeBackend, ProbeStore {
    static func has(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    let access: HomeAccess = has("acces-refuse") ? .denied : .ready

    /// Heure du faux concentrateur, et panne observée sur le vrai : toute condition bloque l'automatisation.
    @ObservationIgnored var clock: () -> Date = { .now }
    @ObservationIgnored var blocksEveryCondition = false
    @ObservationIgnored private var probes: [(probe: Probe, date: Date, lamp: UUID, level: Int)] = []

    func addProbe(_ probe: Probe, named name: String, at date: Date, lamp: UUID, allLamps: Set<UUID>, level: Int, home: UUID) async throws -> String {
        _ = try await addScene(named: name, home: home)
        probes.append((probe, date, lamp, level))
        return "démonstration"
    }
    func technicalDetails(lamps: Set<UUID>, home: UUID) -> String { "démonstration" }

    private func fireDueProbes() {
        let due = probes.filter { $0.date <= clock() }
        probes.removeAll { $0.date <= clock() }
        for item in due where item.probe.shouldRun && (item.probe.isControl || !blocksEveryCondition) {
            states[item.lamp] = LampState(isOn: true, brightness: item.level)
        }
    }

    private let list = [("Lampe de chevet", "Chambre"), ("Plafonnier", "Chambre"), ("Lampadaire", "Salon")]
        .map { Lamp(id: UUID(), name: $0.0, room: $0.1, isReachable: $0.0 != "Lampe de chevet" || !has("lampe-injoignable")) }
    private var states: [UUID: LampState] = [:]

    var homes: [HomeInfo] { Self.has("sans-domicile") ? [] : [HomeInfo(id: homeID, name: "Maison de démonstration")] }
    func lamps(home: UUID) -> [Lamp] { list }
    func hub(home: UUID) -> HubState {
        Self.has("concentrateur-absent") ? .missing : Self.has("concentrateur-deconnecte") ? .disconnected : .connected
    }
    func read(lamp: UUID, home: UUID) async throws -> LampState {
        fireDueProbes()
        return states[lamp] ?? LampState(isOn: false, brightness: 100)
    }
    func setBrightness(_ value: Int, lamp: UUID, home: UUID) async throws {
        states[lamp, default: LampState(isOn: false, brightness: 100)].brightness = value
    }
    func setPower(_ on: Bool, lamp: UUID, home: UUID) async throws {
        states[lamp, default: LampState(isOn: false, brightness: 100)].isOn = on
    }
}
#endif
