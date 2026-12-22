import Foundation
import Observation

enum ProgrammingError: LocalizedError, Equatable {
    case noTime, noDays, noLamps, homeNotFound, verificationFailed
    /// Maison ne répond plus au milieu du remplacement : les deux réveils peuvent coexister.
    case swapInterrupted(String)
    /// L'arrêt a échoué et le réveil n'est plus complet.
    case previousWakeDamaged(String)

    var errorDescription: String? {
        switch self {
        case .noTime: "La routine Sommeil n’a pas encore transmis d’heure."
        case .noDays: "Choisis au moins un jour."
        case .noLamps: "Choisis au moins une lampe."
        case .homeNotFound: "Ce domicile est introuvable dans Maison."
        case .verificationFailed: "Maison n’a pas enregistré tous les paliers."
        case .previousWakeDamaged(let reason):
            "Le réveil n’a pas pu être arrêté et n’est plus complet. Réessaie. (\(reason))"
        case .swapInterrupted(let reason):
            "Maison ne répond plus au milieu du remplacement. Les lampes peuvent s’allumer aux deux heures : rouvre Aube pour terminer. (\(reason))"
        }
    }
}

/// Remplace un réveil par un autre sans jamais laisser l'utilisateur sans réveil :
/// créer désactivé → vérifier → activer → désactiver l'ancien → supprimer l'ancien.
@Observable
final class WakeProgrammer {
    private let store: HomeStore
    private let storage: RegistryStorage
    private(set) var registry: Registry

    init(store: HomeStore, storage: RegistryStorage) throws {
        self.store = store
        self.storage = storage
        registry = try storage.load()
    }

    init(empty store: HomeStore, storage: RegistryStorage) {
        self.store = store
        self.storage = storage
        registry = Registry()
    }

    // MARK: Programmer

    func program(_ settings: WakeSettings, progress: (Double) -> Void = { _ in }) async throws {
        guard let steps = RampPlanner.schedule(for: settings) else { throw ProgrammingError.noTime }
        guard !settings.programmedWeekdays.isEmpty else { throw ProgrammingError.noDays }
        guard !settings.lampIDs.isEmpty else { throw ProgrammingError.noLamps }
        guard let home = settings.homeID, store.inventory(home: home) != nil else { throw ProgrammingError.homeNotFound }

        try await recover()

        let code = Generation.newCode()
        registry.pending = Generation(
            code: code, homeID: home, settings: settings,
            names: steps.indices.map { Generation.name(code: code, index: $0) }
        )
        do {
            try save()
            try await build(steps, home: home, progress: progress)
            try verify(steps, home: home)
            for (index, id) in (registry.pending?.triggerIDs ?? []).enumerated() {
                try await store.setEnabled(true, trigger: id, home: home)
                progress(0.8 + 0.15 * Double(index + 1) / Double(steps.count))
            }
        } catch {
            await discardPending()
            throw error
        }

        // Le nouveau réveil fonctionne ; l'ancien ne s'arrête que maintenant.
        do {
            if let old = registry.active { try await disable(old) }
            var next = registry
            if let old = next.active { next.trash.append(old) }
            next.active = next.pending
            next.pending = nil
            try storage.save(next)
            registry = next
        } catch {
            // Ordre voulu : l'ancien est rétabli avant de retirer le nouveau.
            // S'il ne peut pas l'être, le nouveau (complet) reste en service et `pending`
            // reste enregistré : `recover()` terminera au prochain lancement.
            if let restoreFailure = await enableActive() {
                throw ProgrammingError.swapInterrupted(restoreFailure.localizedDescription)
            }
            await discardPending()
            throw error
        }
        await emptyTrash()
        progress(1)
    }

    /// Arrête le réveil. Si un palier refuse de s'arrêter, le réveil entier reste en service.
    func stop() async throws {
        try await recover()
        guard let old = registry.active else { return }
        do {
            try await disable(old)
            var next = registry
            next.active = nil
            next.trash.append(old)
            try storage.save(next)
            registry = next
        } catch {
            if let restoreFailure = await enableActive() {
                throw ProgrammingError.previousWakeDamaged(restoreFailure.localizedDescription)
            }
            throw error
        }
        await emptyTrash()
    }

    /// À appeler au lancement : termine ou annule ce qu'une interruption a laissé.
    func recover() async throws {
        if registry.pending != nil {
            // L'ancien réveil a pu être partiellement désactivé juste avant l'interruption.
            if let failure = await enableActive() { throw failure }
            await discardPending()
        }
        await emptyTrash()
    }

    /// Le réveil en service est-il complet et activé dans Maison ?
    var activeIsHealthy: Bool {
        guard let active = registry.active else { return true }
        guard let inventory = store.inventory(home: active.homeID) else { return false }
        return active.triggerIDs.allSatisfy { inventory.triggers[$0]?.isEnabled == true }
            && active.sceneIDs.allSatisfy { inventory.scenes[$0] != nil }
    }

    // MARK: Éléments temporaires

    /// Inscrit des noms à supprimer avant de créer les éléments : même interrompu, rien ne reste dans Maison.
    func reserveTemporary(count: Int, home: UUID) throws -> [String] {
        let code = Generation.newCode()
        let names = (0..<count).map { Generation.name(code: code, index: $0) }
        registry.trash.append(Generation(code: code, homeID: home, settings: WakeSettings(), names: names))
        try save()
        return names
    }

    func removeTemporary() async { await emptyTrash() }

    // MARK: Éléments d'une installation précédente

    /// Éléments nommés par Aube mais absents du registre, par exemple après une réinstallation.
    func orphans(home: UUID) -> Generation? {
        guard let inventory = store.inventory(home: home) else { return nil }
        let scenes = Set(registry.all.flatMap(\.sceneIDs)), triggers = Set(registry.all.flatMap(\.triggerIDs))
        let names = Set(registry.all.flatMap(\.names))
        func unknown(_ name: String) -> Bool { Generation.isAubeName(name) && !names.contains(name) }
        let found = Generation(
            code: "", homeID: home, settings: WakeSettings(), names: [],
            sceneIDs: inventory.scenes.filter { unknown($0.value.name) && !scenes.contains($0.key) }.map(\.key),
            triggerIDs: inventory.triggers.filter { unknown($0.value.name) && !triggers.contains($0.key) }.map(\.key)
        )
        return found.sceneIDs.isEmpty && found.triggerIDs.isEmpty ? nil : found
    }

    /// Uniquement après confirmation explicite de l'utilisateur.
    func removeOrphans(home: UUID) async throws {
        guard let found = orphans(home: home) else { return }
        try await delete(found)
    }

    // MARK: Étapes internes

    private func save() throws { try storage.save(registry) }

    private func build(_ steps: [ScheduledStep], home: UUID, progress: (Double) -> Void) async throws {
        guard let plan = registry.pending else { return }
        for (index, step) in steps.enumerated() {
            let name = plan.names[index]
            let scene = try await store.addScene(named: name, home: home)
            registry.pending?.sceneIDs.append(scene)
            try save()
            try await store.fillScene(scene, lamps: plan.settings.lampIDs, level: step.level, turnOn: step.isFirst, home: home)
            let trigger = try await store.addTrigger(TriggerSpec(
                name: name, time: step.time, weekdays: step.weekdays, lampIDs: plan.settings.lampIDs,
                condition: step.isFirst ? .allOff : .allOnAtMost(step.level)
            ), home: home)
            registry.pending?.triggerIDs.append(trigger)
            try save()
            try await store.link(trigger: trigger, to: scene, home: home)
            progress(0.8 * Double(index + 1) / Double(steps.count))
        }
    }

    private func verify(_ steps: [ScheduledStep], home: UUID) throws {
        guard let plan = registry.pending, let inventory = store.inventory(home: home),
              plan.sceneIDs.count == steps.count, plan.triggerIDs.count == steps.count
        else { throw ProgrammingError.verificationFailed }
        for (index, step) in steps.enumerated() {
            let expected = plan.settings.lampIDs.count * (step.isFirst ? 2 : 1)
            guard inventory.scenes[plan.sceneIDs[index]]?.actionCount == expected,
                  inventory.triggers[plan.triggerIDs[index]]?.sceneIDs == [plan.sceneIDs[index]]
            else { throw ProgrammingError.verificationFailed }
        }
    }

    private func disable(_ generation: Generation) async throws {
        guard let inventory = store.inventory(home: generation.homeID) else { return }
        for id in generation.triggerIDs where inventory.triggers[id]?.isEnabled == true {
            try await store.setEnabled(false, trigger: id, home: generation.homeID)
        }
    }

    private func enableActive() async -> Error? {
        guard let active = registry.active, let inventory = store.inventory(home: active.homeID) else { return nil }
        var failure: Error?
        for id in active.triggerIDs where inventory.triggers[id]?.isEnabled == false {
            do { try await store.setEnabled(true, trigger: id, home: active.homeID) } catch { failure = error }
        }
        return failure
    }

    private func discardPending() async {
        guard let pending = registry.pending else { return }
        registry.pending = nil
        registry.trash.append(pending)
        try? save()
        await emptyTrash()
    }

    /// Ce qui résiste reste dans la corbeille pour le prochain essai.
    private func emptyTrash() async {
        for generation in registry.trash {
            do {
                try await delete(generation)
                registry.trash.removeAll { $0.code == generation.code }
                try? save()
            } catch { continue }
        }
    }

    /// Désactive tout avant de supprimer, pour qu'un échec ne laisse pas un réveil fantôme.
    private func delete(_ generation: Generation) async throws {
        let home = generation.homeID
        guard let inventory = store.inventory(home: home) else { return }
        let names = Set(generation.names)
        let triggers = inventory.triggers.filter { generation.triggerIDs.contains($0.key) || names.contains($0.value.name) }
        let scenes = inventory.scenes.filter { generation.sceneIDs.contains($0.key) || names.contains($0.value.name) }
        var failure: Error?
        for (id, trigger) in triggers where trigger.isEnabled {
            do { try await store.setEnabled(false, trigger: id, home: home) } catch { failure = error }
        }
        for id in triggers.keys {
            do { try await store.removeTrigger(id, home: home) } catch { failure = error }
        }
        for id in scenes.keys {
            do { try await store.removeScene(id, home: home) } catch { failure = error }
        }
        if let failure { throw failure }
    }
}
