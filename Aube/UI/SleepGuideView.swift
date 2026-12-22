import SwiftUI
import UIKit

/// Configuration de la liaison avec Horloge, à faire une seule fois.
/// Les libellés d'Horloge entre guillemets sont ceux d'iOS en français (identiques d'iOS 18 à 27).
struct SleepGuideView: View {
    let model: AppModel
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
            GlassCard(
                title: "1. Créer le raccourci",
                note: "Pourquoi deux fois ? La première action change l’état de ton réveil, la deuxième le remet comme avant et donne son heure."
            ) {
                Button(copied ? "Nom copié" : "Copier le nom « \(AppModel.shortcutName) »", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = AppModel.shortcutName
                    copied = true
                }
                .foregroundStyle(Theme.accent)
                Link(destination: URL(string: "shortcuts://create-shortcut")!) {
                    Label("Créer un raccourci", systemImage: "plus.square.on.square")
                }
                .foregroundStyle(Theme.accent)
                Text("Donne-lui ce nom exact, puis ajoute ces trois actions dans l’ordre :")
                action(1, "Activer/désactiver l’alarme Sommeil", app: "Horloge", icon: "alarm.fill", ["Opération : Basculer"])
                action(2, "Activer/désactiver l’alarme Sommeil", app: "Horloge", icon: "alarm.fill", ["Opération : Basculer"])
                action(3, "Mettre à jour l’heure de réveil", app: "Aube", icon: "sun.horizon.fill", [
                    "Dans chaque champ, choisis l’alarme donnée par l’action 2, puis sa propriété :",
                    "• Champ Heures : propriété Heures",
                    "• Champ Minutes : propriété Minutes",
                    "• Champ Réveil activé : propriété Est activée",
                ])
            }
            GlassCard(
                title: "2. Vérifier",
                note: "Si le raccourci s’arrête en route, vérifie toujours l’état du réveil dans Horloge."
            ) {
                FetchSleepTimeButton(model: model)
                ValueRow("Alarme reçue", model.draft.lastAlarmText)
                step(1, "Compare avec Horloge : l’heure et l’état doivent être les mêmes.")
                step(2, "Désactive ton réveil dans Horloge et recommence. Aube doit afficher « désactivée ».")
                step(3, "Remets ton réveil comme tu le veux, puis récupère l’heure une dernière fois.")
            }
            GlassCard(
                title: "3. Automatiser",
                note: "C’est fini : règle ton réveil dans Horloge, puis quitte-la. Aube reçoit la nouvelle heure. En cas d’échec, le dernier réveil programmé reste actif."
            ) {
                step(1, "Dans Raccourcis, ouvre Automatisation et touche +.")
                step(2, "Choisis App, puis Horloge.")
                step(3, "Coche « Est fermée » et « Exécuter immédiatement ».")
                step(4, "Désactive « Me prévenir lors de l’exécution », si ce réglage apparaît.")
                step(5, "Sélectionne « \(AppModel.shortcutName) ».")
                Link(destination: URL(string: "shortcuts://")!) {
                    Label("Ouvrir Raccourcis", systemImage: "arrow.up.forward.app")
                }
                .foregroundStyle(Theme.accent)
            }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .foregroundStyle(Theme.ink)
        .background { Sky() }
        .navigationTitle("Liaison avec Horloge")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: copied) { $1 }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        numbered(number) { Text(text) }
    }

    /// Une action telle qu'elle apparaît dans Raccourcis.
    private func action(_ number: Int, _ title: String, app: String, icon: String, _ settings: [String]) -> some View {
        numbered(number) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                HStack(spacing: 4) {
                    Image(systemName: icon).accessibilityHidden(true)
                    Text(app)
                }
                .font(.footnote)
                .foregroundStyle(Theme.ink.opacity(0.75))
                ForEach(settings, id: \.self) { Text($0).font(.subheadline) }
            }
        }
    }

    private func numbered(_ number: Int, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.headline).monospacedDigit().foregroundStyle(Theme.accent)
            content()
        }
        .accessibilityElement(children: .combine)
    }
}
