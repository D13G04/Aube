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
        s.sleepAlarmIsOn = true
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
        let after = off.clearingExpiredSkip(now: at(22, 8))
        #expect(after.skippedAlarm == nil)
        #expect(after.programsSameWake(as: settings))
    }

    @Test func aWeekendAlarmDoesNotSkipMonday() {
        // Vendredi 25 au soir : l'alarme de samedi n'est pas un jour d'Aube.
        let off = settings.receiving(seven, isOn: false, now: at(25, 22))
        #expect(off.skippedAlarm == nil)
        #expect(off.lastAlarmText == "07:00, désactivée")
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
        json["sleepAlarmIsOn"] = nil
        let loaded = try JSONDecoder().decode(WakeSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(loaded.sleepAlarmIsOn == nil)
        #expect(loaded.lastAlarmText == "07:00")
        #expect(loaded.programsSameWake(as: settings))
    }

    /// `registre.json` contient les réglages du réveil en service.
    @Test func aRegistrySavedByThePreviousVersionStillLoads() throws {
        let home = "11111111-1111-1111-1111-111111111111"
        let data = Data("""
        {"active":{"code":"ABCD","homeID":"\(home)","names":["Aube ABCD 01"],"sceneIDs":[],"triggerIDs":[],
        "settings":{"source":"sleep","manualTime":{"hour":7,"minute":0},"sleepTime":{"hour":7,"minute":0},
        "skippedAlarm":800000000,"leadMinutes":5,"weekdays":[2,3],"homeID":"\(home)","lampIDs":["\(home)"],
        "durationMinutes":30,"finalBrightness":80}},"trash":[]}
        """.utf8)
        let active = try #require(JSONDecoder().decode(Registry.self, from: data).active)
        #expect(active.settings.leadMinutes == 5)
        #expect(active.settings.daylightLampIDs == nil && active.settings.daylightStartTime == nil && active.settings.anytimeLamps == active.settings.lampIDs)
        // La conversion garde l'heure de départ et propose une mise à jour, car Maison a encore l'avance.
        let merged = active.settings.mergingLead()
        #expect(merged.leadMinutes == 0 && merged.durationMinutes == 35)
        #expect(!merged.programsSameWake(as: active.settings))
        #expect(merged.mergingLead() == merged)
        #expect(active.settings.lastAlarmText == "07:00, désactivée")
    }

    @Test func theReceivedStateIsAlwaysShown() {
        #expect(WakeSettings().lastAlarmText == "Aucune")
        #expect(settings.receiving(seven, isOn: true, now: at(21, 22)).lastAlarmText == "07:00, activée")
        // Jour coché, jour non coché, puis alarme passée : l'état reçu ne change pas.
        for now in [at(21, 22), at(25, 22)] {
            let off = settings.receiving(seven, isOn: false, now: now)
            #expect(off.clearingExpiredSkip(now: at(28, 12)).lastAlarmText == "07:00, désactivée")
        }
    }
}
