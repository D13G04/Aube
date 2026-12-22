import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationStack {
            Group {
                switch model.home.access {
                case .loading:
                    ProgressView("Connexion à Maison…")
                case .denied:
                    ContentUnavailableView {
                        Label("Accès à Maison refusé", systemImage: "house.slash")
                    } description: {
                        Text("Aube a besoin de Maison pour allumer tes lampes. Autorise l’accès dans Réglages.").foregroundStyle(Theme.ink)
                    } actions: {
                        Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
                            Text("Ouvrir Réglages")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.inkOnLight)
                                .padding(.horizontal, 28)
                                .frame(minHeight: 52)
                                .glass(.capsule, tint: Theme.peach, interactive: true)
                        }
                    }
                case .ready where model.home.homes.isEmpty:
                    ContentUnavailableView("Aucun domicile", systemImage: "house", description: Text("Crée d’abord un domicile dans l’app Maison.").foregroundStyle(Theme.ink))
                case .ready:
                    WakeView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Sky() }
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
