import Foundation
import Testing
@testable import Aube

@MainActor
struct WakeOutlookTests {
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

    @Test func aDisabledAlarmAnnouncesTheSkippedLightAndTheNextOne() {
        let off = settings.receiving(seven, isOn: false, now: at(21, 22))
        let outlook = WakeOutlook(active: off, now: at(21, 22))
        #expect(outlook.skipped == at(22, 7))
        #expect(outlook.next == at(23, 7))
    }

    @Test func theSkippedLightFollowsTheLead() {
        var s = settings
        s.leadMinutes = 10
        let off = s.receiving(seven, isOn: false, now: at(21, 22))
        #expect(WakeOutlook(active: off, now: at(21, 22)).skipped == at(22, 6, 50))
    }

    @Test func aDisabledWeekendAlarmLeavesMondayLit() {
        let off = settings.receiving(seven, isOn: false, now: at(25, 22))
        let outlook = WakeOutlook(active: off, now: at(25, 22))
        #expect(outlook.skipped == nil)
        #expect(outlook.next == at(28, 7))
    }

    @Test func aPastOrManualSkipIsNotAnnounced() {
        var off = settings.receiving(seven, isOn: false, now: at(21, 22))
        #expect(WakeOutlook(active: off, now: at(22, 8)).skipped == nil)
        off.source = .manual
        #expect(WakeOutlook(active: off, now: at(21, 22)).skipped == nil)
    }

    @Test func daysAreNamedFromToday() {
        #expect(WakeOutlook.text(at(21, 7), now: at(21, 1)) == "aujourd’hui à 07:00")
        #expect(WakeOutlook.text(at(22, 7), now: at(21, 22)) == "demain à 07:00")
        #expect(WakeOutlook.text(at(24, 7), now: at(21, 22)) == "jeudi à 07:00")
        #expect(WakeOutlook.text(at(28, 7), now: at(21, 22)) == "lundi 28 à 07:00")
    }
}
