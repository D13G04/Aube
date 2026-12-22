import SwiftUI

struct WakeView: View {
    @Bindable var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var confirmsStop = false
    @State private var confirmsOrphans = false

    var body: some View {
        Form {
            Section {
                RampHeader(model: model)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            warnings
            Group {
                timeSection
                Section("Jours") { DayPicker(selection: $model.draft.weekdays) }
                lampSection
                rampSection
                testSection
            }
            .disabled(model.isBusy)
            Section { NavigationLink("Diagnostic du concentrateur") { DiagnosticView(model: model) } }
            if model.active != nil {
                Section {
                    Button("Arrêter ce réveil", role: .destructive) { confirmsStop = true }
                        .disabled(model.isBusy)
                } footer: {
                    Text("Retire de Maison les scènes et automatisations créées par Aube.")
                }
            }
        }
        .navigationTitle("Aube")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { ProgramBar(model: model) }
        .confirmationDialog("Arrêter le réveil lumineux ?", isPresented: $confirmsStop, titleVisibility: .visible) {
            Button("Arrêter le réveil", role: .destructive) { Task { await model.stop() } }
        }
        .confirmationDialog("Supprimer les éléments nommés « Aube » d’une ancienne installation ?", isPresented: $confirmsOrphans, titleVisibility: .visible) {
            Button("Supprimer de Maison", role: .destructive) { Task { await model.removeOrphans() } }
        }
    }

    @ViewBuilder private var warnings: some View {
        if model.hub != .connected || (!model.isBusy && !model.programmer.activeIsHealthy) || model.hasOrphans {
            Section {
                switch model.hub {
                case .missing:
                    Label("Aucun concentrateur dans ce domicile. Il faut un HomePod ou une Apple TV.", systemImage: "homepod.fill")
                case .disconnected:
                    Label("Le concentrateur est déconnecté. Le réveil ne se déclenchera pas tant qu’il est hors ligne.", systemImage: "homepod.fill")
                case .connected:
                    EmptyView()
                }
                if !model.isBusy && !model.programmer.activeIsHealthy {
                    Label("Des paliers ont été désactivés ou supprimés dans Maison. Reprogramme le réveil.", systemImage: "exclamationmark.triangle.fill")
                }
                if model.hasOrphans {
                    Button { confirmsOrphans = true } label: {
                        Label("Retirer les éléments d’une ancienne installation d’Aube", systemImage: "trash")
                    }
                }
            }
        }
    }

    private var timeSection: some View {
        Section {
            Picker("Heure donnée par", selection: $model.draft.source) {
                Text("Moi").tag(TimeSource.manual)
                Text("Routine Sommeil").tag(TimeSource.sleep)
            }
            switch model.draft.source {
            case .manual:
                DatePicker("Pleine lumière à", selection: manualDate, displayedComponents: .hourAndMinute)
            case .sleep:
                LabeledContent("Dernière alarme reçue", value: lastAlarm)
                Button("Récupérer l’heure du réveil", systemImage: "arrow.clockwise") {
                    openURL(AppModel.fetchSleepTimeURL) { opened in
                        if !opened { model.message = "Raccourcis n’a pas pu s’ouvrir." }
                    }
                }
                Stepper(value: $model.draft.leadMinutes, in: WakeSettings.leadRange, step: 5) {
                    LabeledContent("Avance sur l’alarme", value: "\(model.draft.leadMinutes) min")
                }
                NavigationLink("Relier la routine Sommeil") { SleepGuideView() }
            }
        } header: {
            Text("Heure")
        } footer: {
            if model.draft.source == .sleep {
                Text("La pleine lumière est atteinte \(model.draft.leadMinutes == 0 ? "à l’heure de l’alarme" : "\(model.draft.leadMinutes) min avant l’alarme"). La même heure sert pour tous les jours choisis, jusqu’à la prochaine mise à jour. Si l’alarme des prochaines 24 h est désactivée, les lampes restent éteintes ce jour-là.")
            }
        }
    }

    private var lampSection: some View {
        Section {
            if model.home.homes.count > 1 {
                Picker("Domicile", selection: homeSelection) {
                    ForEach(model.home.homes) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if model.homeLamps.isEmpty {
                Text("Aucune lampe à luminosité réglable dans ce domicile.").foregroundStyle(.secondary)
            }
            ForEach(model.homeLamps) { lamp in
                Toggle(isOn: selection(of: lamp.id)) {
                    VStack(alignment: .leading) {
                        Text(lamp.name)
                        Text(lamp.isReachable ? lamp.room : "\(lamp.room) · ne répond pas")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Lampes")
        } footer: {
            Text("La montée démarre si toutes ces lampes sont éteintes. En éteindre une seule l’arrête.")
        }
    }

    private var rampSection: some View {
        Section("Montée") {
            VStack(alignment: .leading) {
                LabeledContent("Durée", value: "\(model.draft.durationMinutes) min")
                Slider(value: number(\.durationMinutes), in: range(WakeSettings.durationRange), step: 5) { Text("Durée") }
                    .accessibilityValue("\(model.draft.durationMinutes) minutes")
            }
            VStack(alignment: .leading) {
                LabeledContent("Luminosité finale", value: "\(model.draft.finalBrightness) %")
                Slider(value: number(\.finalBrightness), in: range(WakeSettings.brightnessRange), step: 5) { Text("Luminosité finale") }
                    .accessibilityValue("\(model.draft.finalBrightness) pour cent")
            }
        }
    }

    private var testSection: some View {
        Section {
            Button("Essayer en une minute", systemImage: "play.fill") { model.startTest() }
                .disabled(model.draft.lampIDs.isEmpty)
        } footer: {
            Text("L’iPhone joue toute la montée, puis remet les lampes comme avant. Garde Aube ouverte.")
        }
    }

    private var lastAlarm: String {
        guard let time = model.draft.sleepTime else { return "Aucune" }
        return model.draft.skippedAlarm == nil ? time.text : "\(time.text), désactivée"
    }

    // MARK: Liaisons

    private var manualDate: Binding<Date> {
        Binding {
            let t = model.draft.manualTime
            return Calendar.current.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: .now) ?? .now
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            model.draft.manualTime = ClockTime(hour: c.hour ?? 7, minute: c.minute ?? 0)
        }
    }

    private var homeSelection: Binding<UUID?> {
        Binding { model.draft.homeID } set: {
            guard $0 != model.draft.homeID else { return }
            model.draft.homeID = $0
            model.draft.lampIDs = []
        }
    }

    private func selection(of lamp: UUID) -> Binding<Bool> {
        Binding { model.draft.lampIDs.contains(lamp) } set: { isOn in
            if isOn { model.draft.lampIDs.insert(lamp) } else { model.draft.lampIDs.remove(lamp) }
        }
    }

    private func number(_ path: WritableKeyPath<WakeSettings, Int>) -> Binding<Double> {
        Binding { Double(model.draft[keyPath: path]) } set: { model.draft[keyPath: path] = Int($0.rounded()) }
    }

    private func range(_ r: ClosedRange<Int>) -> ClosedRange<Double> { Double(r.lowerBound)...Double(r.upperBound) }
}

struct DayPicker: View {
    @Binding var selection: Set<Int>
    private let calendar = Calendar.current

    private var days: [Int] { (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 } }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { day in
                let isOn = selection.contains(day)
                Button {
                    if isOn { selection.remove(day) } else { selection.insert(day) }
                } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(isOn ? AnyShapeStyle(Color(.systemBackground)) : AnyShapeStyle(.primary))
                        .background(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Le bouton principal, avec la raison quand il est indisponible.
struct ProgramBar: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            switch model.activity {
            case .programming(let value):
                ProgressView(value: value) { Text("Enregistrement dans Maison…").font(.footnote) }
            case .stopping:
                ProgressView("Nettoyage de Maison…")
            case .testing(let level):
                HStack {
                    Text("Essai en cours : \(level) %").monospacedDigit()
                    Spacer()
                    Button("Arrêter l’essai") { model.cancelTest() }.buttonStyle(.bordered)
                }
            case .diagnosing(let text):
                ProgressView(text)
            case nil:
                if let blocker = model.blocker {
                    Text(blocker).font(.footnote).foregroundStyle(.secondary)
                }
                if isUpToDate && model.programmer.activeIsHealthy {
                    Label("Réveil programmé", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 48)
                } else {
                    Button { Task { await model.program() } } label: {
                        Text(title)
                            .fontWeight(.semibold)
                            .foregroundStyle(model.blocker == nil ? AnyShapeStyle(Color(.systemBackground)) : AnyShapeStyle(.secondary))
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.blocker != nil)
                }
            }
        }
        .padding()
        .background(.bar)
    }

    private var isUpToDate: Bool { model.active != nil && !model.hasUnsavedChanges }

    private var title: String {
        if model.active == nil { return "Programmer le réveil" }
        if !model.programmer.activeIsHealthy { return "Reprogrammer le réveil" }
        return "Mettre à jour le réveil"
    }
}
