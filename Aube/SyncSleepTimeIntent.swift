import AppIntents

/// Action appelée par une automatisation Raccourcis, le soir, avec l'heure de l'alarme Sommeil.
struct SyncSleepTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Mettre à jour l’heure de réveil"
    static let description = IntentDescription("Transmet à Aube l’heure de l’alarme de ta routine Sommeil.")
    /// HomeKit exige que l'app soit à l'écran.
    static let openAppWhenRun = true

    @Parameter(title: "Heures", inclusiveRange: (0, 23)) var hour: Int
    @Parameter(title: "Minutes", inclusiveRange: (0, 59)) var minute: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Régler Aube sur \(\.$hour) h \(\.$minute)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await AppModel.shared.receiveSleepTime(ClockTime(hour: hour, minute: minute))
        return .result(dialog: "\(text)")
    }
}
