import SwiftUI

struct SleepGuideView: View {
    private let steps = [
        "Ouvre Raccourcis, puis l’onglet Automatisation, et crée une automatisation.",
        "Choisis « Heure de la journée », à un moment de la soirée où tu utilises ton iPhone, tous les jours, avec « Exécuter immédiatement ».",
        "Ajoute l’action de l’app Horloge qui recherche les alarmes. Lance-la une fois et repère l’alarme de ta routine Sommeil dans le résultat.",
        "Garde uniquement cette alarme avec « Obtenir un élément de la liste ».",
        "Ajoute l’action « Mettre à jour l’heure de réveil » d’Aube. Dans Heures, mets les heures de l’alarme ; dans Minutes, ses minutes.",
        "Lance le raccourci : l’heure doit apparaître dans Aube. Programme ensuite le réveil.",
    ]

    var body: some View {
        List {
            Section {
                ForEach(steps.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(i + 1)").font(.headline).foregroundStyle(Theme.accent).monospacedDigit()
                        Text(steps[i])
                    }
                }
                Link("Ouvrir Raccourcis", destination: URL(string: "shortcuts://")!)
            } header: {
                Text("À faire une seule fois")
            } footer: {
                Text("iOS ne laisse pas une app lire l’heure de la routine Sommeil. Raccourcis la transmet à sa place, iPhone déverrouillé. Si la transmission échoue, le dernier réveil programmé reste actif.")
            }
        }
        .navigationTitle("Routine Sommeil")
        .navigationBarTitleDisplayMode(.inline)
    }
}
