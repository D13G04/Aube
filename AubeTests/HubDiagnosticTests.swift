import Foundation
import Testing
@testable import Aube

@MainActor
struct HubDiagnosticTests {
    private final class Storage: RegistryStorage {
        var registry = Registry()
        func load() -> Registry { registry }
        func save(_ registry: Registry) { self.registry = registry }
    }

    @Test func reportsBothPhasesThenLeavesNothingBehind() async throws {
        let home = DemoHome(), storage = Storage()
        home.addForeign(name: "Départ")
        let programmer = try WakeProgrammer(store: home, storage: storage)
        let lamp = home.lamps(home: home.homeID)[0].id
        var waits: [Duration] = []
        let diagnostic = HubDiagnostic(store: home, lamps: home, programmer: programmer) { .now } sleep: { waits.append($0) }
        let report = try await diagnostic.run(lampIDs: [lamp], home: home.homeID) { _ in }
        #expect(report.components(separatedBy: "OUI").count - 1 == 10)
        #expect(report.components(separatedBy: "NON").count - 1 == 2)
        #expect(waits.count == 2 && waits.allSatisfy { $0 > .seconds(180) && $0 < .seconds(260) })
        #expect(home.content.scenes.values.map(\.name) == ["Départ"])
        #expect(storage.registry == Registry())
        #expect(try await home.read(lamp: lamp, home: home.homeID) == LampState(isOn: false, brightness: 100))
    }

    @Test func cancellingRemovesTheTemporaryItems() async throws {
        let home = DemoHome(), storage = Storage()
        let programmer = try WakeProgrammer(store: home, storage: storage)
        let lamp = home.lamps(home: home.homeID)[0].id
        let diagnostic = HubDiagnostic(store: home, lamps: home, programmer: programmer) { .now } sleep: { _ in throw CancellationError() }
        await #expect(throws: CancellationError.self) {
            _ = try await diagnostic.run(lampIDs: [lamp], home: home.homeID) { _ in }
        }
        #expect(home.content.scenes.isEmpty && storage.registry == Registry())
    }
}
