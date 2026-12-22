import Foundation
import Testing
@testable import Aube

@MainActor
struct MissedRampTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ hour: Int, _ minute: Int, day: Int = 22) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func settings(duration: Int, lead: Int = 0) -> WakeSettings {
        var s = WakeSettings()
        s.weekdays = Set(1...7)
        s.durationMinutes = duration
        s.manualTime = ClockTime(hour: 16, minute: 10)
        if lead > 0 { s.source = .sleep; s.sleepTime = s.manualTime; s.leadMinutes = lead }
        return s
    }

    @Test func defaultDurationIsTooLongElevenMinutesBefore() {
        let s = settings(duration: 30), now = date(15, 59)
        #expect(RampPlanner.missedOccurrence(for: s, at: now, calendar: calendar)?.start == date(15, 40))
        #expect(RampPlanner.nextOccurrence(for: s, after: now, calendar: calendar)?.start == date(15, 40, day: 23))
    }

    @Test func shortRampStillFits() {
        let s = settings(duration: 5), now = date(15, 59)
        #expect(RampPlanner.missedOccurrence(for: s, at: now, calendar: calendar) == nil)
        #expect(RampPlanner.nextOccurrence(for: s, after: now, calendar: calendar)?.start == date(16, 5))
    }

    @Test func leadAlsoMovesTheStart() {
        let s = settings(duration: 5, lead: 5)
        #expect(RampPlanner.missedOccurrence(for: s, at: date(15, 59), calendar: calendar) == nil)
        #expect(RampPlanner.missedOccurrence(for: s, at: date(16, 0), calendar: calendar)?.start == date(16, 0))
    }

    @Test func nothingIsMissedOnOtherDaysOrAfterTheAlarm() {
        var s = settings(duration: 30)
        #expect(RampPlanner.missedOccurrence(for: s, at: date(16, 10), calendar: calendar) == nil)
        s.weekdays = [calendar.component(.weekday, from: date(12, 0, day: 23))]
        #expect(RampPlanner.missedOccurrence(for: s, at: date(15, 59), calendar: calendar) == nil)
    }
}
