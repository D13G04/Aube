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

    private func run(lampCount: Int, blocked: Bool = false) async throws -> (report: String, home: DemoHome, storage: Storage, elapsed: TimeInterval) {
        let home = DemoHome(), storage = Storage()
        home.addForeign(name: "Départ")
        home.blocksEveryCondition = blocked
        let start = Date.now
        var time = start
        home.clock = { time }
        let programmer = try WakeProgrammer(store: home, storage: storage)
        let lamps = Set(home.lamps(home: home.homeID).prefix(lampCount).map(\.id))
        let diagnostic = HubDiagnostic(store: home, lamps: home, programmer: programmer) { time } sleep: {
            time += TimeInterval($0.components.seconds)
        }
        let report = try await diagnostic.run(lampIDs: lamps, home: home.homeID) { _ in }
        for id in lamps {
            #expect(try await home.read(lamp: id, home: home.homeID) == LampState(isOn: false, brightness: 100))
        }
        return (report, home, storage, time.timeIntervalSince(start))
    }

    private func count(_ verdict: String, _ report: String) -> Int {
        report.components(separatedBy: "\n").filter { $0.hasPrefix(verdict + "  ") }.count
    }

    @Test(arguments: [(1, 10), (2, 12), (3, 12)])
    func seesWhichProbesChangedTheirLamp(lampCount: Int, expected: Int) async throws {
        let result = try await run(lampCount: lampCount)
        #expect(count("OUI", result.report) == expected)
        #expect(count("NON", result.report) == 2)
        #expect(count("???", result.report) == 0)
        #expect(result.elapsed <= Double(HubDiagnostic.minutes(lampCount: lampCount) * 60))
        #expect(result.home.content.scenes.values.map(\.name) == ["Départ"])
        #expect(result.storage.registry == Registry())
    }

    @Test func recognisesAHubThatBlocksEveryCondition() async throws {
        let report = try await run(lampCount: 3, blocked: true).report
        #expect(count("OUI", report) == 2)
        #expect(count("NON", report) == 12)
        #expect(report.contains("OUI  Éteinte, sans condition") && report.contains("OUI  Allumée, sans condition"))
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
