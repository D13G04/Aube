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

    var source: TimeSource = .manual
    var manualTime = ClockTime(hour: 7, minute: 0)
    /// Dernière heure reçue de la routine Sommeil.
    var sleepTime: ClockTime?
    /// État reçu avec cette heure ; `nil` pour des réglages enregistrés avant l'ajout de ce champ.
    var sleepAlarmIsOn: Bool?
    /// Alarme Sommeil désactivée par l'utilisateur : pas de lumière ce jour-là.
    var skippedAlarm: Date?
    /// Ancien réglage « Avance », absent de l'écran. Reste lu : un réveil programmé avant sa
    /// suppression l'applique encore dans Maison. Voir `mergingLead()`.
    var leadMinutes = 0
    /// 1 = dimanche … 7 = samedi, comme `Calendar`.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var homeID: UUID?
    var lampIDs: Set<UUID> = []
    /// Lampes trop fortes dans le noir : allumées seulement quand il fait jour.
    /// Optionnel : absent des anciennes données. Garde aussi le choix d'une lampe décochée.
    var daylightLampIDs: Set<UUID>?
    /// Heure choisie par l'utilisateur à la place du lever du soleil, pour toutes ces lampes, le jour du réveil.
    /// `nil` : lever du soleil. Optionnel : absent des anciennes données.
    var daylightStartTime: ClockTime?
    /// Minutes entre le début de la lumière et le réveil, où elle est au maximum.
    var durationMinutes = 30
    var finalBrightness = 80

    /// Heure de l'alarme ; `nil` si la routine Sommeil n'a encore rien transmis.
    var alarmTime: ClockTime? { source == .manual ? manualTime : sleepTime }

    /// Dernière alarme reçue, telle quelle : sans rapport avec les jours choisis.
    var lastAlarmText: String {
        guard let sleepTime else { return "Aucune" }
        // Avant `sleepAlarmIsOn`, seul un jour ignoré prouvait que l'alarme était désactivée.
        switch sleepAlarmIsOn ?? (skippedAlarm == nil ? nil : false) {
        case true?: return "\(sleepTime.text), activée"
        case false?: return "\(sleepTime.text), désactivée"
        case nil: return sleepTime.text
        }
    }

    var effectiveLead: Int { source == .sleep ? leadMinutes : 0 }

    /// Fin de la montée en minutes depuis minuit du jour de réveil.
    /// Négatif si elle tombe la veille.
    var fullLightMinutes: Int? { alarmTime.map { $0.minutes - effectiveLead } }

    /// Jours envoyés à Maison. Le jour ignoré est retiré, puis rétabli à la première occasion
    /// après l'alarme : un oubli n'aurait d'effet que la semaine suivante.
    var programmedWeekdays: Set<Int> {
        guard source == .sleep, let skippedAlarm else { return weekdays }
        return weekdays.subtracting([Calendar.current.component(.weekday, from: skippedAlarm)])
    }

    /// Lampes choisies qui attendent le jour.
    var daylightLamps: Set<UUID> { lampIDs.intersection(daylightLampIDs ?? []) }
    /// Lampes choisies utilisées à toute heure.
    var anytimeLamps: Set<UUID> { lampIDs.subtracting(daylightLampIDs ?? []) }

    /// L'heure choisie tombe après la fin de la montée : les lampes de jour restent éteintes.
    var daylightComesTooLate: Bool {
        guard let daylightStartTime, let fullLightMinutes, !daylightLamps.isEmpty else { return false }
        return daylightStartTime.minutes > fullLightMinutes
    }

    /// Aucune lampe choisie ne s'allumerait.
    var allLampsWait: Bool { !lampIDs.isEmpty && anytimeLamps.isEmpty && daylightComesTooLate }

    /// Réglages après réception de l'état de l'alarme Sommeil.
    func receiving(_ time: ClockTime, isOn: Bool, now: Date, calendar: Calendar = .current) -> WakeSettings {
        var result = self
        result.sleepTime = time
        result.sleepAlarmIsOn = isOn
        result.skippedAlarm = nil
        guard !isOn, let alarm = calendar.nextDate(
            after: now, matching: DateComponents(hour: time.hour, minute: time.minute), matchingPolicy: .nextTime)
        else { return result }
        // Seule l'alarme des prochaines 24 h est concernée : ne pas couper lundi un vendredi soir.
        let start = alarm.addingTimeInterval(-Double(result.durationMinutes + leadMinutes) * 60)
        if weekdays.contains(calendar.component(.weekday, from: alarm)), start > now { result.skippedAlarm = alarm }
        return result
    }

    /// Réunit l'ancienne avance et la durée : la lumière commence à la même heure, dans la limite permise.
    func mergingLead() -> WakeSettings {
        var result = self
        result.durationMinutes = min(durationMinutes + effectiveLead, Self.durationRange.upperBound)
        result.leadMinutes = 0
        return result
    }

    /// Oublie un jour ignoré déjà passé.
    func clearingExpiredSkip(now: Date) -> WakeSettings {
        var result = self
        if let skippedAlarm, skippedAlarm <= now { result.skippedAlarm = nil }
        return result
    }

    /// Compare ce qui change réellement les automatisations.
    func programsSameWake(as other: WakeSettings) -> Bool {
        fullLightMinutes == other.fullLightMinutes
            && programmedWeekdays == other.programmedWeekdays
            && homeID == other.homeID
            && lampIDs == other.lampIDs
            // Même sans effet aujourd'hui : l'heure reçue de Sommeil s'applique aux réglages enregistrés.
            && daylightLamps == other.daylightLamps
            && (daylightLamps.isEmpty || daylightStartTime == other.daylightStartTime)
            && durationMinutes == other.durationMinutes
            && finalBrightness == other.finalBrightness
    }
}
