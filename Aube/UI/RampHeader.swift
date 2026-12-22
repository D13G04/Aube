import SwiftUI

/// Le prochain réveil et ses vrais paliers : chaque barre est une étape envoyée à Maison.
struct RampHeader: View {
    let model: AppModel
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize = 56
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 20

    private var steps: [RampStep] {
        RampPlanner.steps(durationMinutes: model.draft.durationMinutes, finalBrightness: model.draft.finalBrightness)
    }

    var body: some View {
        // « Demain » et l'heure du prochain réveil changent avec le temps.
        TimelineView(.everyMinute) { context in
            let status = status(now: context.date)
            VStack(alignment: .leading, spacing: 4) {
                if let fullLight {
                    Text(fullLight)
                        .font(.system(size: min(timeSize, 84), weight: .light, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                } else {
                    Text("Heure à récupérer").font(.title.weight(.medium))
                }
                ForEach(status, id: \.text) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: line.icon).imageScale(.small).frame(width: iconWidth)
                        Text(line.text)
                    }
                    .font(.subheadline.weight(line.isStrong ? .semibold : .regular))
                }
                .foregroundStyle(.white.opacity(0.9))
                chart.padding(.top, 16)
                if let start, let fullLight {
                    HStack {
                        Text(start)
                        Spacer()
                        Text(fullLight)
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8))
                }
            }
            .foregroundStyle(.white)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.sky, in: .rect(cornerRadius: 24))
            .accessibilityElement()
            .accessibilityLabel(summary)
            .accessibilityValue(status.map(\.text).joined(separator: ". "))
        }
    }

    /// Barres de même largeur : l'écart réel entre deux paliers (1 ou 2 min, arrondi) n'apprend rien.
    private var chart: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(steps, id: \.offset) { step in
                let level = Double(step.level) / 100
                UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                    .fill(Theme.coral.mix(with: Theme.glow, by: level))
                    .opacity(isReached(step.level) ? 1 : 0.35)
                    .frame(height: max(3, 96 * level))
            }
        }
        .frame(height: 96, alignment: .bottom)
    }

    private func isReached(_ level: Int) -> Bool {
        if case .testing(let current) = model.activity { return level <= current }
        return fullLight != nil
    }

    private var fullLight: String? { model.draft.fullLightMinutes.map { ClockTime(minutes: $0).text } }
    private var start: String? { model.draft.fullLightMinutes.map { ClockTime(minutes: $0 - model.draft.durationMinutes).text } }

    private var summary: String {
        guard let start, let fullLight else { return "Heure du réveil à récupérer" }
        return "Pleine lumière à \(fullLight), montée dès \(start)"
    }

    private struct Line { var text: String; var icon: String; var isStrong = false }

    private func status(now: Date) -> [Line] {
        guard let outlook = model.outlook(now: now) else { return [Line(text: "Pas encore programmé", icon: "circle.dashed")] }
        var lines: [Line] = []
        if model.hasUnsavedChanges { lines.append(Line(text: "Modifications pas encore enregistrées", icon: "pencil", isStrong: true)) }
        if let skipped = outlook.skipped {
            lines.append(Line(text: "Pas de lumière \(WakeOutlook.day(skipped, now: now)) : alarme désactivée", icon: "moon.zzz.fill", isStrong: true))
        }
        if let next = outlook.next.map({ WakeOutlook.text($0, now: now) }) {
            lines.append(Line(text: model.hasUnsavedChanges ? "En service : \(next)" : "Prochaine lumière : \(next)", icon: "sun.horizon.fill"))
        }
        return lines
    }
}
