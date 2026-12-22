import SwiftUI
import UIKit

enum Theme {
    /// Textes et icônes d'action, lisibles sur le ciel et sur le verre.
    static let accent = Color("Accent")
    static let ink = adaptive(light: (0.17, 0.15, 0.33), dark: (0.97, 0.94, 0.98))
    /// Encre posée sur la lumière (bouton principal, jours choisis), dans les deux modes.
    static let inkOnLight = Color(red: 0.17, green: 0.15, blue: 0.33)
    static let coral = Color(red: 0.93, green: 0.50, blue: 0.42)
    static let peach = Color(red: 1.0, green: 0.73, blue: 0.58)
    static let glow = Color(red: 1.0, green: 0.90, blue: 0.68)

    typealias RGB = (Double, Double, Double)

    static func adaptive(light: RGB, dark: RGB) -> Color {
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// Le ciel derrière tous les écrans : bleu pâle et pêche le jour, nuit et braise en mode sombre.
struct Sky: View {
    var body: some View {
        MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], [0.5, 0], [1, 0], [0, 0.42], [0.62, 0.34], [1, 0.5], [0, 1], [0.4, 1], [1, 1]],
            colors: [
                Theme.adaptive(light: (0.77, 0.86, 0.98), dark: (0.05, 0.06, 0.16)),
                Theme.adaptive(light: (0.83, 0.87, 0.99), dark: (0.07, 0.07, 0.20)),
                Theme.adaptive(light: (0.89, 0.86, 0.98), dark: (0.10, 0.08, 0.23)),
                Theme.adaptive(light: (0.90, 0.87, 0.97), dark: (0.12, 0.09, 0.25)),
                Theme.adaptive(light: (1.00, 0.89, 0.85), dark: (0.27, 0.15, 0.32)),
                Theme.adaptive(light: (1.00, 0.86, 0.80), dark: (0.33, 0.18, 0.32)),
                Theme.adaptive(light: (1.00, 0.93, 0.86), dark: (0.17, 0.11, 0.26)),
                Theme.adaptive(light: (1.00, 0.90, 0.80), dark: (0.29, 0.16, 0.28)),
                Theme.adaptive(light: (0.98, 0.86, 0.88), dark: (0.21, 0.12, 0.29)),
            ]
        )
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Liquid Glass dès iOS 26 ; verre dépoli avant.
    @ViewBuilder func glass(_ shape: some Shape, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background {
                shape.fill(.regularMaterial)
                    .overlay { if let tint { shape.fill(tint.opacity(0.85)) } }
                    .overlay { shape.stroke(.white.opacity(0.3), lineWidth: 0.5) }
            }
        }
    }
}

/// Un groupe de réglages : titre discret, carte de verre, note facultative.
struct GlassCard<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.headline).padding(.horizontal, 20).accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 16) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .glass(.rect(cornerRadius: 28))
            if let note { Note(note) }
        }
    }
}

/// Sans l'estompage automatique d'iOS : un bouton indisponible doit rester lisible.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Theme.ink.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
    }
}

/// Titre et valeur côte à côte, ou l'un sous l'autre quand le texte est très grand.
struct ValueRow<Value: View>: View {
    let title: String
    @ViewBuilder var value: Value

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                value
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                value
            }
        }
    }
}

extension ValueRow where Value == Text {
    init(_ title: String, _ text: String) {
        self.init(title: title) { Text(text).foregroundStyle(Theme.ink.opacity(0.75)).monospacedDigit() }
    }
}
