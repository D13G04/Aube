import Foundation

/// Ce que l'écran annonce, d'après le réveil réellement en service.
struct WakeOutlook: Equatable {
    /// Prochaine pleine lumière.
    var next: Date?
    /// Pleine lumière supprimée parce que l'alarme Sommeil est désactivée.
    var skipped: Date?

    init(active: WakeSettings, now: Date, calendar: Calendar = .current) {
        next = RampPlanner.nextOccurrence(for: active, after: now, calendar: calendar)?.fullLight
        if active.source == .sleep, let alarm = active.skippedAlarm, alarm > now {
            skipped = calendar.date(byAdding: .minute, value: -active.leadMinutes, to: alarm)
        }
    }

    /// « demain à 07:00 », « mardi à 07:00 », ou « mardi 29 à 07:00 » à partir d'une semaine.
    static func text(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        "\(day(date, now: now, calendar: calendar)) à \(time(date, calendar: calendar))"
    }

    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return ClockTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0).text
    }

    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "aujourd’hui"
        case 1: return "demain"
        default:
            let style = Date.FormatStyle(locale: Locale(identifier: "fr"), calendar: calendar).weekday(.wide)
            return date.formatted(days < 7 ? style : style.day())
        }
    }
}
