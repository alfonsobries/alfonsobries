import FamilyControls
import SwiftUI

@Observable
final class BlockingStore {
    private(set) var plan = Blocking.load()
    /// What this phone asked the other parent for, and the answers.
    private(set) var asks = Unlocks.load()
    var problem: String?
    var notice: String?
    /// Read again when the app comes back: the permission can be taken away in Ajustes.
    private(set) var authorization = AuthorizationCenter.shared.authorizationStatus
    var isAuthorized: Bool { authorization == .approved || isPreview }

    func checkAuthorization() { authorization = AuthorizationCenter.shared.authorizationStatus }

    /// Sample groups have no real apps; screenshots treat them as if they had.
    func hasApps(_ group: BlockGroup) -> Bool { group.hasApps || isPreview }

    func isLocked(_ group: BlockGroup, at now: Date = .now) -> Bool {
        hasApps(group) && group.schedule.isBlocked(at: now)
    }

    var isAnyLocked: Bool { plan.groups.contains { isLocked($0) } }

    /// The simulator can't grant Screen Time, so screenshots run on sample groups.
    private var isPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["BLOCKING_PREVIEW"] != nil
        #else
        false
        #endif
    }

    init() {
        // It belongs to one person: anybody else's phone never has it.
        if plan.blocksAdult, let person = Session.shared.person, person.member != .alfonso {
            plan.blocksAdult = false
            Blocking.save(plan)
        }
        #if DEBUG
        if isPreview {
            let weekend = BlockSchedule.Rule(name: "Fin de semana", kind: .daily, days: [5, 6], start: 7 * 60, end: 19 * 60)
            plan.groups = [
                BlockGroup(name: "Trabajo", schedule: BlockSchedule(rules: [weekend], breaks: [.init(start: 10 * 60, length: 15), .init(start: 13 * 60, length: 15), .init(start: 16 * 60, length: 15)])),
                BlockGroup(name: "Redes", schedule: BlockSchedule(rules: [weekend], breaks: [.init(start: 13 * 60, length: 30)])),
            ]
            Blocking.save(plan)
        }
        #endif
    }

    func authorize() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        } catch {
            problem = "No se dio permiso para bloquear apps."
        }
        checkAuthorization()
        if isAuthorized { catchUp() }
    }

    /// The system may have missed a start or an end while the phone was off,
    /// and an answer may have come while nobody looked.
    func catchUp() {
        // A widget may have blocked a group meanwhile.
        if !isPreview { plan = Blocking.load() }
        asks = Unlocks.load()
        Blocking.apply(plan)
        Task {
            if await Self.refreshUnlocks() { asks = Unlocks.load() }
        }
    }

    /// Reads the answers to requests still waiting and frees what was given.
    @discardableResult
    static func refreshUnlocks() async -> Bool {
        guard AuthorizationCenter.shared.authorizationStatus == .approved, Unlocks.load().contains(where: { $0.status == .pending }) else { return false }
        let changed = await Unlocks.refresh()
        if changed {
            Blocking.apply()
            Blocking.monitorUnlocks()
        }
        return changed
    }

    /// Asks the other parent for time on one app, or on a whole group when the
    /// shield couldn't. Returns why it wasn't sent, if it wasn't.
    func ask(for draft: Unlocks.Draft, minutes: Int, message: String? = nil) async -> String? {
        do {
            _ = try await Unlocks.request(group: draft.groupName, name: draft.name, application: draft.application, domain: draft.domain, minutes: minutes, message: message, wholeGroup: draft.wholeGroup)
            asks = Unlocks.load()
            notice = "Le pediste \(BlockText.duration(minutes)) a \(Unlocks.partnerName) para \(draft.subject). Te aviso cuando responda."
            return nil
        } catch let Unlocks.Failure.refused(message) {
            return message
        } catch {
            return "No se pudo enviar. Revisa tu conexión."
        }
    }

    /// Requests about this group: asked from its shield or for all of it.
    func asks(for group: BlockGroup) -> [Unlocks.Ask] {
        asks.filter { ask in
            ask.group == group.id || plan.group(for: ask.application, domain: ask.domain)?.id == group.id
        }
    }

    /// Saves a change and hands it to the system. One the system can't take
    /// is not saved, and says why.
    @discardableResult
    func update(_ change: (inout Blocking.Plan) -> Void) -> Bool {
        var fresh = plan
        change(&fresh)
        if !isPreview, let reason = BlockLock.problem(from: plan, to: fresh, at: .now) {
            problem = reason
            return false
        }
        if let reason = BlockText.problem(with: fresh) {
            problem = reason
            return false
        }
        let removed = plan.groups.filter { old in !fresh.groups.contains { $0.id == old.id } }
        plan = fresh
        Blocking.save(fresh)
        if isPreview { return true }
        for group in removed { group.store.clearAllSettings() }
        do {
            try Blocking.monitor(fresh)
        } catch {
            problem = "El sistema no aceptó los horarios: \(error.localizedDescription)"
        }
        Blocking.apply(fresh)
        return true
    }

    func update(group id: BlockGroup.ID, _ change: @escaping (inout BlockGroup) -> Void) {
        update { plan in
            if let index = plan.groups.firstIndex(where: { $0.id == id }) { change(&plan.groups[index]) }
        }
    }

    func block(_ group: BlockGroup, for duration: TimeInterval?) {
        update(group: group.id) { $0.schedule.manual = .block(until: duration.map { .now.addingTimeInterval($0) }) }
    }

    func followSchedule(_ group: BlockGroup) { update(group: group.id) { $0.schedule.manual = nil } }

    func save(_ group: BlockGroup) -> Bool {
        update { plan in
            if let index = plan.groups.firstIndex(where: { $0.id == group.id }) { plan.groups[index] = group } else { plan.groups.append(group) }
        }
    }

    func delete(_ group: BlockGroup) { update { $0.groups.removeAll { $0.id == group.id } } }

    /// A link can't loosen a group that is blocked now: those stay as they are.
    func load(_ setup: BlockingSetup) {
        update { plan in
            let locked = plan.groups.filter { self.isLocked($0) }
            var fresh = setup.groups(replacing: plan.groups)
            for group in locked {
                if let index = fresh.firstIndex(where: { $0.id == group.id }) { fresh[index] = group } else { fresh.append(group) }
            }
            plan.groups = fresh
        }
    }

    /// Takes every shield down and turns every schedule off; the apps chosen stay.
    func turnEverythingOff() {
        update { plan in
            for group in plan.groups.indices {
                plan.groups[group].schedule.manual = nil
                for rule in plan.groups[group].schedule.rules.indices { plan.groups[group].schedule.rules[rule].isOn = false }
            }
        }
    }
}

/// Blocks groups of apps on their own schedules or by hand, through Screen Time.
struct BlockingScreen: View {
    @State private var store = BlockingStore()
    @State private var picking: BlockGroup.ID?
    @State private var editing: BlockGroup?
    @State private var isConfirmingOff = false
    @State private var router = Router.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if store.isAuthorized {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            VStack(spacing: 14) {
                                ForEach(store.plan.groups) { group in
                                    GroupCard(group: group, store: store, now: context.date) { picking = group.id } edit: { editing = group }
                                }
                            }
                        }
                        if store.plan.groups.isEmpty { emptyCard }
                        Button { editing = BlockGroup(name: "", schedule: BlockSchedule(rules: [.init(name: "Fin de semana", kind: .daily, days: [5, 6], start: 7 * 60, end: 19 * 60)])) } label: {
                            Label("Agregar grupo", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered).tint(.indigo)
                        if Session.shared.person?.member == .alfonso, !store.plan.blocksAdult { AdultCard(store: store) }
                        Text("No elijas esta app ni su categoría (Utilidades): aquí están los botones para desbloquear.")
                            .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                        if !store.plan.groups.isEmpty, !store.isAnyLocked {
                            Button("Quitar todos los bloqueos", role: .destructive) { isConfirmingOff = true }
                                .font(.subheadline).padding(.top, 6)
                        }
                    } else {
                        permissionCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Bloqueo")
            .toolbar { CloseAppButton() }
            .familyActivityPicker(isPresented: Binding { picking != nil } set: { if !$0 { picking = nil } }, selection: Binding {
                store.plan.groups.first { $0.id == picking }?.selection ?? FamilyActivitySelection()
            } set: { selection in
                if let picking { store.update(group: picking) { $0.selection = selection } }
            })
            .sheet(item: $editing) { group in
                GroupEditor(group: group, isNew: !store.plan.groups.contains { $0.id == group.id }, isLocked: store.isLocked(group), store: store)
            }
            .sheet(item: $router.unlockDraft) { draft in
                UnlockAskSheet(draft: draft) { minutes, message in await store.ask(for: draft, minutes: minutes, message: message) }
            }
            .confirmationDialog("¿Quitar todos los bloqueos?", isPresented: $isConfirmingOff, titleVisibility: .visible) {
                Button("Quitar y apagar los horarios", role: .destructive) { store.turnEverythingOff() }
            } message: {
                Text("Las apps quedan libres y los horarios apagados. Las apps elegidas se guardan.")
            }
            .confirmationDialog(setupTitle, isPresented: Binding { router.blockingSetup != nil } set: { if !$0 { router.blockingSetup = nil } }, titleVisibility: .visible) {
                Button("Cargar") {
                    if let setup = router.blockingSetup { store.load(setup) }
                    router.blockingSetup = nil
                }
            } message: {
                Text(setupMessage)
            }
        }
        .problem("Bloqueo", $store.problem)
        .alert("Solicitud enviada", isPresented: Binding { store.notice != nil } set: { if !$0 { store.notice = nil } }) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text(store.notice ?? "")
        }
        .onAppear { if store.isAuthorized { store.catchUp() } }
        .onChange(of: phase) { _, phase in
            guard phase == .active else { return }
            store.checkAuthorization()
            if store.isAuthorized { store.catchUp() }
        }
    }

    private var setupTitle: String {
        let names = router.blockingSetup?.groups.map(\.name) ?? []
        return names.count == 1 ? "¿Cargar el grupo \(names[0])?" : "¿Cargar \(names.count) grupos?"
    }

    private var setupMessage: String {
        let names = (router.blockingSetup?.groups.map(\.name) ?? []).joined(separator: ", ")
        return "\(names). Reemplazan tus grupos de ahora; uno con el mismo nombre conserva sus apps. Después elige las apps de cada uno."
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sin grupos").font(.headline)
            Text("Un grupo junta apps con su propio horario, por ejemplo las redes sociales los fines de semana.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18)
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "hourglass").font(.largeTitle).foregroundStyle(.indigo)
            Text(store.authorization == .denied ? "Sin permiso de Tiempo en pantalla" : "Bloquea apps con horario").font(.title3.weight(.semibold))
            Text(store.authorization == .denied
                ? "Sin ese permiso no se bloquea nada. Tus grupos y horarios siguen guardados."
                : "Usa Tiempo en pantalla de este iPhone. Las apps de cada grupo se tapan durante sus horarios o cuando las bloquees a mano.")
                .foregroundStyle(.secondary)
            Button {
                Task { await store.authorize() }
            } label: {
                Text("Dar permiso").frame(maxWidth: .infinity).frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(.indigo)
        }
        .card(padding: 18)
    }
}

/// Offers Apple's filter of adult sites. Once on it can't be turned off, so there is nothing left to show.
private struct AdultCard: View {
    let store: BlockingStore
    @State private var isConfirming = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sitios para adultos").font(.headline)
                Text("A toda hora, con el filtro de Apple. También quita la navegación privada de Safari.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Bloquear") { isConfirming = true }.buttonStyle(.bordered).tint(.indigo)
        }
        .card(padding: 18)
        .confirmationDialog("¿Bloquear los sitios para adultos?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Bloquear para siempre") { store.update { $0.blocksAdult = true } }
        } message: {
            Text("Después no se puede apagar desde la app.")
        }
    }
}

private struct GroupCard: View {
    let group: BlockGroup
    let store: BlockingStore
    let now: Date
    let pick: () -> Void
    let edit: () -> Void

    var body: some View {
        let schedule = group.schedule
        let hasApps = store.hasApps(group)
        let asks = store.asks(for: group)
        let wholeGroupFree = asks.contains { $0.group == group.id && $0.isFree(at: now) }
        let blocked = hasApps && schedule.isBlocked(at: now) && !wholeGroupFree
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: blocked ? "lock.fill" : "lock.open")
                    .font(.headline).foregroundStyle(blocked ? .white : .secondary)
                    .frame(width: 44, height: 44)
                    .background(blocked ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).font(.headline).lineLimit(1)
                    Text(hasApps ? BlockText.reason(schedule, at: now) : "Elige sus apps para empezar")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Button("Editar \(group.name)", systemImage: "slider.horizontal.3", action: edit)
                    .labelStyle(.iconOnly).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityElement(children: .combine)

            Button {
                if store.isLocked(group, at: now) {
                    store.problem = BlockLock.message
                } else {
                    pick()
                }
            } label: {
                HStack(spacing: 8) {
                    if group.hasApps {
                        AppIcons(selection: group.selection)
                    } else {
                        Label("Elegir apps", systemImage: "plus.app").font(.subheadline.weight(.semibold))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 40)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.hasApps ? "Cambiar apps de \(group.name)" : "Elegir apps de \(group.name)")

            ForEach(asks.filter { $0.isFree(at: now) || $0.isWaiting(at: now) }, id: \.id) { ask in
                Label(askText(ask), systemImage: ask.isFree(at: now) ? "lock.open" : "hourglass")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

            if hasApps {
                HStack(spacing: 10) {
                    if blocked {
                        Menu {
                            ForEach(Unlocks.choices, id: \.self) { minutes in
                                Button(BlockText.duration(minutes)) { Task { store.problem = await store.ask(for: wholeGroup, minutes: minutes) } }
                            }
                            Button("Con un mensaje", systemImage: "text.bubble") { Router.shared.unlockDraft = wholeGroup }
                        } label: {
                            pill("Pedirle a \(Unlocks.partnerName)", systemImage: "person.badge.clock", prominent: true)
                        }
                    } else {
                        Menu {
                            Button("30 minutos") { store.block(group, for: 30 * 60) }
                            Button("1 hora") { store.block(group, for: 60 * 60) }
                            Button("2 horas") { store.block(group, for: 2 * 60 * 60) }
                            Button("4 horas") { store.block(group, for: 4 * 60 * 60) }
                        } label: {
                            pill("Bloquear", systemImage: "lock", prominent: true)
                        }
                        if schedule.manual != nil {
                            Button { store.followSchedule(group) } label: { pill("Volver al horario", systemImage: "calendar", prominent: false) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .card(padding: 18)
        .sensoryFeedback(.impact, trigger: blocked)
    }

    private var wholeGroup: Unlocks.Draft { .init(groupName: group.name, wholeGroup: group.id) }

    private func pill(_ title: String, systemImage: String, prominent: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).frame(minHeight: 40)
            .foregroundStyle(prominent ? .white : .primary)
            .background(prominent ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
    }

    private func askText(_ ask: Unlocks.Ask) -> String {
        let partner = Unlocks.partnerName
        if ask.isFree(at: now), let until = ask.until {
            return "\(partner) liberó \(ask.name) hasta \(BlockText.when(until, now: now))"
        }
        return "Esperando a \(partner): \(ask.name)"
    }
}

private struct AppIcons: View {
    let selection: FamilyActivitySelection

    var body: some View {
        let apps = Array(selection.applicationTokens)
        let categories = Array(selection.categoryTokens)
        let sites = selection.webDomainTokens.count
        HStack(spacing: 6) {
            ForEach(apps.prefix(6), id: \.self) { Label($0).labelStyle(.iconOnly).frame(width: 30, height: 30) }
            ForEach(categories.prefix(max(0, 6 - apps.count)), id: \.self) { Label($0).labelStyle(.iconOnly).frame(width: 30, height: 30) }
            let rest = max(0, apps.count + categories.count - 6)
            if rest > 0 { Text("+\(rest)").font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
            if sites > 0 { Label(sites == 1 ? "1 sitio" : "\(sites) sitios", systemImage: "globe").font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

private struct GroupEditor: View {
    @State var group: BlockGroup
    let isNew: Bool
    let isLocked: Bool
    let store: BlockingStore
    @State private var editingRule: BlockSchedule.Rule?
    @State private var isConfirmingDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if isLocked {
                    Section {
                        Label("Está bloqueado ahora. Puedes verlo, pero los cambios esperan a que termine el bloqueo.", systemImage: "lock.fill")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Group {
                Section { TextField("Nombre del grupo", text: $group.name) }

                Section {
                    ForEach(group.schedule.rules) { rule in
                        HStack(spacing: 12) {
                            Button { editingRule = rule } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.name).foregroundStyle(.primary)
                                    Text(BlockText.describe(rule)).font(.footnote).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            Toggle(rule.name, isOn: ruleIsOn(rule)).labelsHidden().tint(.indigo)
                        }
                    }
                    .onDelete { group.schedule.rules.remove(atOffsets: $0) }
                    Button("Agregar horario", systemImage: "plus") {
                        editingRule = BlockSchedule.Rule(name: "Horario", kind: .daily, days: [5, 6], start: 7 * 60, end: 19 * 60)
                    }
                } header: {
                    Text("Horarios")
                }

                Section {
                    ForEach($group.schedule.breaks) { $pause in
                        HStack {
                            DatePicker("Descanso", selection: minutes($pause.start), displayedComponents: .hourAndMinute).labelsHidden()
                            Spacer()
                            Picker("Duración", selection: $pause.length) {
                                ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { Text("\($0) min").tag($0) }
                            }
                            .labelsHidden()
                        }
                    }
                    .onDelete { group.schedule.breaks.remove(atOffsets: $0) }
                    Button("Agregar descanso", systemImage: "plus") {
                        let last = group.schedule.breaks.map(\.start).max() ?? 10 * 60 - 3 * 60
                        group.schedule.breaks.append(.init(start: min(last + 3 * 60, 23 * 60), length: 15))
                    }
                } header: {
                    Text("Descansos")
                } footer: {
                    Text("Minutos libres todos los días, aunque el horario esté corriendo.")
                }

                if !isNew {
                    Section {
                        Button("Borrar grupo", role: .destructive) { isConfirmingDelete = true }
                    }
                }
                }
                .disabled(isLocked)
            }
            .navigationTitle(isNew ? "Nuevo grupo" : group.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        group.schedule.breaks.sort { $0.start < $1.start }
                        if store.save(group) { dismiss() }
                    }
                    .disabled(isLocked || group.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(item: $editingRule) { rule in
                RuleEditor(rule: rule, isNew: !group.schedule.rules.contains { $0.id == rule.id }) { saved in
                    if let index = group.schedule.rules.firstIndex(where: { $0.id == saved.id }) { group.schedule.rules[index] = saved } else { group.schedule.rules.append(saved) }
                } delete: { gone in
                    group.schedule.rules.removeAll { $0.id == gone.id }
                }
            }
            .confirmationDialog("¿Borrar \(group.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Borrar grupo", role: .destructive) {
                    store.delete(group)
                    dismiss()
                }
            } message: {
                Text("Sus apps quedan libres.")
            }
            .problem("Bloqueo", Binding { store.problem } set: { store.problem = $0 })
        }
    }

    private func ruleIsOn(_ rule: BlockSchedule.Rule) -> Binding<Bool> {
        Binding { rule.isOn } set: { on in
            if let index = group.schedule.rules.firstIndex(where: { $0.id == rule.id }) { group.schedule.rules[index].isOn = on }
        }
    }

    private func minutes(_ value: Binding<Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: value.wrappedValue / 60, minute: value.wrappedValue % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            value.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

private struct RuleEditor: View {
    @State var rule: BlockSchedule.Rule
    let isNew: Bool
    let save: (BlockSchedule.Rule) -> Void
    let delete: (BlockSchedule.Rule) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Nombre", text: $rule.name) }
                Section {
                    Picker("Tipo", selection: $rule.kind) {
                        Text("Unos días").tag(BlockSchedule.Rule.Kind.daily)
                        Text("Un rango").tag(BlockSchedule.Rule.Kind.range)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(rule.kind == .daily ? "Las mismas horas en los días que elijas." : "De un día y hora a otro, cada semana. Por ejemplo, del viernes en la noche al domingo.")
                }
                if rule.kind == .daily {
                    Section("Días") {
                        HStack(spacing: 6) {
                            ForEach(0 ..< 7, id: \.self) { day in
                                let isOn = rule.days.contains(day)
                                Button {
                                    if isOn { rule.days.remove(day) } else { rule.days.insert(day) }
                                } label: {
                                    Text(BlockText.days[day].prefix(2).capitalized)
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .foregroundStyle(isOn ? .white : .primary)
                                        .background(isOn ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(BlockText.fullDays[day])
                                .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                        DatePicker("Desde", selection: minutes(\.start), displayedComponents: .hourAndMinute)
                        DatePicker("Hasta", selection: minutes(\.end), displayedComponents: .hourAndMinute)
                    }
                } else {
                    Section("Desde") {
                        dayPicker(\.startDay)
                        DatePicker("Hora", selection: minutes(\.start), displayedComponents: .hourAndMinute)
                    }
                    Section("Hasta") {
                        dayPicker(\.endDay)
                        DatePicker("Hora", selection: minutes(\.end), displayedComponents: .hourAndMinute)
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    }
                }
                if !isNew {
                    Section {
                        Button("Borrar horario", role: .destructive) {
                            delete(rule)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Nuevo horario" : "Horario")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        save(rule)
                        dismiss()
                    }
                    .disabled(problem != nil)
                }
            }
        }
    }

    private var problem: String? { BlockText.problem(with: rule) }

    private func dayPicker(_ keyPath: WritableKeyPath<BlockSchedule.Rule, Int>) -> some View {
        Picker("Día", selection: Binding { rule[keyPath: keyPath] } set: { rule[keyPath: keyPath] = $0 }) {
            ForEach(0 ..< 7, id: \.self) { Text(BlockText.fullDays[$0]).tag($0) }
        }
    }

    private func minutes(_ keyPath: WritableKeyPath<BlockSchedule.Rule, Int>) -> Binding<Date> {
        Binding {
            let value = rule[keyPath: keyPath]
            return Calendar.current.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            rule[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}
