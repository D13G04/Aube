import Foundation
import HomeKit

extension HomeKitService: ProbeStore {
    func addProbe(_ probe: Probe, named name: String, at time: ClockTime, weekday: Int, lamps: Set<UUID>, home: UUID) async throws -> UUID {
        let home = try find(home: home)
        let scene = try await home.addActionSet(named: name)
        // Redemander l'état actuel : la scène s'exécute sans rien changer pour les autres essais.
        for id in lamps {
            let power = try find(lamp: id, in: home).power
            try await scene.addAction(HMCharacteristicWriteAction(characteristic: power, targetValue: NSNumber(value: probe.lampsOn)))
        }
        let trigger = HMEventTrigger(
            name: name,
            events: [HMCalendarEvent(fire: DateComponents(hour: time.hour, minute: time.minute))],
            end: nil,
            recurrences: [DateComponents(weekday: weekday)],
            predicate: try predicate(for: probe, lamps: lamps, in: home)
        )
        try await home.addTrigger(trigger)
        try await trigger.addActionSet(scene)
        try await trigger.enable(true)
        return scene.uniqueIdentifier
    }

    private func predicate(for probe: Probe, lamps: Set<UUID>, in home: HMHome) throws -> NSPredicate? {
        guard let first = lamps.sorted(by: { $0.uuidString < $1.uuidString }).first else { return nil }
        let lamp = try find(lamp: first, in: home)
        func power(_ relation: NSComparisonPredicate.Operator, _ value: NSNumber) -> NSPredicate {
            HMEventTrigger.predicateForEvaluatingTrigger(lamp.power, relatedBy: relation, toValue: value)
        }
        switch probe {
        case .offControl, .onControl: return nil
        case .offCurrent: return try predicate(for: StepCondition.allOff, lamps: lamps, in: home)
        case .onCurrent: return try predicate(for: StepCondition.allOnAtMost(50), lamps: lamps, in: home)
        case .offSingle, .onMustNotRun: return power(.equalTo, NSNumber(value: false))
        case .onSingle, .offMustNotRun: return power(.equalTo, NSNumber(value: true))
        case .offInteger: return power(.equalTo, NSNumber(value: Int(0)))
        case .onInteger: return power(.equalTo, NSNumber(value: Int(1)))
        case .offNotOn: return power(.notEqualTo, NSNumber(value: true))
        case .onBrightness:
            return HMEventTrigger.predicateForEvaluatingTrigger(lamp.brightness, relatedBy: .lessThanOrEqualTo, toValue: NSNumber(value: 50))
        }
    }

    func hasRun(_ scene: UUID, home: UUID) -> Bool {
        guard let home = try? find(home: home) else { return false }
        return home.actionSets.first { $0.uniqueIdentifier == scene }?.lastExecutionDate != nil
    }

    /// Sans nom de lampe ni de domicile : ce texte est fait pour être copié.
    func technicalDetails(lamps: Set<UUID>, home: UUID) -> String {
        guard let home = try? find(home: home) else { return "" }
        let lines = lamps.compactMap { try? find(lamp: $0, in: home) }.enumerated().map { index, lamp in
            let info = [lamp.power, lamp.brightness].map { c in
                let notifies = c.properties.contains(HMCharacteristicPropertySupportsEventNotification)
                return "\(c.metadata?.format ?? "?") valeur=\(c.value.map { "\($0)" } ?? "nil") notifie=\(notifies ? "oui" : "non")"
            }
            return "Lampe \(index + 1) : \(info.joined(separator: " | "))"
        }
        return lines.joined(separator: "\n")
    }
}
