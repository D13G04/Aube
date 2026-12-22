import SwiftUI
import UIKit

enum AppError: LocalizedError {
    case busy, homeUnavailable, noHub, notInForeground

    var errorDescription: String? {
        switch self {
        case .busy: "Aube termine déjà une opération."
        case .homeUnavailable: "Aube n’a pas accès à Maison."
        case .noHub: "Aucun concentrateur (HomePod ou Apple TV) dans ce domicile : le réveil ne pourrait pas se déclencher."
        case .notInForeground: "Aube doit être ouverte à l’écran pour modifier le réveil."
        }
    }
}

@Observable
final class AppModel {
    static let shared = AppModel()

    enum Activity: Equatable {
        case programming(Double), stopping, testing(level: Int)
    }

    let home: any HomeBackend
    let programmer: WakeProgrammer
    private(set) var activity: Activity?
    var message: String?

    /// Réglages affichés ; ils ne changent le réveil qu'après « Programmer ».
    var draft: WakeSettings {
        didSet { if draft != oldValue { saveDraft() } }
    }

    private static let draftKey = "reglages"
    @ObservationIgnored private var testTask: Task<Void, Never>?
    @ObservationIgnored private var didPrepare = false

    private init() {
        var storage: RegistryStorage = FileRegistryStorage()
        var backend: (any HomeBackend)?
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            let demo = DemoHome()
            demo.delay = .milliseconds(15)
            backend = demo
            storage = FileRegistryStorage(url: .temporaryDirectory.appending(path: "\(UUID()).json"))
        }
        #endif
        let home = backend ?? HomeKitService()
        self.home = home
        do {
            programmer = try WakeProgrammer(store: home, storage: storage)
        } catch {
            // Registre illisible : on le garde de côté et on repart de zéro, sans rien supprimer de Maison.
            try? (storage as? FileRegistryStorage)?.setAsideCorruptFile()
            programmer = WakeProgrammer(empty: home, storage: storage)
        }
        let saved = UserDefaults.standard.data(forKey: Self.draftKey)
        draft = saved.flatMap { try? JSONDecoder().decode(WakeSettings.self, from: $0) } ?? WakeSettings()
        #if DEBUG
        if home is DemoHome {
            draft = WakeSettings()
            draft.homeID = home.homes.first?.id
            draft.lampIDs = Set(home.lamps(home: draft.homeID!).prefix(1).map(\.id))
        }
        #endif
    }

    // MARK: État

    var active: Generation? { programmer.registry.active }
    var isBusy: Bool { activity != nil }

    var hasUnsavedChanges: Bool {
        guard let active else { return false }
        return !draft.programsSameWake(as: active.settings) || draft.source != active.settings.source
    }

    /// Raison qui empêche de programmer, ou `nil`.
    var blocker: String? {
        if draft.lampIDs.isEmpty { return ProgrammingError.noLamps.errorDescription }
        if draft.weekdays.isEmpty { return ProgrammingError.noDays.errorDescription }
        if draft.alarmTime == nil { return ProgrammingError.noTime.errorDescription }
        return nil
    }

    var homeLamps: [Lamp] { draft.homeID.map { home.lamps(home: $0) } ?? [] }
    var hub: HubState { draft.homeID.map { home.hub(home: $0) } ?? .missing }

    var hasOrphans: Bool {
        guard let id = draft.homeID, !isBusy else { return false }
        return programmer.orphans(home: id) != nil
    }

    /// Une lampe retirée de Maison n'apparaît plus dans la liste : impossible de la décocher.
    private func forgetMissingLamps() {
        let known = Set(homeLamps.map(\.id))
        if !known.isEmpty, !draft.lampIDs.isSubset(of: known) { draft.lampIDs.formIntersection(known) }
    }

    private func saveDraft() {
        #if DEBUG
        if home is DemoHome { return }
        #endif
        UserDefaults.standard.set(try? JSONEncoder().encode(draft), forKey: Self.draftKey)
    }

    // MARK: Actions

    /// Dès que Maison est prête : choisit un domicile et termine ce qui a été interrompu.
    func prepare() async {
        guard home.access == .ready, !didPrepare, !isBusy else { return }
        if draft.homeID == nil || !home.homes.contains(where: { $0.id == draft.homeID }) {
            if let first = home.homes.first {
                draft.homeID = first.id
                draft.lampIDs = []
            }
        }
        forgetMissingLamps()
        guard !programmer.registry.all.isEmpty else { didPrepare = true; return }
        activity = .programming(0)
        defer { activity = nil }
        do {
            try await inBackgroundTask { try await self.programmer.recover() }
            didPrepare = true
        } catch {
            message = error.localizedDescription
        }
    }

    func program() async {
        forgetMissingLamps()
        guard blocker == nil else { message = blocker; return }
        do { try await program(draft) } catch { message = error.localizedDescription }
    }

    private func program(_ settings: WakeSettings) async throws {
        guard !isBusy else { throw AppError.busy }
        guard home.access == .ready else { throw AppError.homeUnavailable }
        guard let homeID = settings.homeID, home.hub(home: homeID) != .missing else { throw AppError.noHub }
        activity = .programming(0)
        defer { activity = nil }
        try await inBackgroundTask {
            try await self.programmer.program(settings) { self.activity = .programming($0) }
        }
    }

    func stop() async {
        guard !isBusy else { return }
        activity = .stopping
        defer { activity = nil }
        do { try await inBackgroundTask { try await self.programmer.stop() } } catch { message = error.localizedDescription }
    }

    func removeOrphans() async {
        guard !isBusy, let id = draft.homeID else { return }
        activity = .stopping
        defer { activity = nil }
        do { try await programmer.removeOrphans(home: id) } catch { message = error.localizedDescription }
    }

    func startTest() {
        guard !isBusy, let homeID = draft.homeID, !draft.lampIDs.isEmpty else { return }
        let steps = RampPlanner.steps(durationMinutes: draft.durationMinutes, finalBrightness: draft.finalBrightness)
        let lampIDs = draft.lampIDs
        activity = .testing(level: 0)
        testTask = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                activity = nil
            }
            do {
                try await inBackgroundTask {
                    let outcome = try await RampTester(lamps: self.home).run(steps: steps, lampIDs: lampIDs, home: homeID) {
                        self.activity = .testing(level: steps[$0].level)
                    }
                    if outcome == .lampTurnedOff { self.message = "Lampe éteinte : la montée s’est arrêtée, comme elle le fera au réveil." }
                }
            } catch {
                message = "L’essai a échoué : \(error.localizedDescription)"
            }
        }
    }

    func cancelTest() { testTask?.cancel() }

    // MARK: Routine Sommeil

    /// Heure transmise par Raccourcis. Renvoie la phrase à afficher.
    func receiveSleepTime(_ time: ClockTime) async throws -> String {
        draft.sleepTime = time
        guard let active, active.settings.source == .sleep else {
            return "Heure \(time.text) reçue. Le réveil Aube n’utilise pas la routine Sommeil pour l’instant."
        }
        // On part du réveil en service, pas des réglages en cours d'édition.
        var settings = active.settings
        settings.sleepTime = time
        if settings.programsSameWake(as: active.settings) { return "Le réveil est déjà réglé pour \(time.text)." }
        try await waitUntilUsable()
        try await program(settings)
        return "Réveil lumineux réglé pour \(time.text)."
    }

    /// HomeKit refuse les écritures tant que l'app n'est pas au premier plan.
    private func waitUntilUsable() async throws {
        for _ in 0..<60 {
            if UIApplication.shared.applicationState == .active, home.access == .ready, !isBusy {
                await prepare()
                return
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        if UIApplication.shared.applicationState != .active { throw AppError.notInForeground }
        throw isBusy ? AppError.busy : AppError.homeUnavailable
    }

    /// Demande à iOS quelques secondes si l'app quitte l'écran au milieu d'une opération.
    private func inBackgroundTask(_ work: () async throws -> Void) async throws {
        let id = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(id) }
        try await work()
    }
}
