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

@MainActor
struct LightPreviewTests {
    private let a = UUID(), b = UUID(), home = UUID()
    private let lamps = FakeLamps()

    init() {
        lamps.states = [a: LampState(isOn: false, brightness: 100), b: LampState(isOn: true, brightness: 42)]
    }

    @Test func followsTheSliderThenRestoresAfterAMinute() async throws {
        let before = lamps.states
        var level = 80, seen: [LampState] = [], polls = 0
        let preview = LightPreview(lamps: lamps) { _ in
            polls += 1
            seen.append(lamps.states[a]!)
            if polls == 3 { level = 50 }
        }
        try await preview.run(lampIDs: [a, b], home: home) { level }
        #expect(seen.first == LampState(isOn: true, brightness: 80))
        #expect(seen[3] == LampState(isOn: true, brightness: 50))
        #expect(polls == 243) // une minute après le dernier réglage
        #expect(lamps.states == before)
    }

    @Test func aLampTurnedOffByHandStaysOff() async throws {
        var level = 80, polls = 0
        let preview = LightPreview(lamps: lamps) { _ in
            polls += 1
            if polls == 2 { lamps.states[b]!.isOn = false; level = 60 }
        }
        try await preview.run(lampIDs: [a, b], home: home) { level }
        #expect(polls == 2)
        #expect(!lamps.history.contains(60))
        #expect(lamps.states[b]!.isOn == false)
        #expect(lamps.states[a] == LampState(isOn: false, brightness: 100))
    }

    @Test func stoppingRestores() async throws {
        let before = lamps.states
        let preview = LightPreview(lamps: lamps) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        let run = Task { try await preview.run(lampIDs: [a, b], home: home) { 80 } }
        try await run.value
        #expect(lamps.states == before)
    }

    @Test func restoresAfterAnError() async throws {
        let before = lamps.states
        lamps.failingLevel = 80
        await #expect(throws: FakeLamps.Failure.self) {
            try await LightPreview(lamps: lamps) { _ in }.run(lampIDs: [a, b], home: home) { 80 }
        }
        #expect(lamps.states == before)
    }
}
