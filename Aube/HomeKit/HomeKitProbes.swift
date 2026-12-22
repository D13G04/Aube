import Foundation
import HomeKit

extension HomeKitService: ProbeStore {
    func addProbe(_ probe: Probe, named name: String, at date: Date, lamp: UUID, allLamps: Set<UUID>, level: Int, home: UUID) async throws -> String {
        let home = try find(home: home)
        let target = try find(lamp: lamp, in: home)
        let scene = try await home.addActionSet(named: name)
        // Les mêmes écritures que le premier palier du réveil.
        try await scene.addAction(HMCharacteristicWriteAction(characteristic: target.brightness, targetValue: NSNumber(value: level)))
        try await scene.addAction(HMCharacteristicWriteAction(characteristic: target.power, targetValue: NSNumber(value: true)))
        let parts = Calendar.current.dateComponents([.hour, .minute, .weekday], from: date)
        let trigger = HMEventTrigger(
            name: name,
            events: [HMCalendarEvent(fire: DateComponents(hour: parts.hour, minute: parts.minute))],
            end: nil,
            recurrences: [DateComponents(weekday: parts.weekday)],
            predicate: try predicate(for: probe, lamp: lamp, allLamps: allLamps, in: home)
        )
        try await home.addTrigger(trigger)
        try await trigger.addActionSet(scene)
        try await trigger.enable(true)
        return describe(trigger.predicate)
    }

    private func predicate(for probe: Probe, lamp id: UUID, allLamps: Set<UUID>, in home: HMHome) throws -> NSPredicate? {
        let lamp = try find(lamp: id, in: home)
        func power(_ relation: NSComparisonPredicate.Operator, _ value: NSNumber) -> NSPredicate {
            HMEventTrigger.predicateForEvaluatingTrigger(lamp.power, relatedBy: relation, toValue: value)
        }
        switch probe {
        case .offControl, .onControl: return nil
        case .offCurrent: return try predicate(for: StepCondition.allOff, lamps: [id], in: home)
        case .onCurrent: return try predicate(for: StepCondition.allOnAtMost(20), lamps: [id], in: home)
        case .offAllLamps: return try predicate(for: StepCondition.allOff, lamps: allLamps, in: home)
        case .onAllLamps: return try predicate(for: StepCondition.allOnAtMost(20), lamps: allLamps, in: home)
        case .offSingle, .onMustNotRun: return power(.equalTo, NSNumber(value: false))
        case .onSingle, .offMustNotRun: return power(.equalTo, NSNumber(value: true))
        case .offInteger: return power(.equalTo, NSNumber(value: Int(0)))
        case .onInteger: return power(.equalTo, NSNumber(value: Int(1)))
        case .offNotOn: return power(.notEqualTo, NSNumber(value: true))
        case .onBrightness:
            return HMEventTrigger.predicateForEvaluatingTrigger(lamp.brightness, relatedBy: .lessThanOrEqualTo, toValue: NSNumber(value: 20))
        }
    }

    /// Structure seule : ni nom, ni lieu, ni date, car ce texte est fait pour être partagé.
    private func describe(_ predicate: NSPredicate?) -> String {
        func side(_ expression: NSExpression) -> String {
            switch expression.expressionType {
            case .keyPath: return expression.keyPath
            case .constantValue:
                switch expression.constantValue {
                case let c as HMCharacteristic:
                    return c.characteristicType == HMCharacteristicTypePowerState ? "<marche>"
                        : c.characteristicType == HMCharacteristicTypeBrightness ? "<luminosité>" : "<autre>"
                case let n as NSNumber: return CFGetTypeID(n) == CFBooleanGetTypeID() ? "bool \(n.boolValue)" : "nombre \(n)"
                case let value?: return "<\(type(of: value))>"
                case nil: return "nil"
                }
            case .function: return "fonction"
            default: return "type \(expression.expressionType.rawValue)"
            }
        }
        switch predicate {
        case nil: return "aucune"
        case let p as NSCompoundPredicate:
            let kind = switch p.compoundPredicateType { case .and: "ET"; case .or: "OU"; case .not: "NON"; @unknown default: "?" }
            return "\(kind)(\(p.subpredicates.map { describe($0 as? NSPredicate) }.joined(separator: ", ")))"
        case let p as NSComparisonPredicate:
            return "\(side(p.leftExpression)) op\(p.predicateOperatorType.rawValue) \(side(p.rightExpression))"
        default: return "autre"
        }
    }

    /// Sans nom de lampe ni de domicile : ce texte est fait pour être copié.
    func technicalDetails(lamps: Set<UUID>, home: UUID) -> String {
        guard let home = try? find(home: home) else { return "" }
        var lines = lamps.sorted { $0.uuidString < $1.uuidString }.compactMap { try? find(lamp: $0, in: home) }.enumerated().map { index, lamp in
            let info = [lamp.power, lamp.brightness].map { c in
                let notifies = c.properties.contains(HMCharacteristicPropertySupportsEventNotification)
                return "\(c.metadata?.format ?? "?") notifie=\(notifies ? "oui" : "non")"
            }
            return "Lampe \(index + 1) : \(info.joined(separator: " | "))"
        }
        // Une condition faite à la main dans Maison sert de modèle : on la lit, sans jamais y toucher.
        let others = home.triggers.compactMap { $0 as? HMEventTrigger }
            .filter { !$0.name.hasPrefix("Aube ") && $0.predicate != nil }
        lines.append("Autres automatisations avec condition : \(others.count)")
        lines += others.prefix(5).map { describe($0.predicate) }
        return lines.joined(separator: "\n")
    }
}
