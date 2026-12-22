import SwiftUI

struct DiagnosticView: View {
    let model: AppModel

    var body: some View {
        List {
            Section {
                switch model.activity {
                case .diagnosing(let text):
                    ProgressView(text).frame(maxWidth: .infinity)
                    Button("Arrêter", role: .destructive) { model.cancelTest() }
                default:
                    Button("Lancer le diagnostic", systemImage: "stethoscope") { model.startDiagnostic() }
                        .disabled(model.isBusy || model.draft.lampIDs.isEmpty)
                }
            } footer: {
                Text("Dure environ 9 minutes. Aube éteint puis allume les lampes choisies et crée des automatisations temporaires dans Maison, qu’elle supprime ensuite. Garde Aube à l’écran et ne touche pas aux lampes.")
            }
            if let report = model.diagnosticReport {
                Section("Résultat") {
                    Text(report).font(.footnote.monospaced()).textSelection(.enabled)
                    ShareLink("Partager le résultat", item: report)
                }
            }
        }
        .navigationTitle("Diagnostic")
        .navigationBarTitleDisplayMode(.inline)
    }
}
