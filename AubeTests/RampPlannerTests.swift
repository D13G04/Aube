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

    private func mixed(duration: Int = 30) -> (WakeSettings, bedside: UUID, ceiling: UUID) {
        let bedside = UUID(), ceiling = UUID()
        var s = WakeSettings()
        s.lampIDs = [bedside, ceiling]
        s.daylightLampIDs = [ceiling]
        s.durationMinutes = duration
        return (s, bedside, ceiling)
    }

    /// Les lampes à toute heure gardent exactement leur montée ; celles de jour ont dix paliers de plus au maximum.
    @Test func daylightLampsGetTheirOwnShorterRamp() throws {
        for duration in WakeSettings.durationRange {
            for final in WakeSettings.brightnessRange {
                var (s, bedside, ceiling) = mixed(duration: duration)
                s.finalBrightness = final
                let steps = try #require(RampPlanner.schedule(for: s)), plan = try #require(RampPlanner.plan(for: s))
                var alone = s
                alone.lampIDs = [bedside]
                #expect(Array(plan.prefix(steps.count)) == RampPlanner.plan(for: alone))
                let day = plan.dropFirst(steps.count)
                #expect(day.count <= min(10, (steps.count + 1) / 2) && day.count >= 2)
                #expect(day.allSatisfy { $0.lampIDs == [ceiling] && $0.turnOn })
                #expect(day.last?.level == final && day.last?.triggers.last?.time == steps.last?.time)
                // Jamais au premier palier, où l'ordre entre les deux automatisations serait incertain.
                #expect(day.first?.triggers.first?.time == steps[1].time)
                alone.lampIDs = [ceiling]
                let only = try #require(RampPlanner.plan(for: alone))
                #expect(only.count <= 10 && only.first?.level == 1 && only.last?.level == final)
                #expect(only.first?.triggers.first?.time == steps[0].time)
            }
        }
    }

    @Test func daylightStepsJoinOrContinue() throws {
        let (s, bedside, ceiling) = mixed()
        let day = try #require(RampPlanner.plan(for: s)).filter { $0.lampIDs == [ceiling] }
        #expect(day.count == 10)
        #expect(day[0].triggers.map(\.condition) == [.allOff] && day[0].triggers[0].daylight == .untilSunset)
        for (previous, step) in zip(day, day.dropFirst()) {
            let gap = step.triggers[0].time.minutes - previous.triggers[0].time.minutes
            #expect(step.triggers.map(\.condition) == [.allOff, .allOnAtMost(step.level)])
            #expect(step.triggers.map(\.daylight) == [.justStarted(within: gap), .untilSunset])
        }
        for step in day {
            #expect(step.triggers.allSatisfy { $0.lampIDs == [ceiling] && $0.others == OtherLamps(lampIDs: [bedside], level: step.level) })
        }
    }

    /// Joue une matinée comme le ferait le concentrateur. `turnOff` éteint des lampes juste avant un palier.
    private func play(
        _ s: WakeSettings, sunrise: Int, reversed: Bool, turnOff: (minute: Int, lamps: Set<UUID>)? = nil
    ) throws -> (levels: [UUID: Int], firstLight: [UUID: Int]) {
        var levels: [UUID: Int] = [:], firstLight: [UUID: Int] = [:]
        let end = try #require(s.fullLightMinutes), plan = try #require(RampPlanner.plan(for: s))
        for minute in (end - s.durationMinutes)...end {
            if let turnOff, turnOff.minute == minute { for lamp in turnOff.lamps { levels[lamp] = nil } }
            for scene in reversed ? plan.reversed() : plan {
                for spec in scene.triggers where spec.time == ClockTime(minutes: minute) {
                    func onAtMost(_ lamps: Set<UUID>, _ level: Int) -> Bool { lamps.allSatisfy { levels[$0].map { $0 <= level } ?? false } }
                    let own = switch spec.condition {
                    case .allOff: spec.lampIDs.allSatisfy { levels[$0] == nil }
                    case .allOnAtMost(let level): onAtMost(spec.lampIDs, level)
                    }
                    let others = spec.others.map { onAtMost($0.lampIDs, $0.level) } ?? true
                    let now = spec.time.minutes, day = sunrise + Daylight.margin
                    let light = switch spec.daylight {
                    case nil: true
                    case .untilSunset?: (day...(20 * 60)).contains(now)
                    case .justStarted(let minutes)?: (day..<(day + minutes)).contains(now)
                    }
                    guard own, others, light else { continue }
                    for lamp in scene.lampIDs { levels[lamp] = scene.level; firstLight[lamp] = firstLight[lamp] ?? minute }
                }
            }
        }
        return (levels, firstLight)
    }

    @Test(arguments: [false, true]) func aCeilingLampFollowsTheSun(reversed: Bool) throws {
        let (s, bedside, ceiling) = mixed() // montée de 06:30 à 07:00
        // Nuit pendant toute la montée : le plafonnier reste éteint, la lampe de chevet n'est pas gênée.
        var result = try play(s, sunrise: 7 * 60 + 1, reversed: reversed)
        #expect(result.levels == [bedside: 80])
        // Quelle que soit la minute où il fait jour, le plafonnier rejoint et finit au maximum.
        for day in 300...420 {
            result = try play(s, sunrise: day - Daylight.margin, reversed: reversed)
            #expect(result.levels == [bedside: 80, ceiling: 80], "jour à \(day)")
            let joined = try #require(result.firstLight[ceiling])
            #expect(joined >= day && joined > 390 && joined - max(day, 390) <= 4, "jour à \(day)")
        }
        // Après minuit seulement : une montée commencée la veille se passe de nuit.
        var late = s
        late.manualTime = ClockTime(hour: 0, minute: 10)
        #expect(try play(late, sunrise: 6 * 60, reversed: reversed).levels == [bedside: 80])
    }

    /// Exemple de l'utilisateur : réveil à 08:30, montée dès 08:00, lever à 08:15. Le plafonnier s'allume au palier
    /// suivant (08:17), pas à 08:00.
    @Test(arguments: [false, true]) func theCeilingLampJoinsAfterSunriseNotAtTheStart(reversed: Bool) throws {
        var (s, bedside, ceiling) = mixed()
        s.manualTime = ClockTime(hour: 8, minute: 30)
        let result = try play(s, sunrise: 8 * 60 + 15 - Daylight.margin, reversed: reversed)
        #expect(result.firstLight == [bedside: 8 * 60, ceiling: 8 * 60 + 17])
        #expect(result.levels == [bedside: 80, ceiling: 80])
    }

    @Test(arguments: [false, true]) func turningALampOffIsRespected(reversed: Bool) throws {
        let (s, bedside, ceiling) = mixed()
        for day in [300, 400] {
            // Le plafonnier éteint le reste ; la lampe de chevet continue.
            var result = try play(s, sunrise: day - Daylight.margin, reversed: reversed, turnOff: (410, [ceiling]))
            #expect(result.levels == [bedside: 80])
            // La lampe de chevet éteinte arrête tout : le plafonnier ne monte plus.
            result = try play(s, sunrise: day - Daylight.margin, reversed: reversed, turnOff: (410, [bedside]))
            let stopped = try #require(result.levels[ceiling])
            #expect(result.levels[bedside] == nil && stopped < 80)
        }
    }

    @Test func daylightLampsAloneFollowTheSun() throws {
        var (s, _, ceiling) = mixed()
        s.lampIDs = [ceiling]
        #expect(try #require(RampPlanner.plan(for: s)).flatMap(\.triggers).allSatisfy { $0.others == nil })
        #expect(try play(s, sunrise: 7 * 60 + 1, reversed: false).levels.isEmpty)
        for day in 300...420 {
            #expect(try play(s, sunrise: day - Daylight.margin, reversed: false).levels == [ceiling: 80], "jour à \(day)")
        }
        #expect(try play(s, sunrise: 300, reversed: false, turnOff: (410, [ceiling])).levels.isEmpty)
    }

    /// Même exemple avec une heure choisie, comparée à chaque palier et non au réveil.
    @Test(arguments: [false, true]) func aChosenTimeReplacesTheSun(reversed: Bool) throws {
        var (s, bedside, ceiling) = mixed()
        s.manualTime = ClockTime(hour: 8, minute: 30)
        s.daylightStartTime = ClockTime(hour: 8, minute: 15)
        let day = try #require(RampPlanner.plan(for: s)).filter { $0.lampIDs == [ceiling] }
        // Aucune condition de soleil : un palier rejoint, les autres continuent.
        #expect(day.flatMap(\.triggers).allSatisfy { $0.daylight == nil && $0.others?.lampIDs == [bedside] })
        #expect(day.first?.triggers.map(\.condition) == [.allOff])
        #expect(day.dropFirst().allSatisfy { $0.triggers.map(\.condition) == [.allOnAtMost($0.level)] })
        for sunrise in [5 * 60, 12 * 60] {
            let result = try play(s, sunrise: sunrise, reversed: reversed)
            #expect(result.firstLight == [bedside: 8 * 60, ceiling: 8 * 60 + 16])
            #expect(result.levels == [bedside: 80, ceiling: 80])
        }
        // Éteindre le plafonnier n'arrête que lui ; éteindre l'autre lampe arrête tout.
        #expect(try play(s, sunrise: 300, reversed: reversed, turnOff: (505, [ceiling])).levels == [bedside: 80])
        let stopped = try play(s, sunrise: 300, reversed: reversed, turnOff: (505, [bedside])).levels
        #expect(stopped[bedside] == nil && stopped.values.allSatisfy { $0 < 80 })
        // Retour au lever du soleil.
        s.daylightStartTime = nil
        #expect(try play(s, sunrise: 12 * 60, reversed: reversed).levels == [bedside: 80])
    }

    @Test func everyChosenTimeIsRespected() throws {
        for duration in [5, 30, 60] {
            for alone in [false, true] {
                var (s, bedside, ceiling) = mixed(duration: duration) // fin à 07:00
                if alone { s.lampIDs = [ceiling] }
                for time in 330...430 {
                    s.daylightStartTime = ClockTime(minutes: time)
                    let steps = try #require(RampPlanner.schedule(for: s)).dropFirst(alone ? 0 : 1)
                    let result = try play(s, sunrise: 0, reversed: false)
                    #expect(result.firstLight[ceiling] == steps.first { $0.minute >= time }?.minute, "heure \(time)")
                    #expect(result.levels[ceiling] == (time <= 420 ? 80 : nil) && result.levels[bedside] == (alone ? nil : 80))
                    #expect(s.daylightComesTooLate == (time > 420) && s.allLampsWait == (alone && time > 420))
                }
            }
        }
    }

    @Test func aChosenTimeIsOnTheWakeDay() throws {
        var (s, bedside, ceiling) = mixed()
        s.daylightStartTime = ClockTime(hour: 0, minute: 5)
        s.manualTime = ClockTime(hour: 0, minute: 20) // montée dès 23:50 la veille
        #expect(try #require(play(s, sunrise: 0, reversed: false).firstLight[ceiling]) == 6)
        s.daylightStartTime = ClockTime(hour: 8, minute: 0)
        #expect(try #require(RampPlanner.plan(for: s)).allSatisfy { $0.lampIDs == [bedside] })
        // Sans lampe de jour choisie, l'heure ne compte pas.
        var other = s
        other.daylightStartTime = nil
        #expect(!s.programsSameWake(as: other))
        s.lampIDs = [bedside]
        other.lampIDs = [bedside]
        #expect(s.programsSameWake(as: other))
    }

    /// Bornes demandées à HomeKit : « lever <= maintenant » ET fin. Jamais de OU, qui serait toujours vrai.
    @Test func homeKitGetsBothEndsOfTheDaylightWindow() throws {
        for (window, end) in [(Daylight.untilSunset, "sunset > now()"), (.justStarted(within: 3), "sunrise > now()")] {
            let texts = HomeKitService.predicates(for: window).map(\.predicateFormat)
            try #require(texts.count == 2)
            #expect(texts[0].contains("sunrise <= now()") && texts[0].contains("Minute: 0"))
            #expect(texts[1].contains(end) && texts[1].contains(window == .untilSunset ? "Minute: 0" : "Minute: -3"))
            #expect(texts.allSatisfy { !$0.contains(" OR ") })
        }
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
