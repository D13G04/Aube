import SwiftUI

struct WakeView: View {
    @Bindable var model: AppModel
    @Environment(\.dynamicTypeSize) private var textSize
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
            if model.active != nil {
                Section {
                    Button("Arrêter ce réveil", role: .destructive) { confirmsStop = true }
                        .disabled(model.isBusy)
                } footer: {
                    Text("Retire de Maison les scènes et automatisations créées par Aube.")
                }
            }
        }
        .contentMargins(.top, 8, for: .scrollContent)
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
                    warning("Aucun concentrateur", "Le réveil a besoin d’un HomePod ou d’une Apple TV dans ce domicile.", icon: "homepod.fill")
                case .disconnected:
                    warning("Concentrateur déconnecté", "Le réveil ne se déclenchera pas tant qu’il est hors ligne.", icon: "homepod.fill")
                case .connected:
                    EmptyView()
                }
                if !model.isBusy && !model.programmer.activeIsHealthy {
                    warning("Réveil incomplet", "Des paliers ont été désactivés ou supprimés dans Maison. Reprogramme le réveil.", icon: "exclamationmark.triangle.fill")
                }
                if model.hasOrphans {
                    Button { confirmsOrphans = true } label: {
                        Label("Retirer les éléments d’une ancienne installation d’Aube", systemImage: "trash")
                    }
                }
            }
        }
    }

    private func warning(_ title: String, _ detail: String, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon).symbolRenderingMode(.monochrome).foregroundStyle(Theme.accent)
        }
        .accessibilityElement(children: .combine)
    }

    private var timeSection: some View {
        Section {
            if textSize.isAccessibilitySize {
                // Côte à côte, la valeur serait tronquée.
                VStack(alignment: .leading) {
                    Text("Heure réglée dans").accessibilityHidden(true)
                    sourcePicker.labelsHidden().fixedSize()
                }
            } else {
                sourcePicker
            }
            switch model.draft.source {
            case .manual:
                DatePicker("Pleine lumière à", selection: manualDate, displayedComponents: .hourAndMinute)
            case .sleep:
                LabeledContent("Dernière alarme reçue", value: model.draft.lastAlarmText)
                if model.draft.sleepTime == nil { guideLink("Configurer la liaison avec Horloge") }
                FetchSleepTimeButton(model: model)
                Stepper(value: $model.draft.leadMinutes, in: WakeSettings.leadRange, step: 5) {
                    if textSize.isAccessibilitySize {
                        Text("Avance : \(model.draft.leadMinutes) min")
                    } else {
                        LabeledContent("Avance sur l’alarme", value: "\(model.draft.leadMinutes) min")
                    }
                }
                .accessibilityValue("\(model.draft.leadMinutes) minutes")
                if model.draft.sleepTime != nil { guideLink("Revoir la configuration") }
            }
        } header: {
            Text("Heure")
        } footer: {
            if model.draft.source == .sleep {
                Text(model.draft.sleepTime == nil
                    ? "Commence par la configuration : elle ne se fait qu’une fois."
                    : "La dernière heure reçue sert pour tous les jours choisis. Si l’alarme des prochaines 24 h est désactivée, les lampes restent éteintes ce jour-là.")
            }
        }
    }

    private var sourcePicker: some View {
        Picker("Heure réglée dans", selection: $model.draft.source) {
            Text("Aube").tag(TimeSource.manual)
            Text("Horloge").tag(TimeSource.sleep)
        }
    }

    private func guideLink(_ title: String) -> some View {
        NavigationLink(title) { SleepGuideView(model: model) }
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
                        Text(lamp.room).font(.footnote).foregroundStyle(.secondary)
                        if !lamp.isReachable {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                                Text("Ne répond pas")
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
        } header: {
            Text("Lampes")
        } footer: {
            Text("La montée démarre si les lampes choisies sont toutes éteintes. En éteindre une l’arrête.")
        }
    }

    private var rampSection: some View {
        Section("Montée") {
            slider("Durée", \.durationMinutes, in: WakeSettings.durationRange, unit: "min", spokenUnit: "minutes")
            slider("Luminosité finale", \.finalBrightness, in: WakeSettings.brightnessRange, unit: "%", spokenUnit: "pour cent")
        }
    }

    private func slider(_ title: String, _ path: WritableKeyPath<WakeSettings, Int>, in range: ClosedRange<Int>, unit: String, spokenUnit: String) -> some View {
        let value = model.draft[keyPath: path]
        return VStack(alignment: .leading) {
            // Le curseur annonce déjà le titre et la valeur.
            LabeledContent(title, value: "\(value) \(unit)").accessibilityHidden(true)
            Slider(value: number(path), in: Double(range.lowerBound)...Double(range.upperBound), step: 5) { Text(title) }
                .accessibilityValue("\(value) \(spokenUnit)")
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
}

/// Lance le raccourci de l'utilisateur, qui renvoie l'heure et l'état de l'alarme.
struct FetchSleepTimeButton: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Récupérer l’heure maintenant", systemImage: "arrow.clockwise") {
            openURL(AppModel.fetchSleepTimeURL) { opened in
                if !opened { model.message = "Raccourcis n’a pas pu s’ouvrir." }
            }
        }
    }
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
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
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
            case nil:
                if let blocker = model.blocker {
                    Label(blocker, systemImage: "info.circle.fill").font(.footnote)
                }
                if isUpToDate && model.programmer.activeIsHealthy {
                    Label("Réveil programmé", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 48)
                } else {
                    Button { Task { await model.program() } } label: {
                        Text(title)
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(ProgramButtonStyle())
                    .disabled(model.blocker != nil)
                }
            }
        }
        // Reste lisible sans cacher la moitié de l'écran.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding()
        .background(.bar)
        .sensoryFeedback(.success, trigger: isUpToDate) { !$0 && $1 }
        .onChange(of: isUpToDate) { if isUpToDate { AccessibilityNotification.Announcement("Réveil programmé").post() } }
    }

    private var isUpToDate: Bool { model.active != nil && !model.hasUnsavedChanges }

    private var title: String {
        if model.active == nil { return "Programmer le réveil" }
        if !model.programmer.activeIsHealthy { return "Reprogrammer le réveil" }
        return "Mettre à jour le réveil"
    }
}

/// Bouton principal, lisible aussi lorsqu'il est indisponible.
private struct ProgramButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? AnyShapeStyle(Color(.systemBackground)) : AnyShapeStyle(.primary.opacity(0.65)))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isEnabled ? Theme.accent : Color(.systemGray5), in: .rect(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
