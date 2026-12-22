import SwiftUI
import UIKit

enum AppError: LocalizedError {
    case busy, homeUnavailable, noHub, notInForeground, onlyDaySkipped

    var errorDescription: String? {
        switch self {
        case .busy: "Aube termine déjà une opération."
        case .homeUnavailable: "Aube n’a pas accès à Maison."
        case .noHub: "Aucun concentrateur (HomePod ou Apple TV) dans ce domicile : le réveil ne pourrait pas se déclencher."
        case .onlyDaySkipped: "Le réveil n’a qu’un seul jour : arrête-le dans Aube pour couper la lumière."
        case .notInForeground: "Aube doit être ouverte à l’écran pour modifier le réveil."
        }
    }
}

@Observable
final class AppModel {
    static let shared = AppModel()

    enum Activity: Equatable {
        case programming(Double), stopping, testing(level: Int), diagnosing(String)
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
        draft = saved.flatMap { try? JSONDecoder().decode(WakeSettings.self, from: $0) }?.mergingLead() ?? WakeSettings()
        #if DEBUG
        if home is DemoHome {
            draft = WakeSettings()
            draft.homeID = home.homes.first?.id
            draft.lampIDs = Set(homeLamps.prefix(1).map(\.id))
            if DemoHome.has("sommeil") { draft.source = .sleep }
        }
        #endif
    }

    // MARK: État

    var active: Generation? { programmer.registry.active }
    var isBusy: Bool { activity != nil }

    func outlook(now: Date) -> WakeOutlook? { active.map { WakeOutlook(active: $0.settings, now: now) } }

    var hasUnsavedChanges: Bool {
        guard let active else { return false }
        return !draft.programsSameWake(as: active.settings) || draft.source != active.settings.source
    }

    /// Raison qui empêche de programmer, ou `nil`.
    var blocker: String? {
        if hub == .missing { return "Aucun concentrateur dans ce domicile." }
        if draft.lampIDs.isEmpty { return ProgrammingError.noLamps.errorDescription }
        if draft.weekdays.isEmpty { return ProgrammingError.noDays.errorDescription }
        if draft.alarmTime == nil { return ProgrammingError.noTime.errorDescription }
        if draft.programmedWeekdays.isEmpty { return "L’alarme du seul jour choisi est désactivée." }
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

    #if DEBUG
    /// États de démonstration : `sommeil`, `programme`, `alarme-activee`, `alarme-desactivee`, `tous-les-jours`, `modifie`.
    func showDemoState() async {
        guard let demo = home as? DemoHome else { return }
        let time = ClockTime(hour: 7, minute: 0)
        if DemoHome.has("alarme-activee") || DemoHome.has("alarme-desactivee") { draft.sleepTime = time; draft.sleepAlarmIsOn = true }
        if DemoHome.has("tous-les-jours") { draft.weekdays = Set(1...7) }
        if DemoHome.has("programme") { await program() }
        if DemoHome.has("alarme-desactivee"), let changed = try? recordSleepAlarm(time, isOn: false) { try? await program(changed) }
        if DemoHome.has("modifie") { draft.durationMinutes = 45 }
        if DemoHome.has("panne") { demo.failsAt = { _ in true } }
    }
    #endif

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
        await recoverInterrupted()
        await restoreSkippedDay()
    }

    private func recoverInterrupted() async {
        activity = .programming(0)
        defer { activity = nil }
        do {
            try await inBackgroundTask { try await self.programmer.recover() }
            didPrepare = true
        } catch {
            message = error.localizedDescription
        }
    }

    /// Remet en service le jour ignoré, une fois son alarme passée.
    func restoreSkippedDay() async {
        draft = draft.clearingExpiredSkip(now: .now)
        guard didPrepare, !isBusy, home.access == .ready, let active else { return }
        let restored = active.settings.clearingExpiredSkip(now: .now)
        guard restored != active.settings else { return }
        do { try await program(restored) } catch { message = error.localizedDescription }
    }

    func program() async {
        draft = draft.clearingExpiredSkip(now: .now)
        forgetMissingLamps()
        guard blocker == nil else { message = blocker; return }
        do {
            try await program(draft)
            message = tooLateText(now: .now)
        } catch { message = failureText(error) }
    }

    /// Le réveil est enregistré, mais son départ est déjà passé : il ne se passerait rien aujourd'hui.
    private func tooLateText(now: Date) -> String? {
        guard let missed = RampPlanner.missedOccurrence(for: draft, at: now) else { return nil }
        let next = RampPlanner.nextOccurrence(for: draft, after: now).map { " Prochaine lumière : \(WakeOutlook.text($0.fullLight, now: now))." } ?? ""
        return "Trop tard pour cette montée : elle devait commencer à \(WakeOutlook.time(missed.start)).\(next)\nPour l’avoir tout de suite, choisis un réveil plus tardif ou fais commencer la lumière plus près du réveil."
    }

    /// Rassure quand le réveil précédent est intact ; ne dit rien quand ce n'est pas certain.
    private func failureText(_ error: Error) -> String {
        let isIntact = active != nil && programmer.registry.pending == nil && programmer.activeIsHealthy
        guard isIntact, !(error is AppError) else { return error.localizedDescription }
        return "\(error.localizedDescription)\nLe réveil précédent reste programmé."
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

    // MARK: Diagnostic du concentrateur

    private(set) var diagnosticReport: String?

    func startDiagnostic() {
        guard !isBusy, let store = home as? any ProbeStore, let homeID = draft.homeID, !draft.lampIDs.isEmpty else { return }
        guard home.hub(home: homeID) == .connected else { message = AppError.noHub.errorDescription; return }
        let lampIDs = draft.lampIDs
        diagnosticReport = nil
        activity = .diagnosing("Préparation…")
        testTask = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                activity = nil
            }
            let diagnostic = HubDiagnostic(store: store, lamps: home, programmer: programmer)
            // Même interrompu, le diagnostic garde ce qu'il a déjà mesuré.
            defer { if !diagnostic.report.isEmpty { diagnosticReport = diagnostic.report } }
            do {
                try await inBackgroundTask {
                    _ = try await diagnostic.run(lampIDs: lampIDs, home: homeID) { self.activity = .diagnosing($0) }
                }
            } catch is CancellationError {
                message = "Diagnostic interrompu. Garde Aube à l’écran jusqu’à la fin."
            } catch {
                message = "Le diagnostic a échoué : \(error.localizedDescription)"
            }
        }
    }

    // MARK: Routine Sommeil

    static let shortcutName = "Aube Sommeil"

    /// Lance le raccourci de l'utilisateur, puis revient dans Aube.
    static var fetchSleepTimeURL: URL {
        var parts = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")!
        parts.queryItems = [URLQueryItem(name: "name", value: shortcutName)]
            + [("x-success", "retour"), ("x-cancel", "erreur"), ("x-error", "erreur")]
                .map { URLQueryItem(name: $0.0, value: "aube://\($0.1)") }
        return parts.url!
    }

    /// Retour de Raccourcis après « Récupérer l'heure ».
    func handleReturn(_ url: URL) {
        guard url.scheme == "aube", url.host() == "erreur" else { return }
        message = "Le raccourci « \(Self.shortcutName) » s’est arrêté. Vérifie dans Horloge que ton réveil est dans le bon état."
    }

    /// Enregistre l'alarme reçue. Renvoie les réglages à programmer, ou `nil` si Maison est déjà à jour.
    func recordSleepAlarm(_ time: ClockTime, isOn: Bool) throws -> WakeSettings? {
        draft = draft.receiving(time, isOn: isOn, now: .now)
        guard let active, active.settings.source == .sleep else { return nil }
        // On part du réveil en service, pas des réglages en cours d'édition.
        let settings = active.settings.receiving(time, isOn: isOn, now: .now)
        if settings.programmedWeekdays.isEmpty { throw AppError.onlyDaySkipped }
        return settings.programsSameWake(as: active.settings) ? nil : settings
    }

    /// À appeler une fois l'app au premier plan.
    func applySleepAlarm(_ settings: WakeSettings) async throws {
        try await waitUntilUsable()
        // L'ouverture de l'app a pu rétablir entre-temps le jour ignoré.
        if let active, settings.programsSameWake(as: active.settings) { return }
        try await program(settings)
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
