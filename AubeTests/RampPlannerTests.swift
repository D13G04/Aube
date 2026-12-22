import Foundation
import Testing
@testable import Aube

struct RampPlannerTests {
    @Test func everyAllowedRampIsValid() {
        for duration in WakeSettings.durationRange {
            for final in WakeSettings.brightnessRange {
                let steps = RampPlanner.steps(durationMinutes: duration, finalBrightness: final)
                #expect(steps.count >= 2 && steps.count <= RampPlanner.maxSteps)
                #expect(steps.first == RampStep(offset: 0, level: 1))
                #expect(steps.last == RampStep(offset: duration, level: final))
                for (a, b) in zip(steps, steps.dropFirst()) {
                    #expect(b.offset > a.offset, "durée \(duration), final \(final)")
                    #expect(b.level > a.level, "durée \(duration), final \(final)")
                }
            }
        }
    }

    @Test func rampIsGentlerAtTheStart() {
        let steps = RampPlanner.steps(durationMinutes: 30, finalBrightness: 100)
        #expect(steps.count == 20)
        #expect(steps[10].level < 35)
        #expect(steps[1].level - steps[0].level < steps[19].level - steps[18].level)
    }

    @Test func scheduleEndsAtWakeTime() throws {
        var s = WakeSettings()
        s.manualTime = ClockTime(hour: 7, minute: 15)
        s.durationMinutes = 30
        let steps = try #require(RampPlanner.schedule(for: s))
        #expect(steps.first?.time == ClockTime(hour: 6, minute: 45))
        #expect(steps.last?.time == ClockTime(hour: 7, minute: 15))
        #expect(steps.allSatisfy { $0.weekdays == [2, 3, 4, 5, 6] })
        #expect(steps.filter(\.isFirst).count == 1)
    }

    @Test func rampCrossingMidnightStartsTheDayBefore() throws {
        var s = WakeSettings()
        s.manualTime = ClockTime(hour: 0, minute: 10)
        s.durationMinutes = 20
        s.weekdays = [1, 2] // dimanche, lundi
        let steps = try #require(RampPlanner.schedule(for: s))
        #expect(steps.first?.time == ClockTime(hour: 23, minute: 50))
        #expect(steps.first?.weekdays == [7, 1]) // samedi, dimanche
        #expect(steps.last?.weekdays == [1, 2])
        for step in steps {
            #expect(step.weekdays == (step.time.hour == 23 ? [7, 1] : [1, 2]))
        }
    }

    @Test func sleepSourceUsesLeadAndNeedsATime() throws {
        var s = WakeSettings()
        s.source = .sleep
        s.leadMinutes = 15
        #expect(RampPlanner.schedule(for: s) == nil)
        s.sleepTime = ClockTime(hour: 6, minute: 30)
        #expect(try #require(RampPlanner.schedule(for: s)).last?.time == ClockTime(hour: 6, minute: 15))
        #expect(RampPlanner.schedule(for: s.mergingLead())?.first?.time == RampPlanner.schedule(for: s)?.first?.time)
        s.source = .manual // l'avance ne concerne que la routine Sommeil
        #expect(try #require(RampPlanner.schedule(for: s)).last?.time == ClockTime(hour: 7, minute: 0))
    }

    @Test func nextOccurrenceSkipsARampAlreadyStarted() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Zurich"))
        var s = WakeSettings()
        s.weekdays = [3] // mardi
        // Mardi 22 décembre 2026
        func at(_ h: Int, _ m: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: h, minute: m))!
        }
        #expect(RampPlanner.nextOccurrence(for: s, after: at(6, 0), calendar: calendar)?.alarm == at(7, 0))
        let next = try #require(RampPlanner.nextOccurrence(for: s, after: at(6, 45), calendar: calendar))
        #expect(calendar.component(.day, from: next.alarm) == 29)
        s.weekdays = []
        #expect(RampPlanner.nextOccurrence(for: s, after: at(6, 0), calendar: calendar) == nil)
    }
}
