import SwiftUI

/// Le prochain réveil, posé à même le ciel. Chaque barre est un palier envoyé à Maison ;
/// le soleil attend au sommet, et gravit la montée pendant l'essai.
struct RampHeader: View {
    let model: AppModel
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize = 84
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let chartHeight: CGFloat = 110
    private static let sunSize: CGFloat = 30

    private var steps: [RampStep] {
        RampPlanner.steps(durationMinutes: model.draft.durationMinutes, finalBrightness: model.draft.finalBrightness)
    }

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(spacing: 16) { wake; tryButton }
        } else {
            // Entre les deux heures, sous les barres que le soleil va gravir.
            wake.overlay(alignment: .bottom) { tryButton }
        }
    }

    /// L'arrêt se trouve dans la capsule du bas : ce bouton s'efface pendant l'essai.
    private var tryButton: some View {
        Button { model.startTest() } label: {
            Label("Essayer", systemImage: "play.fill")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .glass(.capsule, interactive: true)
                .contentShape([.interaction, .accessibility], .capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.ink)
        .disabled(model.isBusy || model.draft.lampIDs.isEmpty)
        .opacity(model.isBusy ? 0 : 1)
        .accessibilityLabel("Essayer la montée en une minute")
        .accessibilityHint("Tes lampes s’allument, puis reviennent à leur état.")
    }

    private var wake: some View {
        // « Demain » et l'heure du prochain réveil changent avec le temps.
        TimelineView(.everyMinute) { context in
            let status = status(now: context.date)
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
                chart.padding(.top, 4).zIndex(-1) // le halo passe derrière les textes
                HStack {
                    if let start, let fullLight {
                        Text(start)
                        Spacer()
                        Text(fullLight)
                    }
                }
                .font(.footnote)
                .monospacedDigit()
                .frame(minHeight: 52, alignment: .top)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .contentShape(.accessibility, .rect) // sans le halo du soleil
            .accessibilityElement()
            .accessibilityLabel(summary)
            .accessibilityValue(status.map(\.text).joined(separator: ". "))
        }
    }

    /// Barres de même largeur : l'écart réel entre deux paliers (1 ou 2 min, arrondi) n'apprend rien.
    private var chart: some View {
        let steps = steps
        let current = currentIndex(in: steps)
        return HStack(alignment: .bottom, spacing: 5) {
            ForEach(steps.indices, id: \.self) { i in
                let level = Double(steps[i].level) / 100
                Capsule()
                    .fill(LinearGradient(colors: [Theme.coral.mix(with: Theme.glow, by: level), Theme.coral.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                    .opacity(i <= current ? 1 : 0.3)
                    .frame(height: barHeight(steps[i]))
            }
        }
        .frame(height: Self.chartHeight + Self.sunSize + 8, alignment: .bottom)
        .overlay {
            GeometryReader { geo in
                if current >= 0 {
                    let slot = (geo.size.width + 5) / CGFloat(steps.count)
                    sun(level: Double(steps[current].level) / 100)
                        .position(
                            x: slot * (CGFloat(current) + 0.5) - 2.5,
                            y: geo.size.height - barHeight(steps[current]) - Self.sunSize / 2 - 6
                        )
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.8), value: current)
        .animation(reduceMotion ? nil : .smooth, value: model.draft.finalBrightness)
    }

    private func sun(level: Double) -> some View {
        Circle()
            .fill(RadialGradient(colors: [Theme.glow, Theme.peach, Theme.coral], center: .center, startRadius: 0, endRadius: Self.sunSize * 0.75))
            .frame(width: Self.sunSize, height: Self.sunSize)
            .background {
                Circle()
                    .fill(RadialGradient(colors: [Theme.glow.opacity(0.35 + 0.5 * level), Theme.peach.opacity(0)], center: .center, startRadius: 0, endRadius: 40 + 80 * level))
                    .frame(width: 260, height: 260)
            }
    }

    private func barHeight(_ step: RampStep) -> CGFloat { max(5, Self.chartHeight * CGFloat(step.level) / 100) }

    /// Palier où se trouve le soleil ; -1 tant que l'heure est inconnue.
    private func currentIndex(in steps: [RampStep]) -> Int {
        if case .testing(let level) = model.activity { return max(0, steps.lastIndex { $0.level <= level } ?? 0) }
        return fullLight == nil ? -1 : steps.count - 1
    }

    private var fullLight: String? { model.draft.fullLightMinutes.map { ClockTime(minutes: $0).text } }
    private var start: String? { model.draft.fullLightMinutes.map { ClockTime(minutes: $0 - model.draft.durationMinutes).text } }

    private var summary: String {
        guard let start, let fullLight else { return "Heure du réveil à récupérer" }
        return "Pleine lumière à \(fullLight), montée dès \(start)"
    }

    private struct Line { var text: String; var icon: String; var isStrong = false }

    /// Seulement avant d'enregistrer : ensuite, une montée commencée est peut-être bien en cours.
    private func tooLate(now: Date) -> [Line] {
        guard let missed = RampPlanner.missedOccurrence(for: model.draft, at: now) else { return [] }
        return [Line(text: "Trop tard : la montée devait commencer à \(WakeOutlook.time(missed.start))", icon: "exclamationmark.triangle.fill", isStrong: true)]
    }

    private func status(now: Date) -> [Line] {
        guard let outlook = model.outlook(now: now) else { return [Line(text: "Pas encore programmé", icon: "circle.dashed")] + tooLate(now: now) }
        var lines: [Line] = []
        if model.hasUnsavedChanges {
            lines.append(Line(text: "Modifications pas encore enregistrées", icon: "pencil", isStrong: true))
            lines += tooLate(now: now)
        }
        if let skipped = outlook.skipped {
            lines.append(Line(text: "Pas de lumière \(WakeOutlook.day(skipped, now: now)) : alarme désactivée", icon: "moon.zzz.fill", isStrong: true))
        }
        if let next = outlook.next.map({ WakeOutlook.text($0, now: now) }) {
            lines.append(Line(text: model.hasUnsavedChanges ? "En service : \(next)" : "Prochaine lumière : \(next)", icon: "sun.horizon.fill"))
        }
        return lines
    }
}
