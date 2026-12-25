import Foundation
import Testing
@testable import Aube

private final class MemoryStorage: RegistryStorage {
    var registry = Registry()
    func load() -> Registry { registry }
    func save(_ registry: Registry) { self.registry = registry }
}

/// Avec une autre heure, les scènes sont gardées ; avec une autre luminosité, elles sont toutes recréées.
enum Change: CaseIterable {
    case time, brightness

    func apply(to s: inout WakeSettings) {
        switch self {
        case .time: s.manualTime.hour = 8
        case .brightness: s.finalBrightness = 60
        }
    }
}

@MainActor
struct WakeProgrammerTests {
    private let store = SimulatedHomeStore()
    private let storage = MemoryStorage()

    /// Avec `daylight`, une des deux lampes attend le jour : 9 scènes et 11 automatisations au lieu de 6 et 6.
    private func settings(hour: Int = 7, daylight: Bool = false) -> WakeSettings {
        var s = WakeSettings()
        s.homeID = store.homeID
        s.lampIDs = [UUID(), UUID()]
        s.durationMinutes = 5 // 6 paliers
        s.manualTime.hour = hour
        if daylight { s.daylightLampIDs = Set(s.lampIDs.prefix(1)) }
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

    @Test func daylightLampsHaveTheirOwnScenes() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings(daylight: true)
        try await p.program(s)
        let active = try #require(p.registry.active)
        #expect(active.sceneIDs.count == 9 && active.triggerIDs.count == 11 && isIntact(active) && p.activeIsHealthy)
        // Tous les noms sont réservés d'avance et distincts : Maison refuse deux automatisations du même nom.
        let names = store.content.triggers.values.map(\.name)
        #expect(Set(names).count == 11 && Set(names) == Set(active.names) && names.allSatisfy(Generation.isAubeName))
        #expect(store.writes.values.allSatisfy { $0.lamps == s.daylightLamps || $0.lamps == s.anytimeLamps })
        // Le choix d'une lampe décochée ne compte pas ; celui d'une lampe choisie, si.
        let before = s
        s.daylightLampIDs?.insert(UUID())
        #expect(s.programsSameWake(as: before))
        s.daylightLampIDs = nil
        #expect(!s.programsSameWake(as: before))
        try await p.program(s)
        #expect(store.content.scenes.count == 6 && store.content.triggers.count == 6 && p.activeIsHealthy)
    }

    @Test func aChosenTimeAddsOnlyTheStepsItNeeds() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings(daylight: true) // montée de 06:55 à 07:00
        s.daylightStartTime = ClockTime(hour: 6, minute: 58)
        try await p.program(s)
        #expect(store.content.scenes.count == 8 && store.content.triggers.count == 8 && p.activeIsHealthy)
        #expect(store.specs.values.allSatisfy { $0.daylight == nil })
        // Retour au soleil, puis une heure trop tardive : la lampe de jour est laissée de côté.
        s.daylightStartTime = nil
        try await p.program(s)
        #expect(store.content.scenes.count == 9 && store.content.triggers.count == 11 && p.activeIsHealthy)
        s.daylightStartTime = ClockTime(hour: 8, minute: 0)
        try await p.program(s)
        #expect(store.content.scenes.count == 6 && store.content.triggers.count == 6 && p.activeIsHealthy)
        // Une autre heure sans effet est retenue sans toucher à Maison.
        var calls = store.callCount
        s.daylightStartTime = ClockTime(hour: 7, minute: 30)
        try await p.program(s)
        #expect(store.callCount == calls && p.registry.active?.settings == s)
        #expect(try JSONDecoder().decode(Registry.self, from: JSONEncoder().encode(p.registry)) == p.registry)
        // Réveil plus tardif : la lampe de jour revient.
        s.manualTime.hour = 9
        try await p.program(s)
        #expect(store.content.scenes.count == 9 && p.activeIsHealthy)
        // Plus aucune lampe à allumer : refusé, et le réveil en service reste.
        s.manualTime.hour = 7
        s.lampIDs = s.daylightLamps
        calls = store.callCount
        await #expect(throws: ProgrammingError.allLampsWait) { try await p.program(s) }
        #expect(store.callCount == calls && p.activeIsHealthy)
    }

    /// Réveil enregistré par la version précédente : reconnu, et ses jours se changent toujours sur place.
    @Test func aWakeFromThePreviousVersionStaysInService() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings()
        try await p.program(s)
        let json = try JSONEncoder().encode(storage.registry)
        #expect(!String(decoding: json, as: UTF8.self).contains("daylightLampIDs"))
        storage.registry = try JSONDecoder().decode(Registry.self, from: json)
        let relaunched = try WakeProgrammer(store: store, storage: storage)
        try await relaunched.recover()
        #expect(relaunched.activeIsHealthy)
        let base = store.callCount
        s.weekdays = [2, 3]
        try await relaunched.program(s)
        #expect(store.callCount == base + 6 && relaunched.activeIsHealthy)
    }

    @Test(arguments: [false, true]) func anotherTimeKeepsTheSameScenes(daylight: Bool) async throws {
        store.addForeign(name: "Départ")
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings(daylight: daylight)
        try await p.program(s)
        let scenes = Set(store.content.scenes.keys)
        // Plusieurs changements de suite : jamais une scène de plus, même un instant.
        for hour in [8, 9, 7] {
            let old = try #require(p.registry.active)
            var mostScenes = 0
            store.afterEachCall = { mostScenes = max(mostScenes, store.content.scenes.count) }
            s.manualTime.hour = hour
            try await p.program(s)
            let active = try #require(p.registry.active)
            #expect(mostScenes == scenes.count && Set(store.content.scenes.keys) == scenes)
            #expect(active.sceneIDs == old.sceneIDs && Set(active.triggerIDs).isDisjoint(with: old.triggerIDs))
            #expect(active.triggerIDs.count == store.content.triggers.count - 1 && p.activeIsHealthy)
            #expect(active.triggerIDs.compactMap { store.specs[$0]?.time.hour }.max() == hour)
            #expect(p.orphans(home: store.homeID) == nil && p.registry.trash.isEmpty)
            // Chaque automatisation lance la scène de son propre palier.
            let plan = try #require(RampPlanner.plan(for: s))
            let expected = zip(active.sceneIDs, plan).flatMap { scene, planned in planned.triggers.map { _ in [scene] } }
            #expect(active.triggerIDs.map { store.content.triggers[$0]?.sceneIDs } == expected)
        }
        // Une autre luminosité recrée tout et supprime les scènes gardées jusque-là.
        store.afterEachCall = {}
        s.finalBrightness = 60
        try await p.program(s)
        let recreated = try #require(p.registry.active).sceneIDs
        #expect(recreated.allSatisfy { !scenes.contains($0) })
        #expect(store.content.scenes.count == scenes.count && p.orphans(home: store.homeID) == nil)
        s.manualTime.hour = 8
        try await p.program(s)
        // L'arrêt supprime aussi les scènes gardées, et rien d'autre.
        try await p.stop()
        #expect(store.content.scenes.values.map(\.name) == ["Départ"] && store.content.triggers.count == 1)
    }

    /// Scènes déjà gardées une fois, puis panne à l'appel k d'un nouveau changement ou d'un arrêt.
    @Test(arguments: [false, true], [Change.time, .brightness, nil]) func outagesAfterKeepingScenes(daylight: Bool, change: Change?) async throws {
        for k in 1...(daylight ? 90 : 60) {
            for lasting in [false, true] {
                let store = SimulatedHomeStore(), storage = MemoryStorage()
                var s = settings(hour: 9, daylight: daylight); s.homeID = store.homeID
                let p = try WakeProgrammer(store: store, storage: storage)
                try await p.program(s)
                s.manualTime.hour = 7
                try await p.program(s)
                let base = store.callCount
                store.failsAt = { lasting ? $0 >= base + k : $0 == base + k }
                // Un arrêt interrompu par une panne durable peut laisser un réveil incomplet : l'app le signale.
                var damaged = false
                if let change {
                    change.apply(to: &s)
                    try? await p.program(s)
                    #expect(isIntact(p.registry.active, in: store) || isIntact(p.registry.pending, in: store), "appel \(k)")
                } else {
                    do { try await p.stop() } catch ProgrammingError.previousWakeDamaged { damaged = true } catch {}
                }
                store.failsAt = { _ in false }
                let relaunched = try WakeProgrammer(store: store, storage: storage)
                try await relaunched.recover()
                #expect(relaunched.activeIsHealthy != damaged && relaunched.orphans(home: store.homeID) == nil, "appel \(k)")
                #expect((relaunched.registry.active?.sceneIDs ?? []).allSatisfy { store.content.scenes[$0] != nil }, "appel \(k)")
                let expected = relaunched.registry.active?.sceneIDs.count ?? 0
                #expect(store.content.scenes.count == expected, "appel \(k)")
                try await relaunched.stop()
                #expect(store.content.scenes.isEmpty && store.content.triggers.isEmpty, "appel \(k)")
            }
        }
    }

    @Test func incompleteScenesAreNotKept() async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings()
        try await p.program(s)
        let old = try #require(p.registry.active)
        store.corruptScenes()
        s.manualTime.hour = 8
        try await p.program(s)
        let active = try #require(p.registry.active)
        #expect(Set(active.sceneIDs).isDisjoint(with: old.sceneIDs) && isIntact(active))
        #expect(store.content.scenes.count == 6 && store.content.triggers.count == 6)
    }

    private func days(_ g: Generation?, in store: SimulatedHomeStore) -> Set<Set<Int>> {
        Set((g?.triggerIDs ?? []).map { store.content.triggers[$0]?.weekdays ?? [] })
    }

    /// Réveil Sommeil désactivé puis remis : seuls les jours changent, une opération par palier.
    @Test(arguments: [false, true]) func changingDaysKeepsTheSameAutomations(daylight: Bool) async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings(daylight: daylight)
        try await p.program(s)
        let old = try #require(p.registry.active), base = store.callCount
        s.weekdays = [2, 3]
        try await p.program(s)
        #expect(store.callCount == base + (daylight ? 11 : 6))
        #expect(p.registry.active?.triggerIDs == old.triggerIDs && p.registry.active?.settings == s)
        #expect(days(p.registry.active, in: store) == [[2, 3]] && p.activeIsHealthy)
        #expect(storage.registry == p.registry && p.registry.changingDays == nil)
    }

    /// Un seul échec : anciens jours remis, puis remplacement complet. Panne durable : terminé au lancement suivant.
    @Test(arguments: [false, true]) func failuresWhileChangingDaysNeverLeaveMixedDays(daylight: Bool) async throws {
        for k in 1...(daylight ? 11 : 6) {
            for lasting in [false, true] {
                let store = SimulatedHomeStore(), storage = MemoryStorage()
                var s = settings(daylight: daylight); s.homeID = store.homeID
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
                #expect(store.content.triggers.count == (daylight ? 11 : 6) && store.content.scenes.count == (daylight ? 9 : 6), "appel \(k)")
            }
        }
    }

    /// Suppression de l'ancien réveil comprise : ni recul, ni palier figé, ni grand saut.
    @Test(arguments: [false, true], Change.allCases) func progressMovesEvenlyToTheEnd(daylight: Bool, change: Change) async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings(daylight: daylight)
        try await p.program(s)
        change.apply(to: &s)
        var values = [0.0]
        try await p.program(s) { values.append($0) }
        #expect(values.last == 1)
        #expect(zip(values, values.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < 0.05 })
    }

    /// Fait échouer tour à tour chacun des appels à Maison.
    @Test(arguments: [false, true], Change.allCases) func aSingleFailureAnywhereLeavesExactlyOneWorkingWake(daylight: Bool, change: Change) async throws {
        var k = 1
        while true {
            let store = SimulatedHomeStore(), storage = MemoryStorage()
            var s = settings(daylight: daylight); s.homeID = store.homeID
            let p = try WakeProgrammer(store: store, storage: storage)
            try await p.program(s)
            let old = try #require(p.registry.active)
            let base = store.callCount
            store.failsAt = { $0 == base + k }
            change.apply(to: &s)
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
            #expect(store.content.triggers.count == (daylight ? 11 : 6) && store.content.scenes.count == (daylight ? 9 : 6), "appel \(k)")
            if !reached { break }
            k += 1
        }
        #expect(k > (change == .time ? 30 : 40))
    }

    /// Maison tombe à l'appel k et ne revient pas : l'ancien réveil ne doit jamais disparaître sans remplaçant.
    @Test(arguments: [false, true], Change.allCases) func aLastingOutageNeverLosesTheWake(daylight: Bool, change: Change) async throws {
        for k in 1...(daylight ? 90 : 60) {
            let store = SimulatedHomeStore(), storage = MemoryStorage()
            var s = settings(daylight: daylight); s.homeID = store.homeID
            let p = try WakeProgrammer(store: store, storage: storage)
            try await p.program(s)
            let base = store.callCount
            store.failsAt = { $0 >= base + k }
            change.apply(to: &s)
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
    @Test(arguments: [false, true], Change.allCases) func aCompleteWakeIsEnabledThroughoutTheSwap(daylight: Bool, change: Change) async throws {
        let p = try WakeProgrammer(store: store, storage: storage)
        var s = settings(daylight: daylight)
        try await p.program(s)
        change.apply(to: &s)
        var gaps = 0
        store.afterEachCall = {
            if !isIntact(p.registry.active) && !isIntact(p.registry.pending) { gaps += 1 }
        }
        try await p.program(s)
        #expect(gaps == 0)
    }

    /// App tuée après n'importe quel appel : on relance à partir du registre écrit à ce moment-là.
    @Test(arguments: [false, true], Change.allCases) func recoversFromACrashAtAnyPoint(daylight: Bool, change: Change) async throws {
        for k in 1...(daylight ? 90 : 60) {
            let store = SimulatedHomeStore(), storage = MemoryStorage()
            var s = settings(daylight: daylight); s.homeID = store.homeID
            let p = try WakeProgrammer(store: store, storage: storage)
            try await p.program(s)
            let base = store.callCount
            var frozen: Registry?
            // À partir de l'appel k, plus rien n'atteint Maison et le registre est figé.
            store.failsAt = { n in
                if n == base + k { frozen = storage.registry }
                return n >= base + k
            }
            change.apply(to: &s)
            try? await p.program(s)
            if let frozen { storage.registry = frozen }
            store.failsAt = { _ in false }
            let relaunched = try WakeProgrammer(store: store, storage: storage)
            try await relaunched.recover()
            #expect(relaunched.registry.pending == nil && relaunched.registry.trash.isEmpty)
            #expect(relaunched.activeIsHealthy, "appel \(k)")
            #expect(store.content.triggers.count == (daylight ? 11 : 6) && store.content.scenes.count == (daylight ? 9 : 6), "appel \(k)")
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
