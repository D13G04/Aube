import Foundation

/// Tout ce que l'app a créé dans Maison pour un réveil donné.
struct Generation: Codable, Equatable {
    var code: String
    var homeID: UUID
    var settings: WakeSettings
    /// Noms réservés avant toute création : retrouvent un élément créé juste avant une interruption.
    var names: [String]
    var sceneIDs: [UUID] = []
    var triggerIDs: [UUID] = []

    static func newCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<4).map { _ in alphabet.randomElement()! })
    }

    static func name(code: String, index: Int) -> String {
        "Aube \(code) \(String(format: "%02d", index + 1))"
    }

    static func isAubeName(_ name: String) -> Bool {
        name.wholeMatch(of: /Aube [A-Z2-9]{4} [0-9]{2}/) != nil
    }
}

struct Registry: Codable, Equatable {
    /// Le réveil en service.
    var active: Generation?
    /// Un réveil en cours de création ; présent au lancement, il signale une interruption.
    var pending: Generation?
    /// À supprimer de Maison dès que possible.
    var trash: [Generation] = []
    /// Les jours du réveil en service sont en cours de modification ; présent au lancement, il signale
    /// une interruption. Optionnel : absent des anciens registres.
    var changingDays: Bool?

    var all: [Generation] { [active, pending].compactMap { $0 } + trash }
}

protocol RegistryStorage: AnyObject {
    func load() throws -> Registry
    func save(_ registry: Registry) throws
}

final class FileRegistryStorage: RegistryStorage {
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "registre.json")) {
        self.url = url
    }

    func load() throws -> Registry {
        guard FileManager.default.fileExists(atPath: url.path) else { return Registry() }
        return try JSONDecoder().decode(Registry.self, from: Data(contentsOf: url))
    }

    /// Met de côté un registre illisible. Les éléments oubliés réapparaissent dans
    /// « Éléments d'une ancienne installation », à supprimer sur confirmation.
    func setAsideCorruptFile() throws {
        let copy = url.deletingPathExtension().appendingPathExtension("illisible-\(Int(Date.now.timeIntervalSince1970)).json")
        try FileManager.default.moveItem(at: url, to: copy)
    }

    func save(_ registry: Registry) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(registry).write(to: url, options: .atomic)
    }
}
