import Foundation

struct RampStep: Equatable {
    /// Minutes écoulées depuis le début de la montée.
    var offset: Int
    /// Luminosité en pour cent.
    var level: Int
}

/// Un palier placé dans la semaine.
struct ScheduledStep: Equatable {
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
                    time: ClockTime(minutes: minute),
                    weekdays: Set(settings.programmedWeekdays.map { shift(weekday: $0, by: dayShift) }),
                    level: step.level,
                    isFirst: index == 0
                )
            }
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
