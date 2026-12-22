import SwiftUI

/// Le prochain réveil et ses vrais paliers : chaque barre est une étape envoyée à Maison.
struct RampHeader: View {
    let model: AppModel

    private var steps: [RampStep] {
        RampPlanner.steps(durationMinutes: model.draft.durationMinutes, finalBrightness: model.draft.finalBrightness)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(timeText)
                .font(.system(size: 56, weight: .light, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
            // L'heure de fin des lampes en service, réévaluée chaque minute.
            TimelineView(.everyMinute) { context in
                Text(status(now: context.date)).font(.subheadline).foregroundStyle(.white.opacity(0.85))
            }
            chart.padding(.top, 16)
            HStack {
                Text(startText)
                Spacer()
                Text(timeText)
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sky, in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        GeometryReader { geo in
            let items = steps
            let total = CGFloat(items.last?.offset ?? 1) + 1
            ZStack(alignment: .bottomLeading) {
                ForEach(items.indices, id: \.self) { i in
                    let start = CGFloat(items[i].offset)
                    let end = i + 1 < items.count ? CGFloat(items[i + 1].offset) : total
                    let level = Double(items[i].level) / 100
                    Rectangle()
                        .fill(Theme.coral.mix(with: Theme.glow, by: level))
                        .opacity(isReached(items[i].level) ? 1 : 0.35)
                        .frame(width: max(1, geo.size.width * (end - start) / total - 2), height: max(3, geo.size.height * level))
                        .clipShape(.rect(topLeadingRadius: 3, topTrailingRadius: 3))
                        .offset(x: geo.size.width * start / total)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .frame(height: 96)
        .accessibilityHidden(true)
    }

    private func isReached(_ level: Int) -> Bool {
        if case .testing(let current) = model.activity { return level <= current }
        return true
    }

    private var timeText: String {
        model.draft.fullLightMinutes.map { ClockTime(minutes: $0).text } ?? "--:--"
    }

    private var startText: String {
        model.draft.fullLightMinutes.map { ClockTime(minutes: $0 - model.draft.durationMinutes).text } ?? "--:--"
    }

    private func status(now: Date) -> String {
        guard let active = model.active else { return "Pas encore programmé" }
        guard let next = RampPlanner.nextOccurrence(for: active.settings, after: now) else { return "Programmé" }
        let day = next.fullLight.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "fr")))
        let parts = Calendar.current.dateComponents([.hour, .minute], from: next.fullLight)
        let hour = ClockTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0).text
        return model.hasUnsavedChanges
            ? "Modifié. En service : \(day) à \(hour)"
            : "Prochaine pleine lumière : \(day) à \(hour)"
    }
}
