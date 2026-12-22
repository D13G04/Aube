import Foundation

/// D'où vient l'heure de réveil.
enum TimeSource: String, Codable, CaseIterable {
    case manual
    /// Heure transmise par Raccourcis depuis la routine Sommeil.
    case sleep
}

struct ClockTime: Codable, Hashable {
    var hour: Int
    var minute: Int

    var minutes: Int { hour * 60 + minute }
    var text: String { String(format: "%02d:%02d", hour, minute) }

    init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    /// Accepte un nombre de minutes négatif ou supérieur à 24 h.
    init(minutes: Int) {
        let wrapped = ((minutes % 1440) + 1440) % 1440
        self.init(hour: wrapped / 60, minute: wrapped % 60)
    }
}

struct WakeSettings: Codable, Equatable {
    static let durationRange = 5...60
    static let brightnessRange = 10...100
    static let leadRange = 0...60

    var source: TimeSource = .manual
    var manualTime = ClockTime(hour: 7, minute: 0)
    /// Dernière heure reçue de la routine Sommeil.
    var sleepTime: ClockTime?
    /// Avance de la pleine lumière sur l'alarme Sommeil, en minutes.
    var leadMinutes = 0
    /// 1 = dimanche … 7 = samedi, comme `Calendar`.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var homeID: UUID?
    var lampIDs: Set<UUID> = []
    var durationMinutes = 30
    var finalBrightness = 80

    /// Heure de l'alarme ; `nil` si la routine Sommeil n'a encore rien transmis.
    var alarmTime: ClockTime? { source == .manual ? manualTime : sleepTime }

    var effectiveLead: Int { source == .sleep ? leadMinutes : 0 }

    /// Fin de la montée en minutes depuis minuit du jour de réveil.
    /// Négatif si elle tombe la veille.
    var fullLightMinutes: Int? { alarmTime.map { $0.minutes - effectiveLead } }

    /// Compare ce qui change réellement les automatisations.
    func programsSameWake(as other: WakeSettings) -> Bool {
        fullLightMinutes == other.fullLightMinutes
            && weekdays == other.weekdays
            && homeID == other.homeID
            && lampIDs == other.lampIDs
            && durationMinutes == other.durationMinutes
            && finalBrightness == other.finalBrightness
    }
}
