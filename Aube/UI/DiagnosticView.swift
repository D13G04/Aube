import SwiftUI

struct DiagnosticView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                GlassCard(
                    title: "Tester le concentrateur",
                    note: "Aube éteint et allume les lampes choisies plusieurs fois et crée des automatisations temporaires dans Maison, qu’elle supprime ensuite."
                ) {
                    Text("Environ \(HubDiagnostic.minutes(lampCount: max(1, model.draft.lampIDs.count))) minutes, moins avec plusieurs lampes. Garde Aube à l’écran et ne touche pas aux lampes.")
                    if case .diagnosing(let text) = model.activity {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(text)
                        }
                        Button("Arrêter", role: .destructive) { model.cancelTest() }
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 44)
                    } else {
                        Button { model.startDiagnostic() } label: {
                            Label("Lancer le diagnostic", systemImage: "stethoscope")
                                .fontWeight(.semibold)
                                .foregroundStyle(canStart ? Theme.inkOnLight : Theme.ink)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(canStart ? Theme.peach : Theme.ink.opacity(0.12), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(!canStart)
                        if model.draft.lampIDs.isEmpty { Text("Choisis d’abord au moins une lampe.").font(.footnote) }
                    }
                }
                if let report = model.diagnosticReport {
                    GlassCard(title: "Résultat") {
                        Text(report).font(.footnote.monospaced()).textSelection(.enabled)
                        ShareLink("Partager le résultat", item: report)
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .foregroundStyle(Theme.ink)
        .background { Sky() }
        .navigationTitle("Diagnostic")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var canStart: Bool { !model.isBusy && !model.draft.lampIDs.isEmpty }
}
