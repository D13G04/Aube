import Foundation

enum StepCondition: Equatable {
    /// Premier palier : toutes les lampes doivent être éteintes.
    case allOff
    /// Paliers suivants : toutes allumées, aucune plus lumineuse que le palier.
    case allOnAtMost(Int)
}

/// Heures permises pour les lampes de jour. « Il fait jour » : du lever au coucher du soleil.
enum Daylight: Equatable {
    /// Minutes ajoutées au lever du soleil, négatives pour commencer avant. À changer avec `WakeView.lampNote`.
    static let margin = 0

    /// Du jour jusqu'au coucher : exclut aussi une montée qui commence avant minuit.
    case untilSunset
    /// Le jour vient d'arriver, depuis moins de ce nombre de minutes.
    case justStarted(within: Int)
}

/// Lampes à toute heure : toutes allumées, aucune plus lumineuse que `level`.
struct OtherLamps: Equatable {
    var lampIDs: Set<UUID>
    var level: Int
}

struct TriggerSpec: Equatable {
    var name = ""
    var time: ClockTime
    var weekdays: Set<Int>
    var lampIDs: Set<UUID>
    var condition: StepCondition
    /// Lampes de jour seulement : la montée des autres lampes doit être en cours.
    var others: OtherLamps?
    /// `nil` : aucune condition de soleil.
    var daylight: Daylight?
}

/// Une scène et les automatisations qui la lancent.
struct PlannedScene: Equatable {
    var lampIDs: Set<UUID>
    var level: Int
    var turnOn: Bool
    var triggers: [TriggerSpec]

    var actionCount: Int { lampIDs.count * (turnOn ? 2 : 1) }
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
