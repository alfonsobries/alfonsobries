import FamilyControls
import SwiftUI

@Observable
final class BlockingStore {
    private(set) var plan = Blocking.load()
    var problem: String?
    var isAuthorized: Bool { AuthorizationCenter.shared.authorizationStatus == .approved }
    /// Bumped to recompute what depends on the authorization, which isn't observable.
    private(set) var authorizationChecks = 0

    func authorize() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        } catch {
            problem = "No se dio permiso para bloquear apps. Puedes darlo en Ajustes > Tiempo en pantalla."
        }
        authorizationChecks += 1
    }

    /// The system may have missed a start or an end while the phone was off.
    func catchUp() { Blocking.apply(plan) }

    func update(_ change: (inout Blocking.Plan) -> Void) {
        var plan = plan
        change(&plan)
        self.plan = plan
        Blocking.save(plan)
        do {
            try Blocking.monitor(plan)
        } catch {
            problem = "El sistema no aceptó los horarios: \(error.localizedDescription)"
        }
        Blocking.apply(plan)
    }

    func block(for duration: TimeInterval?) {
        update { $0.schedule.manual = .block(until: duration.map { .now.addingTimeInterval($0) }) }
    }

    func unblock(for duration: TimeInterval) {
        update { $0.schedule.manual = .unblock(until: .now.addingTimeInterval(duration)) }
    }

    /// Free until the schedule in force now ends.
    func unblockUntilScheduleEnds() {
        var schedule = plan.schedule
        schedule.manual = nil
        guard let end = schedule.change(after: .now) else { return }
        update { $0.schedule.manual = .unblock(until: end) }
    }

    func followSchedule() { update { $0.schedule.manual = nil } }

    func save(_ rule: BlockSchedule.Rule) {
        update { plan in
            if let index = plan.schedule.rules.firstIndex(where: { $0.id == rule.id }) {
                plan.schedule.rules[index] = rule
            } else {
                plan.schedule.rules.append(rule)
            }
        }
    }

    func delete(_ rule: BlockSchedule.Rule) { update { $0.schedule.rules.removeAll { $0.id == rule.id } } }

    /// Takes every shield down and turns every schedule off; the apps chosen stay.
    func turnEverythingOff() {
        update { plan in
            plan.schedule.manual = nil
            for index in plan.schedule.rules.indices { plan.schedule.rules[index].isOn = false }
        }
    }
}

/// Blocks chosen apps on a schedule or by hand, through Screen Time.
struct BlockingScreen: View {
    @State private var store = BlockingStore()
    @State private var isPicking = false
    @State private var editing: BlockSchedule.Rule?
    @State private var isConfirmingOff = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    let _ = store.authorizationChecks
                    if store.isAuthorized {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            StatusCard(store: store, now: context.date)
                        }
                        appsCard
                        schedulesCard
                        Button("Quitar todos los bloqueos", role: .destructive) { isConfirmingOff = true }
                            .font(.subheadline).padding(.top, 6)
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
            .familyActivityPicker(isPresented: $isPicking, selection: Binding { store.plan.selection } set: { selection in
                store.update { $0.selection = selection }
            })
            .sheet(item: $editing) { rule in
                RuleEditor(rule: rule, isNew: !store.plan.schedule.rules.contains { $0.id == rule.id }) { store.save($0) } delete: { store.delete($0) }
            }
            .confirmationDialog("¿Quitar todos los bloqueos?", isPresented: $isConfirmingOff, titleVisibility: .visible) {
                Button("Quitar y apagar los horarios", role: .destructive) { store.turnEverythingOff() }
            } message: {
                Text("Las apps quedan libres y los horarios apagados. Las apps elegidas se guardan.")
            }
        }
        .problem("Bloqueo", $store.problem)
        .onAppear { if store.isAuthorized { store.catchUp() } }
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "hourglass").font(.largeTitle).foregroundStyle(.indigo)
            Text("Bloquea apps con horario").font(.title3.weight(.semibold))
            Text("Usa Tiempo en pantalla de este iPhone. Las apps que elijas se tapan durante los horarios que pongas o cuando las bloquees a mano.")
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

    private var appsCard: some View {
        let selection = store.plan.selection
        let count = selection.applicationTokens.count + selection.categoryTokens.count + selection.webDomainTokens.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Apps").font(.headline)
                Spacer()
                Button(count == 0 ? "Elegir" : "Cambiar") { isPicking = true }
            }
            if count == 0 {
                Text("Todavía no eliges apps.").foregroundStyle(.secondary)
            } else {
                Text(summary(selection)).font(.subheadline).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Array(selection.applicationTokens), id: \.self) { token in
                            Label(token).labelStyle(.iconOnly).scaleEffect(1.4).frame(width: 40, height: 40)
                        }
                        ForEach(Array(selection.categoryTokens), id: \.self) { token in
                            Label(token).labelStyle(.iconOnly).scaleEffect(1.4).frame(width: 40, height: 40)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .card(padding: 18)
    }

    private var schedulesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Horarios").font(.headline)
                Spacer()
                Button("Agregar") { editing = BlockSchedule.Rule(name: "Fin de semana", kind: .range, start: 20 * 60, end: 22 * 60) }
            }
            if store.plan.schedule.rules.isEmpty {
                Text("Sin horarios. Agrega uno, por ejemplo de viernes en la noche al domingo.").foregroundStyle(.secondary)
            }
            ForEach(store.plan.schedule.rules) { rule in
                HStack(spacing: 12) {
                    Button { editing = rule } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).foregroundStyle(.primary)
                            Text(RuleText.describe(rule)).font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Toggle(rule.name, isOn: Binding { rule.isOn } set: { on in
                        var changed = rule
                        changed.isOn = on
                        store.save(changed)
                    })
                    .labelsHidden().tint(.indigo)
                }
                .frame(minHeight: 50)
            }
        }
        .card(padding: 18)
    }

    private func summary(_ selection: FamilyActivitySelection) -> String {
        var parts: [String] = []
        let apps = selection.applicationTokens.count
        let categories = selection.categoryTokens.count
        let sites = selection.webDomainTokens.count
        if apps > 0 { parts.append(apps == 1 ? "1 app" : "\(apps) apps") }
        if categories > 0 { parts.append(categories == 1 ? "1 categoría" : "\(categories) categorías") }
        if sites > 0 { parts.append(sites == 1 ? "1 sitio" : "\(sites) sitios") }
        return parts.joined(separator: ", ")
    }
}

private struct StatusCard: View {
    let store: BlockingStore
    let now: Date

    var body: some View {
        let schedule = store.plan.schedule
        let blocked = schedule.isBlocked(at: now)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: blocked ? "lock.fill" : "lock.open")
                    .font(.title2).foregroundStyle(blocked ? .white : .secondary)
                    .frame(width: 52, height: 52)
                    .background(blocked ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(blocked ? "Bloqueadas" : "Libres").font(.title3.weight(.semibold))
                    Text(reason(schedule, blocked: blocked)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                if blocked {
                    Menu {
                        Button("15 minutos") { store.unblock(for: 15 * 60) }
                        Button("30 minutos") { store.unblock(for: 30 * 60) }
                        Button("1 hora") { store.unblock(for: 60 * 60) }
                        if schedule.manual == nil, schedule.activeRule(at: now) != nil {
                            Button("Hasta que termine el horario") { store.unblockUntilScheduleEnds() }
                        }
                        if case .block = schedule.manual, schedule.activeRule(at: now) == nil {
                            Button("Desbloquear ya") { store.followSchedule() }
                        }
                    } label: {
                        pill("Desbloquear", systemImage: "lock.open", prominent: true)
                    }
                } else {
                    Menu {
                        Button("30 minutos") { store.block(for: 30 * 60) }
                        Button("1 hora") { store.block(for: 60 * 60) }
                        Button("2 horas") { store.block(for: 2 * 60 * 60) }
                        Button("4 horas") { store.block(for: 4 * 60 * 60) }
                        Button("Hasta que lo quite") { store.block(for: nil) }
                    } label: {
                        pill("Bloquear", systemImage: "lock", prominent: true)
                    }
                }
                if schedule.manual != nil {
                    Button { store.followSchedule() } label: { pill("Volver al horario", systemImage: "calendar", prominent: false) }
                        .buttonStyle(.plain)
                }
            }
        }
        .card(padding: 18)
        .sensoryFeedback(.impact, trigger: blocked)
    }

    private func pill(_ title: String, systemImage: String, prominent: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).frame(minHeight: 40)
            .foregroundStyle(prominent ? .white : .primary)
            .background(prominent ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
    }

    private func reason(_ schedule: BlockSchedule, blocked: Bool) -> String {
        let end = schedule.change(after: now).map(RuleText.when)
        switch schedule.manual {
        case .block(let until) where until.map({ now < $0 }) ?? true:
            return end.map { "A mano, hasta \($0)" } ?? "A mano, hasta que lo quites"
        case .unblock(let until) where now < until:
            return "Libres hasta \(RuleText.when(until))"
        default:
            if blocked, let rule = schedule.activeRule(at: now) {
                return end.map { "\(rule.name), hasta \($0)" } ?? rule.name
            }
            return end.map { "Siguiente bloqueo: \($0)" } ?? "Sin horarios prendidos"
        }
    }
}

enum RuleText {
    static let days = ["lun", "mar", "mié", "jue", "vie", "sáb", "dom"]
    static let fullDays = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"]

    static func time(_ minutes: Int) -> String {
        Format.time(Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now)
    }

    static func describe(_ rule: BlockSchedule.Rule) -> String {
        switch rule.kind {
        case .daily:
            let days = rule.days.count == 7 ? "Todos los días" : rule.days.sorted().map { Self.days[$0] }.joined(separator: ", ")
            return "\(days.isEmpty ? "Ningún día" : days) · \(time(rule.start)) a \(time(rule.end))"
        case .range:
            return "\(Self.days[rule.startDay]) \(time(rule.start)) a \(Self.days[rule.endDay]) \(time(rule.end))"
        }
    }

    /// Today's times alone; other days with their name.
    static func when(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return Format.time(date) }
        let day = (Calendar.current.component(.weekday, from: date) + 5) % 7
        return "\(days[day]) \(Format.time(date))"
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
                                    Text(RuleText.days[day].prefix(2).capitalized)
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .foregroundStyle(isOn ? .white : .primary)
                                        .background(isOn ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(RuleText.fullDays[day])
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
                    .disabled(!isValid)
                }
            }
        }
    }

    /// The system wakes the monitor only for stretches of at least 15 minutes.
    private var isValid: Bool {
        !rule.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !rule.windows.isEmpty
            && rule.windows.allSatisfy { $0.count >= 15 }
    }

    private func dayPicker(_ keyPath: WritableKeyPath<BlockSchedule.Rule, Int>) -> some View {
        Picker("Día", selection: Binding { rule[keyPath: keyPath] } set: { rule[keyPath: keyPath] = $0 }) {
            ForEach(0 ..< 7, id: \.self) { Text(RuleText.fullDays[$0]).tag($0) }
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
