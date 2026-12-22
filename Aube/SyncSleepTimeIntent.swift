import AppIntents

/// Action appelée par une automatisation Raccourcis, le soir, avec l'heure de l'alarme Sommeil.
struct SyncSleepTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Mettre à jour l’heure de réveil"
    static let description = IntentDescription("Transmet à Aube l’heure de l’alarme de ta routine Sommeil.")
    /// HomeKit exige que l'app soit à l'écran. Avant iOS 26, elle s'ouvre donc toujours ;
    /// ensuite, seulement si le réveil doit changer.
    static let openAppWhenRun = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @Parameter(title: "Heures", inclusiveRange: (0, 23)) var hour: Int
    @Parameter(title: "Minutes", inclusiveRange: (0, 59)) var minute: Int
    @Parameter(title: "Réveil activé", default: true) var isOn: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Régler Aube sur \(\.$hour) h \(\.$minute), réveil activé : \(\.$isOn)")
    }

    /// Sans message de réussite : Raccourcis l'afficherait à chaque fermeture d'Horloge. Les erreurs restent signalées.
    @MainActor
    func perform() async throws -> some IntentResult {
        let model = AppModel.shared
        let time = ClockTime(hour: hour, minute: minute)
        guard let settings = try model.recordSleepAlarm(time, isOn: isOn) else { return .result() }
        if #available(iOS 26.0, *) { try await continueInForeground(alwaysConfirm: false) }
        try await model.applySleepAlarm(settings)
        return .result()
    }
}
