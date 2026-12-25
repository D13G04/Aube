import Foundation
import HomeKit

enum HomeKitServiceError: LocalizedError {
    case homeNotFound, lampNotFound, itemNotFound, unreadableLamp

    var errorDescription: String? {
        switch self {
        case .homeNotFound: "Ce domicile est introuvable dans Maison."
        case .lampNotFound: "Une des lampes choisies n’existe plus dans Maison."
        case .itemNotFound: "Un élément du réveil a disparu de Maison."
        case .unreadableLamp: "L’état d’une lampe n’a pas pu être lu."
        }
    }
}

@Observable
final class HomeKitService: NSObject, HomeBackend {
    @ObservationIgnored private let manager = HMHomeManager()
    private(set) var access = HomeAccess.loading
    /// Les objets HomeKit ne sont pas observables : chaque notification rafraîchit l'interface.
    private var revision = 0

    override init() {
        super.init()
        manager.delegate = self
        // Un refus antérieur n'est jamais notifié au délégué : le lire dès le lancement.
        updateAccess(manager.authorizationStatus, loaded: false)
    }

    // MARK: Lecture

    var homes: [HomeInfo] {
        _ = revision
        return manager.homes.map { HomeInfo(id: $0.uniqueIdentifier, name: $0.name) }
    }

    /// Seules les lampes à luminosité réglable et modifiable conviennent.
    func lamps(home: UUID) -> [Lamp] {
        _ = revision
        guard let home = manager.homes.first(where: { $0.uniqueIdentifier == home }) else { return [] }
        return services(in: home).map { service in
            Lamp(
                id: service.uniqueIdentifier,
                name: service.name,
                room: service.accessory?.room?.name ?? "",
                isReachable: service.accessory?.isReachable ?? false
            )
        }
        .sorted { ($0.room, $0.name) < ($1.room, $1.name) }
    }

    func hub(home: UUID) -> HubState {
        _ = revision
        switch manager.homes.first(where: { $0.uniqueIdentifier == home })?.homeHubState {
        case .connected: return .connected
        case .disconnected: return .disconnected
        default: return .missing
        }
    }

    private func services(in home: HMHome) -> [HMService] {
        (home.servicesWithTypes([HMServiceTypeLightbulb]) ?? []).filter {
            $0.characteristic(HMCharacteristicTypeBrightness) != nil && $0.characteristic(HMCharacteristicTypePowerState) != nil
        }
    }

    private func find(home id: UUID) throws -> HMHome {
        guard let home = manager.homes.first(where: { $0.uniqueIdentifier == id }) else { throw HomeKitServiceError.homeNotFound }
        return home
    }

    private func find(lamp id: UUID, in home: HMHome) throws -> (power: HMCharacteristic, brightness: HMCharacteristic) {
        guard let service = services(in: home).first(where: { $0.uniqueIdentifier == id }),
              let power = service.characteristic(HMCharacteristicTypePowerState),
              let brightness = service.characteristic(HMCharacteristicTypeBrightness)
        else { throw HomeKitServiceError.lampNotFound }
        return (power, brightness)
    }

    // MARK: HomeStore

    func inventory(home: UUID) -> HomeInventory? {
        _ = revision
        guard let home = try? find(home: home) else { return nil }
        var result = HomeInventory()
        for scene in home.actionSets where scene.actionSetType == HMActionSetTypeUserDefined {
            result.scenes[scene.uniqueIdentifier] = .init(name: scene.name, actionCount: scene.actions.count)
        }
        for trigger in home.triggers {
            // Sans récurrence, Maison répète l'automatisation tous les jours.
            let days = Set(((trigger as? HMEventTrigger)?.recurrences ?? []).compactMap(\.weekday))
            result.triggers[trigger.uniqueIdentifier] = .init(
                name: trigger.name, isEnabled: trigger.isEnabled, sceneIDs: trigger.actionSets.map(\.uniqueIdentifier),
                weekdays: days.isEmpty ? Set(1...7) : days)
        }
        return result
    }

    func addScene(named name: String, home: UUID) async throws -> UUID {
        try await find(home: home).addActionSet(named: name).uniqueIdentifier
    }

    func fillScene(_ scene: UUID, lamps: Set<UUID>, level: Int, turnOn: Bool, home: UUID) async throws {
        let home = try find(home: home)
        guard let scene = home.actionSets.first(where: { $0.uniqueIdentifier == scene }) else { throw HomeKitServiceError.itemNotFound }
        for id in lamps {
            let lamp = try find(lamp: id, in: home)
            try await scene.addAction(HMCharacteristicWriteAction(characteristic: lamp.brightness, targetValue: NSNumber(value: level)))
            if turnOn {
                try await scene.addAction(HMCharacteristicWriteAction(characteristic: lamp.power, targetValue: NSNumber(value: true)))
            }
        }
    }

    /// Deux conditions séparées : l'intervalle tout fait de HomeKit entre deux heures liées au même lever du soleil
    /// devient un OU, donc toujours vrai.
    static func predicates(for daylight: Daylight) -> [NSPredicate] {
        func event(_ event: HMSignificantEvent, minutes: Int) -> HMSignificantTimeEvent {
            HMSignificantTimeEvent(significantEvent: event, offset: DateComponents(minute: minutes))
        }
        let end = switch daylight {
        case .untilSunset: event(.sunset, minutes: 0)
        case .justStarted(let minutes): event(.sunrise, minutes: Daylight.margin + minutes)
        }
        return [
            HMEventTrigger.predicateForEvaluatingTriggerOccurring(afterSignificantEvent: event(.sunrise, minutes: Daylight.margin)),
            HMEventTrigger.predicateForEvaluatingTriggerOccurring(beforeSignificantEvent: end),
        ]
    }

    private func predicate(for spec: TriggerSpec, in home: HMHome) throws -> NSPredicate {
        var conditions = try lampConditions(spec.condition, lamps: spec.lampIDs, in: home)
        if let others = spec.others { conditions += try lampConditions(.allOnAtMost(others.level), lamps: others.lampIDs, in: home) }
        if let daylight = spec.daylight { conditions += Self.predicates(for: daylight) }
        return NSCompoundPredicate(andPredicateWithSubpredicates: conditions)
    }

    private func lampConditions(_ condition: StepCondition, lamps: Set<UUID>, in home: HMHome) throws -> [NSPredicate] {
        var conditions: [NSPredicate] = []
        for id in lamps {
            let lamp = try find(lamp: id, in: home)
            func isOn(_ value: Bool) -> NSPredicate {
                HMEventTrigger.predicateForEvaluatingTrigger(lamp.power, relatedBy: .equalTo, toValue: NSNumber(value: value))
            }
            switch condition {
            case .allOff:
                conditions.append(isOn(false))
            case .allOnAtMost(let level):
                conditions.append(isOn(true))
                conditions.append(HMEventTrigger.predicateForEvaluatingTrigger(
                    lamp.brightness, relatedBy: .lessThanOrEqualTo, toValue: NSNumber(value: level)))
            }
        }
        return conditions
    }

    func addTrigger(_ spec: TriggerSpec, home: UUID) async throws -> UUID {
        let home = try find(home: home)
        let trigger = HMEventTrigger(
            name: spec.name,
            events: [HMCalendarEvent(fire: DateComponents(hour: spec.time.hour, minute: spec.time.minute))],
            end: nil,
            recurrences: spec.weekdays.sorted().map { DateComponents(weekday: $0) },
            predicate: try predicate(for: spec, in: home)
        )
        try await home.addTrigger(trigger)
        return trigger.uniqueIdentifier
    }

    func link(trigger: UUID, to scene: UUID, home: UUID) async throws {
        let home = try find(home: home)
        guard let trigger = home.triggers.first(where: { $0.uniqueIdentifier == trigger }),
              let scene = home.actionSets.first(where: { $0.uniqueIdentifier == scene })
        else { throw HomeKitServiceError.itemNotFound }
        try await trigger.addActionSet(scene)
    }

    func setWeekdays(_ weekdays: Set<Int>, trigger id: UUID, home: UUID) async throws {
        guard let trigger = try find(home: home).triggers.first(where: { $0.uniqueIdentifier == id }) as? HMEventTrigger
        else { throw HomeKitServiceError.itemNotFound }
        try await trigger.updateRecurrences(weekdays.sorted().map { DateComponents(weekday: $0) })
    }

    func setEnabled(_ enabled: Bool, trigger id: UUID, home: UUID) async throws {
        guard let trigger = try find(home: home).triggers.first(where: { $0.uniqueIdentifier == id }) else {
            if enabled { throw HomeKitServiceError.itemNotFound }
            return
        }
        try await trigger.enable(enabled)
    }

    func removeTrigger(_ id: UUID, home: UUID) async throws {
        let home = try find(home: home)
        guard let trigger = home.triggers.first(where: { $0.uniqueIdentifier == id }) else { return }
        try await home.removeTrigger(trigger)
    }

    func removeScene(_ id: UUID, home: UUID) async throws {
        let home = try find(home: home)
        guard let scene = home.actionSets.first(where: { $0.uniqueIdentifier == id }) else { return }
        try await home.removeActionSet(scene)
    }

    // MARK: LampController

    func read(lamp: UUID, home: UUID) async throws -> LampState {
        let lamp = try find(lamp: lamp, in: find(home: home))
        try await lamp.power.readValue()
        try await lamp.brightness.readValue()
        guard let power = lamp.power.value as? NSNumber, let brightness = lamp.brightness.value as? NSNumber
        else { throw HomeKitServiceError.unreadableLamp }
        return LampState(isOn: power.boolValue, brightness: brightness.intValue)
    }

    func setBrightness(_ value: Int, lamp: UUID, home: UUID) async throws {
        try await find(lamp: lamp, in: find(home: home)).brightness.writeValue(NSNumber(value: value))
    }

    func setPower(_ on: Bool, lamp: UUID, home: UUID) async throws {
        try await find(lamp: lamp, in: find(home: home)).power.writeValue(NSNumber(value: on))
    }
}

extension HomeKitService: HMHomeManagerDelegate, HMHomeDelegate {
    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        for home in manager.homes { home.delegate = self }
        updateAccess(manager.authorizationStatus, loaded: true)
    }

    func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        updateAccess(status, loaded: access == .ready)
    }

    private func updateAccess(_ status: HMHomeManagerAuthorizationStatus, loaded: Bool) {
        if status.contains(.authorized) {
            access = loaded ? .ready : .loading
        } else if status.contains(.determined) {
            access = .denied
        }
        revision += 1
    }

    func home(_ home: HMHome, didUpdate homeHubState: HMHomeHubState) { revision += 1 }
    func home(_ home: HMHome, didAdd accessory: HMAccessory) { revision += 1 }
    func home(_ home: HMHome, didRemove accessory: HMAccessory) { revision += 1 }
    func home(_ home: HMHome, didUpdate trigger: HMTrigger) { revision += 1 }
    func home(_ home: HMHome, didRemove trigger: HMTrigger) { revision += 1 }
}

private extension HMService {
    func characteristic(_ type: String) -> HMCharacteristic? {
        characteristics.first { $0.characteristicType == type }
    }
}
