import SwiftUI

/// Un lever de soleil derrière des collines. L'intensité du palier, de 0 à 1, règle à la fois
/// la hauteur du soleil et la clarté du ciel. La colline du premier plan a la couleur du fond des réglages.
struct SunriseHeader: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bande de terre sous l'horizon, où sont posés le début de la montée et l'icône du réveil.
    @ScaledMetric(relativeTo: .footnote) private var landMetric = 34
    /// À l'ouverture, le soleil se lève une seule fois.
    @State private var hasRisen = false

    static let ground = Theme.adaptive(light: (0.880, 0.908, 0.924), dark: (0.043, 0.058, 0.098))
    /// Place réservée au soleil entre les textes et la terre : il ne les touche jamais.
    private static let skyRoom: CGFloat = 146

    private var land: CGFloat { min(landMetric, 76) }
    private var summary: WakeSummary { WakeSummary(model: model) }

    var body: some View {
        let summary = summary
        // « Demain » et l'heure du prochain réveil changent avec le temps.
        TimelineView(.everyMinute) { context in
            let status = summary.status(now: context.date)
            VStack(spacing: 0) {
                WakeHeading(fullLight: summary.fullLight, status: status).padding(.horizontal, 28)
                Color.clear.frame(height: Self.skyRoom)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    if let start = summary.start {
                        Text(start).layoutPriority(1)
                        Swell(progress: progress)
                            .animation(motion(light: light), value: progress)
                        // Sans l'heure : elle est déjà écrite en grand.
                        Text(Image(systemName: "alarm")).layoutPriority(1)
                    }
                }
                .font(.footnote)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 28)
                .frame(height: land)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel(summary.spoken)
            .accessibilityValue(status.map(\.text).joined(separator: ". "))
        }
        .background { scene(light: light) }
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            hasRisen = true
        }
    }

    /// Intensité du palier par rapport à la lumière finale : au repos, le soleil est levé.
    private var light: Double {
        let steps = summary.steps, index = summary.currentIndex(in: steps)
        guard index >= 0, hasRisen || reduceMotion, let final = steps.last?.level, final > 0 else { return 0 }
        return index == 0 ? 0 : Double(steps[index].level) / Double(final)
    }

    /// Part du temps écoulée dans la montée : tout le trait au repos, un palier après l'autre pendant l'essai.
    private var progress: Double {
        let steps = summary.steps, index = summary.currentIndex(in: steps)
        guard index >= 0, hasRisen || reduceMotion else { return 0 }
        return steps.count > 1 ? Double(index) / Double(steps.count - 1) : 1
    }

    private func scene(light: Double) -> some View {
        SunriseScene(light: light, land: land, skyRoom: Self.skyRoom, motion: motion(light: light))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    /// Un palier de l'essai dure environ trois secondes : le ressort, un peu plus long, garde son élan de l'un à l'autre.
    private func motion(light: Double) -> Animation? {
        if reduceMotion { return nil }
        guard summary.isTesting else { return .easeInOut(duration: 2.5) }
        return .smooth(duration: light == 0 ? 1.6 : 3.6)
    }
}

/// La lumière qui grandit jusqu'au réveil : un trait fin qui s'épaissit, comme un crescendo,
/// selon la même courbe quadratique que les paliers. Il se remplit en même temps que le soleil monte.
private struct Swell: View {
    let progress: Double

    var body: some View {
        ZStack {
            SwellShape().fill(Theme.ink.opacity(0.14))
            SwellShape()
                .fill(LinearGradient(colors: [Theme.sun.opacity(0.45), Theme.sun], startPoint: .leading, endPoint: .trailing))
                .mask { Rectangle().scaleEffect(x: progress, anchor: .leading) }
        }
        .frame(minWidth: 24, maxWidth: .infinity)
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}

private nonisolated struct SwellShape: Shape {
    func path(in rect: CGRect) -> Path {
        let thin: CGFloat = 1.5
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - thin))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY - thin))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        // Bouts légèrement adoucis, sans dépasser du trait.
        return path.intersection(Path(roundedRect: rect, cornerRadius: 1.5))
    }
}

/// La scène, dessinée depuis le bas : elle garde ses proportions quand le texte grandit.
private struct SunriseScene: View {
    let light: Double
    let land: CGFloat
    let skyRoom: CGFloat
    let motion: Animation?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = true

    private static let sunSize: CGFloat = 100
    /// Ciel dessiné au-dessus de l'en-tête : barre de titre, puis réserve pour l'étirement.
    private static let underBars: CGFloat = 130
    private static let reserve: CGFloat = 900

    var body: some View {
        ZStack {
            sky.drift(0.2, stretches: true, isOn: !reduceMotion)
            sun.drift(0.42, isOn: !reduceMotion)
            hills
        }
        .animation(motion, value: light)
        .clipShape(OpenTop(reserve: Self.reserve))
        .onScrollVisibilityChange(threshold: 0.05) { isVisible = $0 }
    }

    // MARK: Ciel

    private var sky: some View {
        ZStack {
            skyLayer(Palette.night)
            skyLayer(Palette.dawn).opacity(light)
        }
        .padding(.top, -Self.underBars - Self.reserve)
    }

    private func skyLayer(_ stops: [Gradient.Stop]) -> some View {
        VStack(spacing: 0) {
            stops[0].color.frame(height: Self.reserve)
            LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            stops[stops.count - 1].color.frame(height: land)
        }
    }

    // MARK: Soleil

    private var sun: some View {
        GeometryReader { geo in
            let size = Self.sunSize
            // Il monte en biais, comme un vrai soleil.
            let x = geo.size.width * (0.6 + 0.1 * light)
            let low = land - 6, high = land + skyRoom - 14 - size / 2
            SunDisc(size: size, light: light, breathes: isVisible && !reduceMotion)
                .position(x: x, y: geo.size.height - (low + (high - low) * light))
        }
    }

    // MARK: Collines

    private var hills: some View {
        ZStack {
            hill([44, 54, 55, 46, 45, 53, 55, 46], Palette.far, glow: 0.85)
                .animation(motion?.delay(0.12), value: light)
                .drift(0.24, isOn: !reduceMotion)
            hill([25, 22, 28, 39, 38, 27, 19, 25], Palette.middle, glow: 0.55)
                .animation(motion?.delay(0.22), value: light)
                .drift(0.12, isOn: !reduceMotion)
            hill([22, 26, 21, 11, 5, 6, 13, 17], (SunriseHeader.ground, SunriseHeader.ground), glow: 0.3)
                .animation(motion?.delay(0.32), value: light)
        }
    }

    /// Chaque colline se fond dans la brume à sa base et prend la lumière sur sa crête, du côté du soleil.
    private func hill(_ heights: [CGFloat], _ colors: (crest: Color, base: Color), glow: Double) -> some View {
        let ridge = Ridge(heights: heights.map { $0 + land })
        return GeometryReader { geo in
            let crest = 1 - (land + 40) / max(1, geo.size.height)
            let haze = LinearGradient(
                colors: [colors.crest, colors.base],
                startPoint: UnitPoint(x: 0.5, y: crest), endPoint: UnitPoint(x: 0.5, y: 1 - land / max(1, geo.size.height))
            )
            ZStack {
                ridge.fill(haze)
                ridge.fill(haze.shadow(.inner(color: Palette.rim.opacity(glow), radius: 6, y: 3)))
                    .mask {
                        EllipticalGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.35), location: 0.5), .init(color: .clear, location: 1)])
                            .frame(width: geo.size.width * 1.3, height: 190)
                            .position(x: geo.size.width * 0.7, y: geo.size.height * crest)
                    }
                    .opacity(light)
            }
        }
    }
}

/// Le soleil : disque lumineux au relief discret, plus rouge près de l'horizon, et sa lueur dans le ciel.
private struct SunDisc: View {
    let size: CGFloat
    let light: Double
    let breathes: Bool

    var body: some View {
        ZStack {
            glow(width: 460, opacity: 0.36).opacity(0.3 + 0.7 * light)
            if breathes {
                nearGlow.phaseAnimator([false, true]) { glow, isWide in
                    glow.scaleEffect(isWide ? 1.08 : 0.97).opacity(isWide ? 1 : 0.8)
                } animation: { _ in .easeInOut(duration: 4.5) }
            } else {
                nearGlow
            }
            disc(Palette.sunLow)
            disc(Palette.sunHigh).opacity(light)
        }
        .frame(width: size, height: size)
    }

    private var nearGlow: some View { glow(width: 230, opacity: 0.6).opacity(0.3 + 0.7 * light) }

    private func disc(_ colors: [Color]) -> some View {
        Circle().fill(RadialGradient(colors: colors, center: UnitPoint(x: 0.42, y: 0.34), startRadius: 0, endRadius: size * 0.72))
            .frame(width: size, height: size)
    }

    /// Décroissance douce, sans bord visible.
    private func glow(width: CGFloat, opacity: Double) -> some View {
        let stops = stride(from: 0.0, through: 1, by: 0.125).map {
            Gradient.Stop(color: Palette.glow.opacity(opacity * pow(1 - $0, 2.2)), location: $0)
        }
        return Circle()
            .fill(RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: width / 2))
            .frame(width: width, height: width)
    }
}

/// Bleu d'aube et lumière chaude, rien d'autre. En sombre : avant l'aube, nuit profonde et braise à l'horizon.
private enum Palette {
    static let night = stops(
        light: [(0.60, 0.70, 0.80), (0.69, 0.77, 0.84), (0.79, 0.83, 0.86), (0.86, 0.86, 0.85)],
        dark: [(0.020, 0.032, 0.070), (0.032, 0.052, 0.105), (0.055, 0.082, 0.145), (0.105, 0.115, 0.155)]
    )
    static let dawn = stops(
        light: [(0.60, 0.75, 0.88), (0.74, 0.84, 0.91), (0.90, 0.91, 0.89), (1.0, 0.89, 0.73)],
        dark: [(0.025, 0.045, 0.100), (0.045, 0.080, 0.155), (0.120, 0.130, 0.175), (0.480, 0.245, 0.130)]
    )
    static let far = (crest: Theme.adaptive(light: (0.785, 0.830, 0.855), dark: (0.118, 0.128, 0.165)),
                      base: Theme.adaptive(light: (0.905, 0.905, 0.895), dark: (0.145, 0.142, 0.165)))
    static let middle = (crest: Theme.adaptive(light: (0.690, 0.760, 0.805), dark: (0.075, 0.092, 0.135)),
                         base: Theme.adaptive(light: (0.815, 0.857, 0.880), dark: (0.095, 0.105, 0.145)))
    static let rim = Theme.adaptive(light: (1.0, 0.87, 0.64), dark: (0.98, 0.55, 0.28))
    static let glow = Theme.adaptive(light: (1.0, 0.84, 0.56), dark: (0.88, 0.48, 0.17))
    static let sunHigh = [
        Theme.adaptive(light: (1.0, 0.96, 0.84), dark: (1.0, 0.88, 0.66)),
        Theme.adaptive(light: (1.0, 0.82, 0.50), dark: (0.99, 0.64, 0.34)),
        Theme.adaptive(light: (0.97, 0.64, 0.32), dark: (0.84, 0.36, 0.17)),
    ]
    static let sunLow = [
        Theme.adaptive(light: (1.0, 0.80, 0.56), dark: (0.96, 0.58, 0.34)),
        Theme.adaptive(light: (0.96, 0.60, 0.36), dark: (0.80, 0.34, 0.18)),
        Theme.adaptive(light: (0.86, 0.44, 0.26), dark: (0.58, 0.20, 0.11)),
    ]

    private static func stops(light: [Theme.RGB], dark: [Theme.RGB]) -> [Gradient.Stop] {
        zip(zip(light, dark), [0, 0.42, 0.74, 1]).map { .init(color: Theme.adaptive(light: $0.0, dark: $0.1), location: $1) }
    }
}

/// Ligne de crête : courbe douce qui passe par des hauteurs mesurées depuis le bas.
private nonisolated struct Ridge: Shape {
    let heights: [CGFloat]

    func path(in rect: CGRect) -> Path {
        // Dépasse un peu des bords, pour que la lumière ne souligne que la crête.
        let rect = rect.insetBy(dx: -24, dy: 0)
        let step = rect.width / CGFloat(heights.count - 1)
        let points = heights.enumerated().map { CGPoint(x: rect.minX + step * CGFloat($0), y: rect.maxY - $1) }
        var path = Path()
        path.move(to: points[0])
        for i in 0..<(points.count - 1) {
            let before = points[max(0, i - 1)], a = points[i], b = points[i + 1], after = points[min(points.count - 1, i + 2)]
            path.addCurve(
                to: b,
                control1: CGPoint(x: a.x + (b.x - before.x) / 6, y: a.y + (b.y - before.y) / 6),
                control2: CGPoint(x: b.x - (after.x - a.x) / 6, y: b.y - (after.y - a.y) / 6)
            )
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Coupe la scène en bas et sur les côtés, mais laisse le ciel passer sous les barres du haut.
private nonisolated struct OpenTop: Shape {
    let reserve: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - reserve, width: rect.width, height: rect.height + reserve))
    }
}

private extension View {
    /// Parallaxe : au défilement, la couche reste un peu en arrière. Tiré vers le bas, le ciel s'étire.
    func drift(_ amount: CGFloat, stretches: Bool = false, isOn: Bool) -> some View {
        visualEffect { content, proxy in
            let y = isOn ? proxy.frame(in: .scrollView(axis: .vertical)).minY : 0
            let pull = stretches ? max(0, y) / max(1, proxy.size.height) : 0
            return content
                .scaleEffect(x: 1, y: 1 + pull * 0.6, anchor: .bottom)
                .offset(y: max(0, -y) * amount)
        }
    }
}
