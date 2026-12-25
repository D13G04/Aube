import Foundation

struct RampStep: Equatable {
    /// Minutes écoulées depuis le début de la montée.
    var offset: Int
    /// Luminosité en pour cent.
    var level: Int
}

/// Un palier placé dans la semaine.
struct ScheduledStep: Equatable {
    /// Depuis minuit du jour du réveil ; négatif la veille.
    var minute: Int
    var time: ClockTime
    var weekdays: Set<Int>
    var level: Int
    var isFirst: Bool
}

enum RampPlanner {
    /// Chaque palier coûte une scène et une automatisation dans Maison, dont le nombre est limité.
    static let maxSteps = 20

    /// De 1 % à `finalBrightness`, le dernier palier tombant exactement à `durationMinutes`.
    /// Courbe quadratique : l'œil perçoit bien mieux les écarts à faible lumière.
    static func steps(durationMinutes: Int, finalBrightness: Int) -> [RampStep] {
        let duration = max(1, durationMinutes)
        let final = min(100, max(2, finalBrightness))
        let intervals = min(maxSteps - 1, duration, final - 1)
        var previous = 0
        return (0...intervals).map { index in
            let x = Double(index) / Double(intervals)
            let ideal = Int((1 + Double(final - 1) * x * x).rounded())
            // Strictement croissant, en gardant 1 % disponible par palier restant.
            let level = min(max(ideal, previous + 1), final - (intervals - index))
            previous = level
            let offset = Int((Double(index * duration) / Double(intervals)).rounded())
            return RampStep(offset: offset, level: level)
        }
    }

    /// `nil` tant que l'heure n'est pas connue.
    static func schedule(for settings: WakeSettings) -> [ScheduledStep]? {
        guard let end = settings.fullLightMinutes else { return nil }
        let start = end - settings.durationMinutes
        return steps(durationMinutes: settings.durationMinutes, finalBrightness: settings.finalBrightness)
            .enumerated()
            .map { index, step in
                let minute = start + step.offset
                let dayShift = Int((Double(minute) / 1440).rounded(.down))
                return ScheduledStep(
                    minute: minute,
                    time: ClockTime(minutes: minute),
                    weekdays: Set(settings.programmedWeekdays.map { shift(weekday: $0, by: dayShift) }),
                    level: step.level,
                    isFirst: index == 0
                )
            }
    }

    /// Tout ce qu'il faut créer dans Maison ; `nil` tant que l'heure n'est pas connue.
    /// Les lampes à toute heure d'abord, puis celles qui attendent le jour.
    static func plan(for settings: WakeSettings) -> [PlannedScene]? {
        guard let steps = schedule(for: settings) else { return nil }
        let anytime = settings.anytimeLamps, daylight = settings.daylightLamps
        var scenes: [PlannedScene] = []
        if !anytime.isEmpty {
            scenes += steps.map { step in
                PlannedScene(lampIDs: anytime, level: step.level, turnOn: step.isFirst, triggers: [TriggerSpec(
                    time: step.time, weekdays: step.weekdays, lampIDs: anytime,
                    condition: step.isFirst ? .allOff : .allOnAtMost(step.level))])
            }
        }
        if !daylight.isEmpty {
            scenes += daylightScenes(steps, lamps: daylight, others: anytime, startTime: settings.daylightStartTime)
        }
        return scenes
    }

    /// Les lampes de jour suivent un palier sur deux, pour limiter le nombre de scènes.
    /// Au lever du soleil, chacun a deux automatisations : rejoindre la montée quand le jour vient d'arriver, ou la continuer.
    /// À une heure choisie, connue d'avance, seuls les paliers à partir de cette heure existent : le premier rejoint,
    /// les suivants continuent.
    private static func daylightScenes(
        _ steps: [ScheduledStep], lamps: Set<UUID>, others: Set<UUID>, startTime: ClockTime?
    ) -> [PlannedScene] {
        // Au premier palier, les autres lampes s'allument au même instant : l'ordre serait incertain.
        guard let first = steps.indices.first(where: {
            ($0 > 0 || others.isEmpty) && steps[$0].minute >= startTime?.minutes ?? .min
        }) else { return [] }
        let indices = halfOfIndices(from: first, through: steps.count - 1)
        let followsSun = startTime == nil
        return indices.enumerated().map { position, index in
            let step = steps[index]
            func trigger(_ condition: StepCondition, _ window: Daylight) -> TriggerSpec {
                TriggerSpec(time: step.time, weekdays: step.weekdays, lampIDs: lamps, condition: condition,
                            others: others.isEmpty ? nil : OtherLamps(lampIDs: others, level: step.level),
                            daylight: followsSun ? window : nil)
            }
            var triggers: [TriggerSpec] = []
            if position == 0 {
                triggers = [trigger(.allOff, .untilSunset)]
            } else {
                if followsSun {
                    // Fenêtre limitée à l'écart entre deux paliers : ne rallume pas une lampe que l'utilisateur vient d'éteindre.
                    triggers.append(trigger(.allOff, .justStarted(within: step.minute - steps[indices[position - 1]].minute)))
                }
                triggers.append(trigger(.allOnAtMost(step.level), .untilSunset))
            }
            return PlannedScene(lampIDs: lamps, level: step.level, turnOn: true, triggers: triggers)
        }
    }

    /// Un indice sur deux au plus, bien répartis, premier et dernier compris.
    private static func halfOfIndices(from first: Int, through last: Int) -> [Int] {
        guard last > first else { return [last] }
        let intervals = max(1, (last - first + 2) / 2 - 1)
        return (0...intervals).map { first + ($0 * (last - first)) / intervals }
    }

    static func shift(weekday: Int, by days: Int) -> Int {
        (((weekday - 1 + days) % 7) + 7) % 7 + 1
    }

    struct Occurrence: Equatable {
        var start: Date
        var fullLight: Date
        var alarm: Date
    }

    /// Prochaine montée complète : une montée déjà commencée ne compte pas.
    static func nextOccurrence(for settings: WakeSettings, after now: Date, calendar: Calendar = .current) -> Occurrence? {
        occurrences(for: settings, from: now, calendar: calendar).first { $0.start > now }
    }

    /// Montée dont le départ est passé mais pas la fin. Programmée maintenant, elle n'aurait pas lieu :
    /// sans le premier palier, les suivants attendent des lampes allumées.
    static func missedOccurrence(for settings: WakeSettings, at now: Date, calendar: Calendar = .current) -> Occurrence? {
        occurrences(for: settings, from: now, calendar: calendar).first { $0.start <= now && now < $0.alarm }
    }

    private static func occurrences(for settings: WakeSettings, from now: Date, calendar: Calendar) -> [Occurrence] {
        guard let alarmTime = settings.alarmTime else { return [] }
        let today = calendar.startOfDay(for: now)
        return (0...8).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  settings.weekdays.contains(calendar.component(.weekday, from: day)),
                  let alarm = calendar.date(bySettingHour: alarmTime.hour, minute: alarmTime.minute, second: 0, of: day),
                  let full = calendar.date(byAdding: .minute, value: -settings.effectiveLead, to: alarm),
                  let start = calendar.date(byAdding: .minute, value: -settings.durationMinutes, to: full)
            else { return nil }
            if settings.source == .sleep, let skipped = settings.skippedAlarm, calendar.isDate(skipped, inSameDayAs: day) { return nil }
            return Occurrence(start: start, fullLight: full, alarm: alarm)
        }
    }
}
