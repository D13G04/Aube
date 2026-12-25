import SwiftUI

struct WakeView: View {
    @Bindable var model: AppModel
    @State private var confirmsOrphans = false

    private static let top = "haut"
    private var isTesting: Bool { if case .testing = model.activity { true } else { false } }

    var body: some View {
        ScrollView {
            ScrollViewReader { proxy in
                VStack(spacing: 28) {
                    SunriseHeader(model: model)
                        .padding(.horizontal, -16) // bord à bord
                        .id(Self.top)
                    warnings
                    Group {
                        timeSection
                        daySection
                        lampSection
                        if !chosenLamps.isEmpty { daylightSection }
                    }
                    .disabled(model.isBusy)
                    // Pendant l'aperçu, les curseurs changent la lumière en direct.
                    rampSection.disabled(model.isBusy && model.activity != .previewing)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                // Le soleil se lève tout en haut de l'écran.
                .onChange(of: isTesting) { if isTesting { withAnimation { proxy.scrollTo(Self.top, anchor: .top) } } }
            }
        }
        .softBottomEdge()
        .foregroundStyle(Theme.ink)
        .background { SunriseHeader.ground.ignoresSafeArea() }
        .navigationTitle("Aube")
        .navigationBarTitleDisplayMode(.inline)
        .floatingBar {
            VStack(spacing: 0) {
                blurAnchor
                ProgramBar(model: model)
            }
        }
        .confirmationDialog("Supprimer les éléments nommés « Aube » d’une ancienne installation ?", isPresented: $confirmsOrphans, titleVisibility: .visible) {
            Button("Supprimer de Maison", role: .destructive) { Task { await model.removeOrphans() } }
        }
    }

    /// Sur iOS 27, le flou part du premier texte de la barre. Cette ligne invisible le fait commencer
    /// au-dessus de la capsule, comme sur iOS 26 ; une marge ou une vue vide n'ont aucun effet.
    @ViewBuilder private var blurAnchor: some View {
        if #available(iOS 27.0, *) {
            Text(verbatim: "\u{00a0}")
                .font(.system(size: 1))
                .frame(height: 1, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var warnings: some View {
        if model.hub != .connected || (!model.isBusy && !model.programmer.activeIsHealthy) || model.hasOrphans {
            GlassCard {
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
                Text(detail).font(.subheadline)
            }
        } icon: {
            Image(systemName: icon).symbolRenderingMode(.monochrome).foregroundStyle(Theme.accent)
        }
        .accessibilityElement(children: .combine)
    }

    private var timeSection: some View {
        GlassCard(title: "Heure réglée dans", note: timeNote) {
            Picker("Heure réglée dans", selection: $model.draft.source) {
                Text("Aube").tag(TimeSource.manual)
                Text("Horloge").tag(TimeSource.sleep)
            }
            .pickerStyle(.segmented)
            switch model.draft.source {
            case .manual:
                DatePicker("Heure du réveil", selection: manualDate, displayedComponents: .hourAndMinute)
            case .sleep:
                ValueRow("Alarme reçue", model.draft.lastAlarmText)
                if model.draft.sleepTime == nil { guideLink("Configurer la liaison") }
                FetchSleepTimeButton(model: model)
                if model.draft.sleepTime != nil { guideLink("Revoir la configuration") }
            }
        }
    }

    private var timeNote: String? {
        guard model.draft.source == .sleep else { return nil }
        return model.draft.sleepTime == nil
            ? "Commence par la configuration : elle ne se fait qu’une fois."
            : "La dernière heure reçue sert pour tous les jours choisis. Si l’alarme des prochaines 24 h est désactivée, les lampes restent éteintes ce jour-là."
    }

    /// Les jours flottent directement sur le fond, sans carte.
    private var daySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Jours").font(.headline).padding(.horizontal, 20).accessibilityAddTraits(.isHeader)
            DayPicker(selection: $model.draft.weekdays)
        }
    }

    private func guideLink(_ title: String) -> some View {
        NavigationLink { SleepGuideView(model: model) } label: {
            HStack {
                Text(title).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .frame(minHeight: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var lampSection: some View {
        GlassCard(title: "Lampes", note: lampNote) {
            if model.home.homes.count > 1 {
                ValueRow(title: "Domicile") {
                    Picker("Domicile", selection: homeSelection) {
                        ForEach(model.home.homes) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
            }
            if model.homeLamps.isEmpty {
                Text("Aucune lampe à luminosité réglable dans ce domicile.")
            }
            ForEach(model.homeLamps) { lamp in
                Toggle(isOn: selection(of: lamp.id)) {
                    VStack(alignment: .leading) {
                        Text(lamp.name)
                        Text(lamp.room).font(.footnote).foregroundStyle(Theme.ink.opacity(0.75))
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
                .tint(Theme.coral)
            }
        }
    }

    private var chosenLamps: [Lamp] { model.homeLamps.filter { model.draft.lampIDs.contains($0.id) } }

    private var lampNote: String {
        if model.draft.daylightLamps.isEmpty || model.draft.anytimeLamps.isEmpty {
            return "La montée démarre si les lampes choisies sont toutes éteintes. En éteindre une l’arrête."
        }
        return "La montée démarre si les lampes choisies sont toutes éteintes. En éteindre une l’arrête. Celles qui attendent le jour n’ont pas d’effet sur les autres."
    }

    /// Pour les lampes trop fortes quand il fait encore nuit. Tout le réglage est ici, rien sous chaque lampe.
    private var daylightSection: some View {
        let waiting = chosenLamps.filter { model.draft.daylightLamps.contains($0.id) }
        let value = waiting.isEmpty ? "Aucune" : waiting.count == 1 ? waiting[0].name : "\(waiting.count) lampes"
        return GlassCard(title: "Attendre le jour", note: daylightNote(count: waiting.count)) {
            ValueRow(title: "Lampes") {
                Menu {
                    ForEach(chosenLamps) { lamp in
                        Toggle(isOn: waitsForDaylight(lamp.id)) {
                            Text(lamp.name)
                            Text(lamp.room)
                        }
                    }
                    .menuActionDismissBehavior(.disabled)
                } label: {
                    menuLabel(value)
                }
                .accessibilityLabel("Lampes qui attendent le jour")
                .accessibilityValue(value)
            }
            if !waiting.isEmpty { daylightStartRow }
        }
    }

    private func daylightNote(count: Int) -> String {
        let draft = model.draft, one = count == 1
        if count == 0 { return "Pour une lampe trop forte quand il fait encore nuit." }
        if draft.daylightComesTooLate {
            return "Cette heure est après le réveil : \(one ? "la lampe ne s’allumera pas" : "ces lampes ne s’allumeront pas")."
        }
        let wait = one ? "La lampe reste éteinte jusque-là" : "Ces lampes restent éteintes jusque-là"
        if !draft.anytimeLamps.isEmpty { return "\(wait), puis \(one ? "rejoint" : "rejoignent") les autres." }
        return draft.daylightStartTime == nil ? "\(wait). S’il fait encore nuit au réveil, rien ne s’allume." : "\(wait)."
    }

    /// Une seule heure pour toutes les lampes qui attendent le jour.
    private var daylightStartRow: some View {
        ValueRow(title: "À partir de") {
            // Très grands caractères : l'heure passe à la ligne au lieu d'écraser le texte.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { daylightStartControls }
                VStack(alignment: .leading, spacing: 8) { daylightStartControls }
            }
        }
    }

    @ViewBuilder private var daylightStartControls: some View {
        let value = model.draft.daylightStartTime == nil ? "Lever du soleil" : "Heure précise"
        Menu {
            Picker("À partir de", selection: usesChosenTime) {
                Text("Lever du soleil").tag(false)
                Text("Heure précise").tag(true)
            }
            .pickerStyle(.inline)
        } label: {
            menuLabel(value)
        }
        .accessibilityLabel("Le jour commence")
        .accessibilityValue(value)
        if model.draft.daylightStartTime != nil {
            DatePicker("Heure du jour", selection: daylightDate, displayedComponents: .hourAndMinute)
                .labelsHidden()
        }
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).multilineTextAlignment(.leading)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small).accessibilityHidden(true)
        }
        .frame(minHeight: 28)
        .contentShape(.rect)
    }

    private var rampSection: some View {
        GlassCard(title: "Montée", note: "La lumière est au maximum à l’heure du réveil.") {
            slider("La lumière commence", \.durationMinutes, in: WakeSettings.durationRange, unit: "min avant", spokenUnit: "minutes avant le réveil")
            slider("Luminosité finale", \.finalBrightness, in: WakeSettings.brightnessRange, unit: "%", spokenUnit: "pour cent")
            Group {
                Button("Voir la lumière finale", systemImage: "lightbulb.fill") { model.startPreview() }
                    .accessibilityHint("Tes lampes s’allument à cette luminosité, jusqu’à ce que tu arrêtes.")
                Button("Essayer en une minute", systemImage: "play.fill") { model.startTest() }
                    .accessibilityHint("Tes lampes s’allument, puis reviennent à leur état.")
            }
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 28)
            .disabled(model.isBusy || model.draft.lampIDs.isEmpty)
        }
    }

    private func slider(_ title: String, _ path: WritableKeyPath<WakeSettings, Int>, in range: ClosedRange<Int>, unit: String, spokenUnit: String) -> some View {
        let value = model.draft[keyPath: path]
        return VStack(alignment: .leading) {
            // Le curseur annonce déjà le titre et la valeur.
            ValueRow(title, "\(value) \(unit)").accessibilityHidden(true)
            Slider(value: number(path), in: Double(range.lowerBound)...Double(range.upperBound), step: 5) { Text(title) }
                .tint(Theme.coral)
                .accessibilityValue("\(value) \(spokenUnit)")
        }
    }

    // MARK: Liaisons

    private var manualDate: Binding<Date> {
        date { model.draft.manualTime } set: { model.draft.manualTime = $0 }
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

    private func waitsForDaylight(_ lamp: UUID) -> Binding<Bool> {
        Binding { model.draft.daylightLamps.contains(lamp) } set: { waits in
            var lamps = model.draft.daylightLampIDs ?? []
            if waits { lamps.insert(lamp) } else { lamps.remove(lamp) }
            model.draft.daylightLampIDs = lamps.isEmpty ? nil : lamps
        }
    }

    private static let suggestedDaylight = ClockTime(hour: 8, minute: 0)

    private var usesChosenTime: Binding<Bool> {
        Binding { model.draft.daylightStartTime != nil } set: {
            model.draft.daylightStartTime = $0 ? model.draft.daylightStartTime ?? Self.suggestedDaylight : nil
        }
    }

    private var daylightDate: Binding<Date> {
        date { model.draft.daylightStartTime ?? Self.suggestedDaylight } set: { model.draft.daylightStartTime = $0 }
    }

    private func date(_ get: @escaping () -> ClockTime, set: @escaping (ClockTime) -> Void) -> Binding<Date> {
        Binding {
            let t = get()
            return Calendar.current.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: .now) ?? .now
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            set(ClockTime(hour: c.hour ?? 7, minute: c.minute ?? 0))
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
        .foregroundStyle(Theme.accent)
        .frame(minHeight: 28)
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
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(isOn ? Theme.inkOnLight : Theme.ink)
                        .glass(.circle, tint: isOn ? Theme.peach : nil, interactive: true)
                        .contentShape([.interaction, .accessibility], .rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Barre de progression qui glisse sans à-coups : le ressort garde son élan quand la valeur change en route.
struct SmoothBar: View {
    let value: Double

    var body: some View {
        Capsule()
            .fill(Theme.ink.opacity(0.15))
            .overlay {
                GeometryReader { geo in
                    Capsule().fill(Theme.coral).frame(width: max(5, geo.size.width * value))
                }
            }
            .clipShape(.capsule)
            .frame(height: 5)
            .animation(.smooth(duration: 1.2), value: value)
            .accessibilityElement()
            .accessibilityLabel("Progression")
            .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// La capsule flottante : action principale, avancement, ou confirmation.
struct ProgramBar: View {
    let model: AppModel
    @State private var confirmsStop = false

    var body: some View {
        HStack(spacing: 10) {
            main
            if model.active != nil && !model.isBusy { stopButton }
        }
        // Reste lisible sans cacher la moitié de l'écran.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .sensoryFeedback(.success, trigger: isUpToDate) { !$0 && $1 }
        .onChange(of: isUpToDate) { if isUpToDate { AccessibilityNotification.Announcement("Réveil programmé").post() } }
    }

    private var stopButton: some View {
        Button { confirmsStop = true } label: {
            Image(systemName: "power")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 56, height: 56)
                .glass(.circle, interactive: true)
                .contentShape([.interaction, .accessibility], .circle)
        }
        .buttonStyle(SoftButtonStyle())
        .accessibilityLabel("Arrêter ce réveil")
        .confirmationDialog("Arrêter le réveil lumineux ?", isPresented: $confirmsStop, titleVisibility: .visible) {
            Button("Arrêter le réveil", role: .destructive) { Task { await model.stop() } }
        } message: {
            Text("Aube retirera de Maison les scènes et automatisations qu’elle a créées.")
        }
    }

    private var main: some View {
        Group {
            switch model.activity {
            case .programming(let value):
                VStack(alignment: .leading, spacing: 8) {
                    Text("Enregistrement dans Maison…").font(.footnote)
                    SmoothBar(value: value)
                }
                .pill()
            case .stopping:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Nettoyage de Maison…")
                }
                .pill()
            case .testing(let level):
                running("Essai en cours : \(level) %", "Garde Aube ouverte", stop: "Arrêter l’essai")
            case .previewing:
                running("Lumière finale : \(model.draft.finalBrightness) %", "Ajuste-la avec le curseur", stop: "Arrêter l’aperçu")
            case nil:
                if isUpToDate && model.programmer.activeIsHealthy {
                    Label("Réveil programmé", systemImage: "checkmark").fontWeight(.medium).pill()
                } else {
                    Button { Task { await model.program() } } label: {
                        VStack(spacing: 2) {
                            Text(title).fontWeight(.semibold)
                            if let blocker = model.blocker { Text(blocker).font(.footnote) }
                        }
                        .foregroundStyle(model.blocker == nil ? Theme.inkOnLight : Theme.ink)
                        .pill(tint: model.blocker == nil ? Theme.peach : nil, interactive: model.blocker == nil)
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(model.blocker != nil)
                }
            }
        }
    }

    private func running(_ title: String, _ detail: String, stop: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).monospacedDigit()
                Text(detail).font(.footnote)
            }
            Spacer()
            Button("Arrêter") { model.cancelTest() }
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
                .accessibilityLabel(stop)
        }
        .pill()
    }

    private var isUpToDate: Bool { model.active != nil && !model.hasUnsavedChanges }

    private var title: String {
        if model.active == nil { return "Programmer le réveil" }
        if !model.programmer.activeIsHealthy { return "Reprogrammer le réveil" }
        return "Mettre à jour le réveil"
    }
}

private extension View {
    func pill(tint: Color? = nil, interactive: Bool = false) -> some View {
        padding(.horizontal, 24)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.capsule)
            .glass(.capsule, tint: tint, interactive: interactive)
    }

    /// Flou en dégradé sous la barre. Demandé explicitement : avec le style automatique
    /// d'iOS 27, il disparaissait par moments, par exemple pendant l'essai.
    @ViewBuilder func softBottomEdge() -> some View {
        if #available(iOS 26.0, *) { scrollEdgeEffectStyle(.soft, for: .bottom) } else { self }
    }

    /// Dès iOS 26, le contenu s'estompe en passant sous la barre.
    @ViewBuilder func floatingBar(@ViewBuilder _ bar: () -> some View) -> some View {
        if #available(iOS 26.0, *) { safeAreaBar(edge: .bottom, content: bar) } else { safeAreaInset(edge: .bottom, content: bar) }
    }
}
