import Foundation
import Testing
@testable import Aube

private final class MemoryStorage: RegistryStorage {
    var registry = Registry()
    func load() -> Registry { registry }
    func save(_ registry: Registry) { self.registry = registry }
}

@MainActor
struct WakeProgrammerTests {
    private let store = SimulatedHomeStore()
    private let storage = MemoryStorage()

    private func settings(hour: Int = 7) -> WakeSettings {
        var s = WakeSettings()
        s.homeID = store.homeID
        s.lampIDs = [UUID(), UUID()]
        s.durationMinutes = 5 // 6 paliers
        s.manualTime.hour = hour
        return s
    }

    private func isIntact(_ g: Generation?, in other: SimulatedHomeStore? = nil) -> Bool {
        let store = other ?? store
        guard let g, !g.triggerIDs.isEmpty else { return false }
        return g.triggerIDs.allSatisfy { store.content.triggers[$0]?.isEnabled == true }
            && g.sceneIDs.allSatisfy { (store.content.scenes[$0]?.actionCount ?? 0) > 0 }
    }

    @Test func programsARampWithTheRightConditions() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        let s = settings()
        try await p.program(s)
        #expect(isIntact(p.registry.active) && p.activeIsHealthy)
        let specs = try #require(p.registry.active).triggerIDs.compactMap { store.specs[$0] }
        #expect(specs.count == 6)
        #expect(specs.first?.condition == .allOff)
        #expect(specs.last?.condition == .allOnAtMost(80))
        #expect(specs.last?.time == ClockTime(hour: 7, minute: 0))
        #expect(specs.allSatisfy { $0.lampIDs == s.lampIDs })
        #expect(store.writes.values.filter(\.turnOn).count == 1)
    }

    @Test func replacingRemovesOnlyThePreviousWake() async throws {
        store.addForeign(name: "Départ")
        store.addForeign(name: "Aube du matin")
        let p = try WakeProgrammer(store: store, storage: storage)
        try await p.program(settings())
        try await p.program(settings(hour: 8))
        #expect(store.content.triggers.count == 8 && store.content.scenes.count == 8)
        #expect(store.content.triggers.values.contains { $0.name == "Départ" && $0.isEnabled })
        #expect(p.orphans(home: store.homeID) == nil)
        try await p.stop()
        #expect(Set(store.content.triggers.values.map(\.name)) == ["Départ", "Aube du matin"])
        #expect(p.registry == Registry())
    }

    private func days(_ g: Generation?, in store: SimulatedHomeStore) -> Set<Set<Int>> {
        Set((g?.triggerIDs ?? []).map { store.content.triggers[$0]?.weekdays ?? [] })
    }

    /// Réveil Sommeil désactivé puis remis : seuls les jours changent, une opération par palier.
    @Test func changingDaysKeepsTheSameAutomations() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings()
        try await p.program(s)
        let old = try #require(p.registry.active), base = store.callCount
        s.weekdays = [2, 3]
        try await p.program(s)
        #expect(store.callCount == base + 6)
        #expect(p.registry.active?.triggerIDs == old.triggerIDs && p.registry.active?.settings == s)
        #expect(days(p.registry.active, in: store) == [[2, 3]] && p.activeIsHealthy)
        #expect(storage.registry == p.registry && p.registry.changingDays == nil)
    }

    /// Un seul échec : anciens jours remis, puis remplacement complet. Panne durable : terminé au lancement suivant.
    @Test func failuresWhileChangingDaysNeverLeaveMixedDays() async throws {
        for k in 1...6 {
            for lasting in [false, true] {
                let store = SimulatedHomeStore(), storage = MemoryStorage()
                var s = settings(); s.homeID = store.homeID
                let p = try WakeProgrammer(store: store, storage: storage)
                try await p.program(s)
                let base = store.callCount, before = s.weekdays
                store.failsAt = { lasting ? $0 >= base + k : $0 == base + k }
                s.weekdays = [2, 3]
                var failed = false
                do { try await p.program(s) } catch { failed = true }
                #expect(failed == lasting, "appel \(k)")
                #expect(isIntact(p.registry.active, in: store), "appel \(k)")
                store.failsAt = { _ in false }
                let relaunched = try WakeProgrammer(store: store, storage: storage)
                try await relaunched.recover()
                #expect(days(relaunched.registry.active, in: store) == [lasting ? before : [2, 3]], "appel \(k)")
                #expect(relaunched.registry.changingDays == nil && relaunched.activeIsHealthy, "appel \(k)")
                #expect(store.content.triggers.count == 6 && store.content.scenes.count == 6, "appel \(k)")
            }
        }
    }

    /// Suppression de l'ancien réveil comprise : ni recul, ni palier figé, ni grand saut.
    @Test func progressMovesEvenlyToTheEnd() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        try await p.program(settings())
        var values = [0.0]
        try await p.program(settings(hour: 8)) { values.append($0) }
        #expect(values.last == 1)
        #expect(zip(values, values.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < 0.05 })
    }

    /// Fait échouer tour à tour chacun des appels à Maison.
    @Test func aSingleFailureAnywhereLeavesExactlyOneWorkingWake() async throws {
        var k = 1
        while true {
            let store = SimulatedHomeStore(), storage = MemoryStorage()
            var s = settings(); s.homeID = store.homeID
            let p = try WakeProgrammer(store: store, storage: storage)
            try await p.program(s)
            let old = try #require(p.registry.active)
            let base = store.callCount
            store.failsAt = { $0 == base + k }
            s.manualTime.hour = 8
            var failed = false
            do { try await p.program(s) } catch { failed = true }
            let reached = store.callCount >= base + k
            let active = try #require(p.registry.active)
            #expect((active.code == old.code) == failed, "appel \(k)")
            #expect(active.triggerIDs.allSatisfy { store.content.triggers[$0]?.isEnabled == true }, "appel \(k)")
            #expect(store.content.triggers.values.filter(\.isEnabled).count == active.triggerIDs.count, "appel \(k)")
            // Le lancement suivant finit le ménage.
            store.failsAt = { _ in false }
            try await WakeProgrammer(store: store, storage: storage).recover()
            #expect(store.content.triggers.count == 6 && store.content.scenes.count == 6, "appel \(k)")
            if !reached { break }
            k += 1
        }
        #expect(k > 40)
    }

    /// Maison tombe à l'appel k et ne revient pas : l'ancien réveil ne doit jamais disparaître sans remplaçant.
    @Test func aLastingOutageNeverLosesTheWake() async throws {
        for k in 1...60 {
            let store = SimulatedHomeStore(), storage = MemoryStorage()
            var s = settings(); s.homeID = store.homeID
            let p = try WakeProgrammer(store: store, storage: storage)
            try await p.program(s)
            let base = store.callCount
            store.failsAt = { $0 >= base + k }
            s.manualTime.hour = 8
            try? await p.program(s)
            // Même pendant la panne, un réveil complet reste activé.
            #expect(isIntact(p.registry.active, in: store) || isIntact(p.registry.pending, in: store), "appel \(k)")
            store.failsAt = { _ in false }
            let relaunched = try WakeProgrammer(store: store, storage: storage)
            try await relaunched.recover()
            let active = try #require(relaunched.registry.active)
            #expect(relaunched.activeIsHealthy, "appel \(k)")
            #expect(store.content.triggers.count == active.triggerIDs.count, "appel \(k)")
            #expect(store.content.scenes.count == active.sceneIDs.count, "appel \(k)")
        }
    }

    /// À tout instant, au moins un réveil complet est activé.
    @Test func aCompleteWakeIsEnabledThroughoutTheSwap() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        try await p.program(settings())
        var gaps = 0
        store.afterEachCall = {
            if !isIntact(p.registry.active) && !isIntact(p.registry.pending) { gaps += 1 }
        }
        try await p.program(settings(hour: 8))
        #expect(gaps == 0)
    }

    /// App tuée après n'importe quel appel : on relance à partir du registre écrit à ce moment-là.
    @Test func recoversFromACrashAtAnyPoint() async throws {
        for k in 1...60 {
            let store = SimulatedHomeStore(), storage = MemoryStorage()
            var s = settings(); s.homeID = store.homeID
            let p = try WakeProgrammer(store: store, storage: storage)
            try await p.program(s)
            let base = store.callCount
            var frozen: Registry?
            // À partir de l'appel k, plus rien n'atteint Maison et le registre est figé.
            store.failsAt = { n in
                if n == base + k { frozen = storage.registry }
                return n >= base + k
            }
            s.manualTime.hour = 8
            try? await p.program(s)
            if let frozen { storage.registry = frozen }
            store.failsAt = { _ in false }
            let relaunched = try WakeProgrammer(store: store, storage: storage)
            try await relaunched.recover()
            #expect(relaunched.registry.pending == nil && relaunched.registry.trash.isEmpty)
            #expect(relaunched.activeIsHealthy, "appel \(k)")
            #expect(store.content.triggers.count == 6 && store.content.scenes.count == 6, "appel \(k)")
        }
    }

    @Test func sceneCreatedJustBeforeACrashIsFoundByName() async throws {
        let code = "K7Q2"
        storage.registry.pending = Generation(
            code: code, homeID: store.homeID, settings: settings(), names: [Generation.name(code: code, index: 0)])
        store.addForeign(name: "Aube K7Q2 01")
        store.addForeign(name: "Aube ZZZZ 01")
        let p = try WakeProgrammer(store: store, storage: storage)
        try await p.recover()
        #expect(store.content.scenes.values.map(\.name) == ["Aube ZZZZ 01"])
        // L'autre élément est signalé, jamais supprimé d'office.
        #expect(p.orphans(home: store.homeID)?.triggerIDs.count == 1)
        try await p.removeOrphans(home: store.homeID)
        #expect(store.content.scenes.isEmpty)
    }

    @Test func refusesIncompleteSettingsWithoutTouchingHome() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings(); s.weekdays = []
        await #expect(throws: ProgrammingError.noDays) { try await p.program(s) }
        s = settings(); s.lampIDs = []
        await #expect(throws: ProgrammingError.noLamps) { try await p.program(s) }
        s = settings(); s.source = .sleep
        await #expect(throws: ProgrammingError.noTime) { try await p.program(s) }
        s = settings(); s.homeID = UUID()
        await #expect(throws: ProgrammingError.homeNotFound) { try await p.program(s) }
        #expect(store.callCount == 0)
    }

    @Test func registrySurvivesARoundTripOnDisk() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID())/registre.json")
        let disk = FileRegistryStorage(url: url)
        #expect(try disk.load() == Registry())
        let r = Registry(active: Generation(code: "AAAA", homeID: UUID(), settings: settings(), names: ["x"], sceneIDs: [UUID()]))
        try disk.save(r)
        #expect(try disk.load() == r)
    }
}
