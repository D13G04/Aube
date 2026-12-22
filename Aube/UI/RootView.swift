import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationStack {
            switch model.home.access {
            case .loading:
                ProgressView("Connexion à Maison…")
            case .denied:
                ContentUnavailableView {
                    Label("Accès à Maison refusé", systemImage: "house.slash")
                } description: {
                    Text("Aube a besoin de Maison pour allumer tes lampes. Autorise l’accès dans Réglages.")
                } actions: {
                    Link("Ouvrir Réglages", destination: URL(string: UIApplication.openSettingsURLString)!)
                        .buttonStyle(.borderedProminent)
                }
            case .ready where model.home.homes.isEmpty:
                ContentUnavailableView("Aucun domicile", systemImage: "house", description: Text("Crée d’abord un domicile dans l’app Maison."))
            case .ready:
                WakeView(model: model)
            }
        }
        .task(id: model.home.access) {
            await model.prepare()
            #if DEBUG
            await model.showDemoState()
            #endif
        }
        .onOpenURL { model.handleReturn($0) }
        .alert("Aube", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message ?? "")
        }
    }
}
