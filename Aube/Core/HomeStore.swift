import Foundation

enum StepCondition: Equatable {
    /// Premier palier : toutes les lampes doivent être éteintes.
    case allOff
    /// Paliers suivants : toutes allumées, aucune plus lumineuse que le palier.
    case allOnAtMost(Int)
}

struct TriggerSpec: Equatable {
    var name: String
    var time: ClockTime
    var weekdays: Set<Int>
    var lampIDs: Set<UUID>
    var condition: StepCondition
}

struct HomeInventory {
    struct Scene { var name: String; var actionCount: Int }
    struct Trigger { var name: String; var isEnabled: Bool; var sceneIDs: [UUID]; var weekdays: Set<Int> = [] }
    var scenes: [UUID: Scene] = [:]
    var triggers: [UUID: Trigger] = [:]
}

/// Les seules écritures que l'app fait dans la configuration de Maison.
/// Supprimer ou désactiver un élément déjà absent n'est pas une erreur.
protocol HomeStore: AnyObject {
    /// `nil` si ce domicile n'existe plus.
    func inventory(home: UUID) -> HomeInventory?
    func addScene(named name: String, home: UUID) async throws -> UUID
    func fillScene(_ scene: UUID, lamps: Set<UUID>, level: Int, turnOn: Bool, home: UUID) async throws
    /// Le déclencheur est créé désactivé.
    func addTrigger(_ spec: TriggerSpec, home: UUID) async throws -> UUID
    func link(trigger: UUID, to scene: UUID, home: UUID) async throws
    func setWeekdays(_ weekdays: Set<Int>, trigger: UUID, home: UUID) async throws
    func setEnabled(_ enabled: Bool, trigger: UUID, home: UUID) async throws
    func removeTrigger(_ id: UUID, home: UUID) async throws
    func removeScene(_ id: UUID, home: UUID) async throws
}
