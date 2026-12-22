import Foundation
import Testing
@testable import Aube

private final class FakeLamps: LampController {
    struct Failure: Error {}
    var states: [UUID: LampState] = [:]
    var history: [Int] = []
    var failingLevel: Int?

    func read(lamp: UUID, home: UUID) async throws -> LampState { states[lamp]! }
    func setBrightness(_ value: Int, lamp: UUID, home: UUID) async throws {
        if value == failingLevel { throw Failure() }
        states[lamp]!.brightness = value
        history.append(value)
    }
    func setPower(_ on: Bool, lamp: UUID, home: UUID) async throws { states[lamp]!.isOn = on }
}

@MainActor
struct RampTesterTests {
    private let a = UUID(), b = UUID(), home = UUID()
    private let lamps = FakeLamps()
    private let steps = RampPlanner.steps(durationMinutes: 30, finalBrightness: 80)

    init() {
        lamps.states = [a: LampState(isOn: false, brightness: 100), b: LampState(isOn: true, brightness: 42)]
    }

    @Test func playsEveryStepInOneMinuteThenRestores() async throws {
        let before = lamps.states
        var slept = Duration.zero
        let tester = RampTester(lamps: lamps) { slept += $0 }
        let outcome = try await tester.run(steps: steps, lampIDs: [a], home: home)
        #expect(outcome == .finished)
        #expect(lamps.history.dropLast() == steps.map(\.level)[...])
        #expect(slept > .seconds(60) && slept < .seconds(63))
        #expect(lamps.states == before)
    }

    @Test func stopsWhenALampIsTurnedOffAndLeavesItOff() async throws {
        var count = 0
        let tester = RampTester(lamps: lamps) { _ in
            count += 1
            if count == 3 { lamps.states[b]!.isOn = false }
        }
        let outcome = try await tester.run(steps: steps, lampIDs: [a, b], home: home)
        #expect(outcome == .lampTurnedOff)
        #expect(count == 3)
        #expect(lamps.states[a] == LampState(isOn: false, brightness: 100))
        #expect(lamps.states[b]!.isOn == false)
    }

    @Test func restoresAfterAnError() async throws {
        let before = lamps.states
        lamps.failingLevel = steps[5].level
        let tester = RampTester(lamps: lamps) { _ in }
        await #expect(throws: FakeLamps.Failure.self) {
            _ = try await tester.run(steps: steps, lampIDs: [a], home: home)
        }
        #expect(lamps.states == before)
    }
}
