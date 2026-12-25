import SwiftUI

/// Ce que dit l'en-tête : heures, état du réveil et palier en cours. Affiché par `SunriseHeader`.
struct WakeSummary {
    let model: AppModel

    struct Line { var text: String; var icon: String; var isStrong = false }

    var steps: [RampStep] {
        RampPlanner.steps(durationMinutes: model.draft.durationMinutes, finalBrightness: model.draft.finalBrightness)
    }

    /// Palier où se trouve le soleil ; -1 tant que l'heure est inconnue.
    func currentIndex(in steps: [RampStep]) -> Int {
        if case .testing(let level) = model.activity { return max(0, steps.lastIndex { $0.level <= level } ?? 0) }
        return fullLight == nil ? -1 : steps.count - 1
    }

    var isTesting: Bool { if case .testing = model.activity { true } else { false } }

    var fullLight: String? { model.draft.fullLightMinutes.map { ClockTime(minutes: $0).text } }
    var start: String? { model.draft.fullLightMinutes.map { ClockTime(minutes: $0 - model.draft.durationMinutes).text } }

    var spoken: String {
        guard let start, let fullLight else { return "Heure du réveil à récupérer" }
        return "Pleine lumière à \(fullLight), montée dès \(start)"
    }

    /// Seulement avant d'enregistrer : ensuite, une montée commencée est peut-être bien en cours.
    private func tooLate(now: Date) -> [Line] {
        guard let missed = RampPlanner.missedOccurrence(for: model.draft, at: now) else { return [] }
        return [Line(text: "Trop tard : la montée devait commencer à \(WakeOutlook.time(missed.start))", icon: "exclamationmark.triangle.fill", isStrong: true)]
    }

    func status(now: Date) -> [Line] {
        guard let outlook = model.outlook(now: now) else { return [Line(text: "Pas encore programmé", icon: "circle.dashed")] + tooLate(now: now) }
        var lines: [Line] = []
        if model.hasUnsavedChanges {
            lines.append(Line(text: "Modifications pas encore enregistrées", icon: "pencil", isStrong: true))
            lines += tooLate(now: now)
        }
        if let skipped = outlook.skipped {
            lines.append(Line(text: "Pas de lumière \(WakeOutlook.day(skipped, now: now)) : alarme désactivée", icon: "moon.zzz.fill", isStrong: true))
        }
        if let date = outlook.next {
            // L'heure n'est répétée que si elle diffère de la grande heure (réglages pas encore enregistrés).
            let next = WakeOutlook.time(date) == fullLight ? WakeOutlook.day(date, now: now) : WakeOutlook.text(date, now: now)
            lines.append(Line(text: model.hasUnsavedChanges ? "En service : \(next)" : "Prochaine lumière : \(next)", icon: "sun.horizon.fill"))
        }
        return lines
    }
}

/// La grande heure et les lignes d'état.
struct WakeHeading: View {
    let fullLight: String?
    let status: [WakeSummary.Line]
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize = 84

    var body: some View {
        VStack(spacing: 6) {
            if let fullLight {
                Text(fullLight)
                    .font(.system(size: min(timeSize, 108), weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
            } else {
                Text("Heure à récupérer").font(.largeTitle.weight(.light)).padding(.vertical, 20)
            }
            ForEach(status, id: \.text) { line in
                Text("\(Image(systemName: line.icon))  \(line.text)")
                    .font(.subheadline.weight(line.isStrong ? .semibold : .regular))
            }
        }
    }
}
