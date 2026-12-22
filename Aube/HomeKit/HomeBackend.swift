import Foundation

struct HomeInfo: Identifiable, Equatable { var id: UUID; var name: String }

struct Lamp: Identifiable, Equatable {
    var id: UUID
    var name: String
    var room: String
    var isReachable: Bool
}

enum HomeAccess { case loading, denied, ready }
enum HubState { case missing, disconnected, connected }

/// Ce que l'interface attend de Maison, réel ou simulé.
protocol HomeBackend: HomeStore, LampController {
    var access: HomeAccess { get }
    var homes: [HomeInfo] { get }
    func lamps(home: UUID) -> [Lamp]
    func hub(home: UUID) -> HubState
}
