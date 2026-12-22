import Foundation

/// Une forme de condition à essayer sur le concentrateur.
enum Probe: String, CaseIterable {
    // Témoins d'abord : sans eux, le reste ne se lit pas.
    case offControl, onControl
    case offCurrent, onCurrent, offSingle, onSingle, offInteger, onInteger, offNotOn, onBrightness, offMustNotRun, onMustNotRun
    // Conditions portant sur toutes les lampes choisies, comme le vrai réveil.
    case offAllLamps, onAllLamps

    /// État de la lampe avant le déclenchement.
    var startsOn: Bool { rawValue.hasPrefix("on") }
    var usesAllLamps: Bool { self == .offAllLamps || self == .onAllLamps }
    var isControl: Bool { self == .offControl || self == .onControl }
    /// Les témoins négatifs doivent rester bloqués : sinon la condition n'est pas évaluée.
    var shouldRun: Bool { self != .offMustNotRun && self != .onMustNotRun }

    var label: String {
        let condition = switch self {
        case .offControl, .onControl: "sans condition"
        case .offCurrent, .onCurrent: "condition d’Aube, une lampe"
        case .offAllLamps, .onAllLamps: "condition d’Aube, toutes les lampes"
        case .offSingle, .onSingle: "condition simple"
        case .offInteger: "valeur 0"
        case .onInteger: "valeur 1"
        case .offNotOn: "différent d’allumée"
        case .onBrightness: "luminosité seule"
        case .offMustNotRun, .onMustNotRun: "état contraire (doit donner NON)"
        }
        return (startsOn ? "Allumée, " : "Éteinte, ") + condition
    }
}

protocol ProbeStore: HomeStore {
    /// Crée une automatisation activée qui met `lamp` à `level` si la condition est remplie.
    /// Renvoie la structure de la condition telle que HomeKit l'a enregistrée.
    func addProbe(_ probe: Probe, named name: String, at date: Date, lamp: UUID, allLamps: Set<UUID>, level: Int, home: UUID) async throws -> String
    /// Lecture seule, sans aucun nom.
    func technicalDetails(lamps: Set<UUID>, home: UUID) -> String
}

/// Programme de courtes automatisations, regarde lesquelles changent vraiment une lampe, puis efface tout.
/// Ne pas revenir à `lastExecutionDate` : il est resté vide pour toutes les scènes, même sans condition.
final class HubDiagnostic {
    static let startLevel = 10, targetLevel = 40
    private static let slotLength: TimeInterval = 120
    /// Un déclenchement peut avoir du retard ; il reste ensuite 50 s pour préparer le créneau suivant.
    private static let readDelay: TimeInterval = 70

    private let store: any ProbeStore
    private let lamps: LampController
    private let programmer: WakeProgrammer
    private let now: () -> Date
    private let sleep: (Duration) async throws -> Void
    private var lines: [String] = []

    /// Contient aussi les résultats partiels après une interruption.
    var report: String { lines.joined(separator: "\n") }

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

    /// Un créneau par minute de déclenchement ; dans un créneau, chaque essai a sa propre lampe.
    static func slots(lampCount: Int) -> [[Probe]] {
        guard lampCount > 0 else { return [] }
        let single = Probe.allCases.filter { !$0.usesAllLamps }
        let slots = stride(from: 0, to: single.count, by: lampCount).map { Array(single[$0..<min($0 + lampCount, single.count)]) }
        return lampCount == 1 ? slots : slots + [[.offAllLamps], [.onAllLamps]]
    }

    static func minutes(lampCount: Int) -> Int { slots(lampCount: lampCount).count * 2 + 4 }

    func run(lampIDs: Set<UUID>, home: UUID, onProgress: (String) -> Void) async throws -> String {
        var initial: [UUID: LampState] = [:]
        for id in lampIDs { initial[id] = try await lamps.read(lamp: id, home: home) }
        do {
            try await measure(lampIDs: lampIDs, home: home, onProgress: onProgress)
            lines += ["", store.technicalDetails(lamps: lampIDs, home: home)]
        } catch {
            await finish(initial, home: home)
            throw error
        }
        await finish(initial, home: home)
        return report
    }

    private func measure(lampIDs: Set<UUID>, home: UUID, onProgress: (String) -> Void) async throws {
        let ordered = lampIDs.sorted { $0.uuidString < $1.uuidString }
        let slots = Self.slots(lampCount: ordered.count)
        lines = ["Diagnostic Aube v2, \(ordered.count) lampe(s)"]
        onProgress("Création des automatisations…")
        let names = try programmer.reserveTemporary(count: slots.joined().count, home: home)
        let first = Date(timeIntervalSinceReferenceDate: ((now().timeIntervalSinceReferenceDate + 180) / 60).rounded(.up) * 60)
        var forms: [String] = [], index = 0
        for (number, slot) in slots.enumerated() {
            let fire = first.addingTimeInterval(Double(number) * Self.slotLength)
            for (probe, lamp) in zip(slot, ordered) {
                let form = try await store.addProbe(
                    probe, named: names[index], at: fire, lamp: lamp, allLamps: lampIDs, level: Self.targetLevel, home: home)
                forms.append("\(probe.label) : \(form)")
                index += 1
            }
        }
        lines += ["Avance : \(Int(first.timeIntervalSince(now()))) s", "", "La lampe a changé ?"]

        for (number, slot) in slots.enumerated() {
            let fire = first.addingTimeInterval(Double(number) * Self.slotLength)
            let on = Set(zip(slot, ordered).filter { $0.0.startsOn }.map(\.1))
            for id in ordered { await prepare(id, on: slot[0].usesAllLamps ? slot[0].startsOn : on.contains(id), home: home) }
            var before: [UUID: LampState] = [:]
            for id in ordered { before[id] = try? await lamps.read(lamp: id, home: home) }
            let time = fire.formatted(date: .omitted, time: .shortened)
            onProgress("Essai \(number + 1) sur \(slots.count), déclenchement à \(time)")
            try await sleep(.seconds(max(0, fire.timeIntervalSince(now()) + Self.readDelay)))
            for (probe, id) in zip(slot, ordered) {
                let after = try? await lamps.read(lamp: id, home: home)
                lines.append("\(verdict(probe, before: before[id], after: after))  \(probe.label) [\(text(before[id])) → \(text(after))]")
            }
        }
        lines += ["", "Conditions enregistrées"] + forms
    }

    private func verdict(_ probe: Probe, before: LampState?, after: LampState?) -> String {
        // Un état de départ faux rendrait le résultat trompeur.
        guard let before, let after, before.isOn == probe.startsOn,
              !before.isOn || abs(before.brightness - Self.startLevel) <= 3 else { return "???" }
        return after.isOn && abs(after.brightness - Self.targetLevel) <= 3 ? "OUI" : "NON"
    }

    private func text(_ state: LampState?) -> String {
        state.map { $0.isOn ? "\($0.brightness) %" : "éteinte" } ?? "illisible"
    }

    private func prepare(_ id: UUID, on: Bool, home: UUID) async {
        // Écrire la luminosité allume ces lampes : l'état marche/arrêt vient en dernier.
        try? await lamps.setBrightness(Self.startLevel, lamp: id, home: home)
        try? await lamps.setPower(on, lamp: id, home: home)
    }

    private func finish(_ initial: [UUID: LampState], home: UUID) async {
        await programmer.removeTemporary()
        for (id, state) in initial {
            try? await lamps.setBrightness(state.brightness, lamp: id, home: home)
            try? await lamps.setPower(state.isOn, lamp: id, home: home)
        }
    }
}
