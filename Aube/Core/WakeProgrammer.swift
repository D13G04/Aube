import Foundation
import Observation

enum ProgrammingError: LocalizedError, Equatable {
    case noTime, noDays, noLamps, allLampsWait, homeNotFound, verificationFailed
    /// Maison ne répond plus au milieu du remplacement : les deux réveils peuvent coexister.
    case swapInterrupted(String)
    /// Maison ne répond plus pendant un changement de jours : les paliers n'ont plus tous les mêmes.
    case daysInterrupted(String)
    /// L'arrêt a échoué et le réveil n'est plus complet.
    case previousWakeDamaged(String)

    var errorDescription: String? {
        switch self {
        case .noTime: "Récupère d’abord l’heure de ton réveil."
        case .noDays: "Choisis au moins un jour."
        case .noLamps: "Choisis au moins une lampe."
        case .allLampsWait: "Toutes les lampes attendent le jour, réglé après l’heure du réveil."
        case .homeNotFound: "Ce domicile est introuvable dans Maison."
        case .verificationFailed: "Maison n’a pas enregistré tous les paliers."
        case .previousWakeDamaged(let reason):
            "Le réveil n’a pas pu être arrêté et n’est plus complet. Réessaie. (\(reason))"
        case .daysInterrupted(let reason):
            "Maison ne répond plus au milieu du changement. Le réveil peut être incomplet certains jours : rouvre Aube pour terminer. (\(reason))"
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
        guard let plan = RampPlanner.plan(for: settings) else { throw ProgrammingError.noTime }
        guard !settings.programmedWeekdays.isEmpty else { throw ProgrammingError.noDays }
        guard !settings.lampIDs.isEmpty else { throw ProgrammingError.noLamps }
        guard !plan.isEmpty else { throw ProgrammingError.allLampsWait }
        guard let home = settings.homeID, store.inventory(home: home) != nil else { throw ProgrammingError.homeNotFound }

        try await recover()
        if try await changeDaysOnly(to: settings, plan: plan, progress: progress) { return }

        // Compte chaque opération, y compris la suppression de l'ancien réveil : sans elle, la barre resterait figée à la fin.
        let keptScenes = reusableScenes(for: plan, home: home)
        let creation = plan.map { (keptScenes == nil ? 1 + $0.lampIDs.count : 0) + 3 * $0.triggers.count }.reduce(0, +)
        let removal = registry.active.map { 2 * $0.triggerIDs.count + (keptScenes == nil ? $0.sceneIDs.count : 0) } ?? 0
        let total = Double(creation + removal)
        var done = 0
        func advance(_ operations: Int = 1) {
            done += operations
            progress(min(Double(done) / total, 1))
        }

        let code = Generation.newCode()
        registry.pending = Generation(
            code: code, homeID: home, settings: settings,
            // Une automatisation porte le nom de sa scène ; la seconde d'une même scène prend un nom de plus, à la suite.
            names: (0..<max(plan.count, plan.map(\.triggers.count).reduce(0, +))).map { Generation.name(code: code, index: $0) },
            sceneIDs: keptScenes ?? []
        )
        do {
            try save()
            try await build(plan, home: home, advance: advance)
            try verify(plan, home: home)
            for id in registry.pending?.triggerIDs ?? [] {
                try await store.setEnabled(true, trigger: id, home: home)
                advance()
            }
        } catch {
            await discardPending()
            throw error
        }

        // Le nouveau réveil fonctionne ; l'ancien ne s'arrête que maintenant.
        do {
            if let old = registry.active { try await disable(old) { advance() } }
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
        await emptyTrash { advance() }
        progress(1)
    }

    /// Une scène ne contient ni heure ni jours : si lampes et paliers sont les mêmes, le nouveau réveil garde celles
    /// de l'ancien. `nil` : les créer, notamment si l'une d'elles a disparu ou n'est plus complète.
    private func reusableScenes(for plan: [PlannedScene], home: UUID) -> [UUID]? {
        guard let active = registry.active, active.homeID == home, active.sceneIDs.count == plan.count,
              let current = RampPlanner.plan(for: active.settings), current.count == plan.count,
              zip(current, plan).allSatisfy({ $0.lampIDs == $1.lampIDs && $0.level == $1.level && $0.turnOn == $1.turnOn }),
              let inventory = store.inventory(home: home),
              zip(active.sceneIDs, plan).allSatisfy({ inventory.scenes[$0]?.actionCount == $1.actionCount })
        else { return nil }
        return active.sceneIDs
    }

    /// Quand seuls les jours changent (réveil Sommeil désactivé ou remis), les modifie sur place : une opération
    /// par palier au lieu d'une centaine, assez court pour l'arrière-plan. `false` : passer par le remplacement complet.
    private func changeDaysOnly(
        to settings: WakeSettings, plan: [PlannedScene], progress: (Double) -> Void
    ) async throws -> Bool {
        let triggers = plan.flatMap(\.triggers)
        guard let active = registry.active, activeIsHealthy, active.triggerIDs.count == triggers.count,
              active.homeID == settings.homeID, let current = RampPlanner.plan(for: active.settings),
              withoutDays(current) == withoutDays(plan)
        else { return false }
        do {
            registry.changingDays = true
            try save()
            var done = 0
            try await applyDays(triggers, to: active) {
                done += 1
                progress(Double(done) / Double(triggers.count))
            }
            guard let inventory = store.inventory(home: active.homeID),
                  zip(active.triggerIDs, triggers).allSatisfy({ inventory.triggers[$0]?.weekdays == $1.weekdays })
            else { throw ProgrammingError.verificationFailed }
            var next = registry
            next.active?.settings = settings
            next.changingDays = nil
            try storage.save(next)
            registry = next
            progress(1)
            return true
        } catch {
            // Les anciens jours d'abord ; le remplacement complet prend ensuite le relais.
            do { try await restoreDays() } catch { throw ProgrammingError.daysInterrupted(error.localizedDescription) }
            return false
        }
    }

    private func withoutDays(_ plan: [PlannedScene]) -> [PlannedScene] {
        plan.map { scene in
            var scene = scene
            for index in scene.triggers.indices { scene.triggers[index].weekdays = [] }
            return scene
        }
    }

    /// Remet à tous les paliers les jours du réveil enregistré.
    private func restoreDays() async throws {
        guard registry.changingDays == true else { return }
        if let active = registry.active, let plan = RampPlanner.plan(for: active.settings) {
            try await applyDays(plan.flatMap(\.triggers), to: active)
        }
        registry.changingDays = nil
        try save()
    }

    /// Ne touche qu'aux paliers dont les jours diffèrent. Tous sont essayés, même après un échec.
    private func applyDays(_ triggers: [TriggerSpec], to generation: Generation, onEach: () -> Void = {}) async throws {
        guard let inventory = store.inventory(home: generation.homeID) else { throw ProgrammingError.homeNotFound }
        var failure: Error?
        for (id, spec) in zip(generation.triggerIDs, triggers) {
            guard let trigger = inventory.triggers[id], trigger.weekdays != spec.weekdays else { continue }
            do { try await store.setWeekdays(spec.weekdays, trigger: id, home: generation.homeID); onEach() } catch { failure = error }
        }
        if let failure { throw failure }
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
        try await restoreDays()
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

    private func build(_ plan: [PlannedScene], home: UUID, advance: (Int) -> Void) async throws {
        guard let names = registry.pending?.names, let keptScenes = registry.pending?.sceneIDs else { return }
        var nextFreeName = plan.count
        for (index, planned) in plan.enumerated() {
            let scene: UUID
            if keptScenes.isEmpty {
                scene = try await store.addScene(named: names[index], home: home)
                registry.pending?.sceneIDs.append(scene)
                try save()
                advance(1)
                try await store.fillScene(scene, lamps: planned.lampIDs, level: planned.level, turnOn: planned.turnOn, home: home)
                advance(planned.lampIDs.count)
            } else {
                scene = keptScenes[index]
            }
            for (position, var spec) in planned.triggers.enumerated() {
                if position == 0 { spec.name = names[index] } else { spec.name = names[nextFreeName]; nextFreeName += 1 }
                let trigger = try await store.addTrigger(spec, home: home)
                registry.pending?.triggerIDs.append(trigger)
                try save()
                advance(1)
                try await store.link(trigger: trigger, to: scene, home: home)
                advance(1)
            }
        }
    }

    private func verify(_ plan: [PlannedScene], home: UUID) throws {
        guard let pending = registry.pending, let inventory = store.inventory(home: home),
              pending.sceneIDs.count == plan.count, pending.triggerIDs.count == plan.map(\.triggers.count).reduce(0, +)
        else { throw ProgrammingError.verificationFailed }
        var triggerIDs = pending.triggerIDs[...]
        for (scene, planned) in zip(pending.sceneIDs, plan) {
            guard inventory.scenes[scene]?.actionCount == planned.actionCount,
                  triggerIDs.prefix(planned.triggers.count).allSatisfy({ inventory.triggers[$0]?.sceneIDs == [scene] })
            else { throw ProgrammingError.verificationFailed }
            triggerIDs.removeFirst(planned.triggers.count)
        }
    }

    private func disable(_ generation: Generation, onEach: () -> Void = {}) async throws {
        guard let inventory = store.inventory(home: generation.homeID) else { return }
        for id in generation.triggerIDs where inventory.triggers[id]?.isEnabled == true {
            try await store.setEnabled(false, trigger: id, home: generation.homeID)
            onEach()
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
    private func emptyTrash(onEach: () -> Void = {}) async {
        for generation in registry.trash {
            do {
                try await delete(generation, onEach: onEach)
                registry.trash.removeAll { $0.code == generation.code }
                try? save()
            } catch { continue }
        }
    }

    /// Ne supprime jamais une scène partagée avec le réveil en service ou en préparation.
    /// Désactive tout avant de supprimer, pour qu'un échec ne laisse pas un réveil fantôme.
    private func delete(_ generation: Generation, onEach: () -> Void = {}) async throws {
        let home = generation.homeID
        guard let inventory = store.inventory(home: home) else { return }
        let names = Set(generation.names)
        let triggers = inventory.triggers.filter { generation.triggerIDs.contains($0.key) || names.contains($0.value.name) }
        let inUse = Set([registry.active, registry.pending].compactMap { $0 }.flatMap(\.sceneIDs))
        let scenes = inventory.scenes.filter { !inUse.contains($0.key) }.filter { generation.sceneIDs.contains($0.key) || names.contains($0.value.name) }
        var failure: Error?
        for (id, trigger) in triggers where trigger.isEnabled {
            do { try await store.setEnabled(false, trigger: id, home: home) } catch { failure = error }
        }
        for id in triggers.keys {
            do { try await store.removeTrigger(id, home: home); onEach() } catch { failure = error }
        }
        for id in scenes.keys {
            do { try await store.removeScene(id, home: home); onEach() } catch { failure = error }
        }
        if let failure { throw failure }
    }
}
