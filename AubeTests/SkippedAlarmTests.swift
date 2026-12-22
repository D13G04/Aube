import Foundation
import Testing
@testable import Aube

@MainActor
struct SkippedAlarmTests {
    private let calendar = Calendar.current
    private let seven = ClockTime(hour: 7, minute: 0)

    /// Décembre 2026 : le 21 est un lundi.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private var settings: WakeSettings {
        var s = WakeSettings()
        s.source = .sleep
        s.sleepTime = seven
        return s
    }

    @Test func aDisabledAlarmRemovesOnlyThatDay() throws {
        let s = settings.receiving(seven, isOn: false, now: at(21, 22))
        #expect(s.skippedAlarm == at(22, 7))
        #expect(s.programmedWeekdays == [2, 4, 5, 6])
        #expect(!s.programsSameWake(as: settings))
        #expect(try #require(RampPlanner.schedule(for: s)).allSatisfy { !$0.weekdays.contains(3) })
        #expect(RampPlanner.nextOccurrence(for: s, after: at(21, 22))?.alarm == at(23, 7))
    }

    @Test func turningItBackOnRestoresTheDay() {
        let off = settings.receiving(seven, isOn: false, now: at(21, 22))
        #expect(off.receiving(seven, isOn: true, now: at(21, 23)) == settings)
    }

    @Test func theDayComesBackOnceTheAlarmHasPassed() {
        let off = settings.receiving(seven, isOn: false, now: at(21, 22))
        #expect(off.clearingExpiredSkip(now: at(22, 6)) == off)
        #expect(off.clearingExpiredSkip(now: at(22, 8)) == settings)
    }

    @Test func aWeekendAlarmDoesNotSkipMonday() {
        // Vendredi 25 au soir : l'alarme de samedi n'est pas un jour d'Aube.
        #expect(settings.receiving(seven, isOn: false, now: at(25, 22)).skippedAlarm == nil)
    }

    @Test func disablingDuringTheRampDoesNotSkipTomorrow() {
        #expect(settings.receiving(seven, isOn: false, now: at(22, 6, 45)).skippedAlarm == nil)
    }

    @Test func manualTimeIgnoresTheSkip() {
        var s = settings.receiving(seven, isOn: false, now: at(21, 22))
        s.source = .manual
        #expect(s.programmedWeekdays == s.weekdays)
    }

    @Test func settingsSavedByThePreviousVersionStillLoad() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        json["skippedAlarm"] = nil
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(WakeSettings.self, from: data) == settings)
    }
}
