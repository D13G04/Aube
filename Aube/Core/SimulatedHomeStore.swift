#if DEBUG
import Foundation

/// Faux Maison en mémoire, pour les tests et le mode démonstration (`-demo`).
final class SimulatedHomeStore: HomeStore {
    struct Failure: LocalizedError { var errorDescription: String? { "Panne simulée" } }

    let homeID: UUID
    private(set) var content = HomeInventory()
    private(set) var specs: [UUID: TriggerSpec] = [:]
    private(set) var writes: [UUID: (lamps: Set<UUID>, level: Int, turnOn: Bool)] = [:]
    private(set) var callCount = 0
    /// Numéros d'appel (à partir de 1) qui échouent.
    var failsAt: (Int) -> Bool = { _ in false }
    /// Appelé après chaque opération réussie, pour vérifier les invariants.
    var afterEachCall: () -> Void = {}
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
#endif
