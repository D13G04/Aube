import SwiftUI

struct SleepGuideView: View {
    let model: AppModel
    private let shortcut = [
        "Dans Raccourcis, crée un raccourci nommé « \(AppModel.shortcutName) ».",
        "Ajoute l’action d’Horloge qui ignore ou rétablit la prochaine alarme Sommeil, en mode Basculer.",
        "Ajoute la même action une deuxième fois, aussi en mode Basculer. La seconde annule la première : ton réveil garde son état.",
        "Ajoute l’action « Mettre à jour l’heure de réveil » d’Aube. Remplis Heures, Minutes et Réveil activé avec les propriétés de l’alarme renvoyée par la deuxième action.",
        "Lance-le deux fois : réveil activé, puis désactivé. À chaque fois, vérifie que l’état n’a pas changé dans Horloge et qu’Aube affiche le bon.",
    ]
    private let automation = [
        "Quand les deux essais sont bons, ouvre l’onglet Automatisation et crée une automatisation.",
        "Choisis App, puis Horloge, « Est fermée » et « Exécuter immédiatement ».",
        "Sélectionne le raccourci « \(AppModel.shortcutName) ».",
    ]

    var body: some View {
        List {
            Section {
                rows(shortcut)
                Link("Ouvrir Raccourcis", destination: URL(string: "shortcuts://")!)
            } header: {
                Text("Le raccourci")
            } footer: {
                Text("Si le raccourci s’arrête entre les deux premières actions, ton réveil peut rester dans l’état inverse. En cas d’erreur, vérifie-le dans Horloge.")
            }
            Section {
                rows(automation)
            } header: {
                Text("L’automatisation")
            } footer: {
                Text("Aube se met à jour quand tu quittes Horloge. Si la transmission échoue, le dernier réveil programmé reste actif.")
            }
        }
        .navigationTitle("Routine Sommeil")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rows(_ steps: [String]) -> some View {
        ForEach(steps.indices, id: \.self) { i in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(i + 1)").font(.headline).foregroundStyle(Theme.accent).monospacedDigit()
                Text(steps[i])
            }
        }
    }
}
