import SwiftUI
import UniformTypeIdentifiers

/// Every group with its sites, apps and schedules.
struct GroupsWindow: View {
    @Bindable var blocking: BlockGuard
    @State private var selected: UUID?
    @State private var isImporting = false

    var body: some View {
        NavigationSplitView {
            List(blocking.plan.groups, selection: $selected) { group in
                Label(group.name, systemImage: blocking.blockedGroups.contains { $0.id == group.id } ? "lock.fill" : "lock.open").tag(group.id)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210)
            .toolbar {
                ToolbarItemGroup {
                    Button("Importar", systemImage: "square.and.arrow.down") { isImporting = true }.help("Cargar grupos de un archivo")
                    Button("Agregar grupo", systemImage: "plus", action: add).help("Agregar grupo")
                }
            }
        } detail: {
            if let group = blocking.plan.groups.first(where: { $0.id == selected }) {
                GroupForm(group: Binding { group } set: { blocking.save($0) }, isLocked: MacLock.isLocked(group, at: blocking.now)) {
                    blocking.change { $0.groups.removeAll { $0.id == group.id } }
                    if !blocking.plan.groups.contains(where: { $0.id == group.id }) { selected = nil }
                }
                .id(group.id)
            } else {
                ContentUnavailableView("Elige un grupo", systemImage: "lock", description: Text("Cada uno tiene sus sitios, sus apps y sus horarios."))
            }
        }
        .onAppear { selected = selected ?? blocking.plan.groups.first?.id }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            blocking.change { $0 = try PlanImport.read(Data(contentsOf: result.get())).merged(into: $0) }
        }
        .alert("No se pudo", isPresented: Binding { blocking.problem != nil } set: { if !$0 { blocking.problem = nil } }) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text(blocking.problem ?? "")
        }
    }

    private func add() {
        var group = MacGroup(name: "Grupo nuevo")
        group.schedule.rules = [.init(name: "Horario", kind: .daily, days: Set(0 ..< 5), start: 9 * 60, end: 13 * 60)]
        blocking.save(group)
        selected = group.id
    }
}

private struct GroupForm: View {
    @Binding var group: MacGroup
    let isLocked: Bool
    let delete: () -> Void
    @State private var name = ""
    @State private var isPasting = false
    @State private var isShowingSites = false
    @State private var isPickingApps = false
    @State private var isDeleting = false

    var body: some View {
        Form {
            if isLocked {
                Label("Está bloqueado. Puedes agregarle sitios y apps; lo demás, cuando termine.", systemImage: "lock.fill").foregroundStyle(.secondary)
            }
            Section {
                TextField("Nombre", text: $name).onSubmit(rename).onDisappear(perform: rename)
            }
            Section("Sitios") {
                HStack {
                    Text(group.sites.count == 1 ? "1 sitio" : "\(group.sites.count) sitios")
                    Spacer()
                    if !group.sites.isEmpty { Button("Ver") { isShowingSites = true } }
                    Button("Agregar…") { isPasting = true }
                }
            }
            Section("Apps") {
                ForEach(group.apps, id: \.self) { id in
                    HStack {
                        AppLabel(id: id)
                        Spacer()
                        Button("Quitar", systemImage: "minus.circle") { group.apps.removeAll { $0 == id } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                Button("Agregar apps…") { isPickingApps = true }
            }
            Group {
            Section("Horarios") {
                ForEach($group.schedule.rules) { $rule in
                    RuleRow(rule: $rule) { group.schedule.rules.removeAll { $0.id == rule.id } }
                }
                Button("Agregar horario") {
                    group.schedule.rules.append(.init(name: "Horario", kind: .daily, days: Set(0 ..< 5), start: 15 * 60, end: 18 * 60))
                }
            }
            Section("Descansos") {
                ForEach($group.schedule.breaks) { $pause in
                    HStack {
                        MinutePicker(title: "Empieza", minutes: $pause.start)
                        Spacer()
                        Text("\(pause.length) min").monospacedDigit()
                        Stepper("Duración", value: $pause.length, in: 5 ... 120, step: 5).labelsHidden()
                        Button("Quitar", systemImage: "minus.circle") { group.schedule.breaks.removeAll { $0.id == pause.id } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                Button("Agregar descanso") { group.schedule.breaks.append(.init(start: 11 * 60, length: 10)) }
            }
            }
            .disabled(isLocked)
            Section { Button("Borrar grupo", role: .destructive) { isDeleting = true }.disabled(isLocked) }
        }
        .formStyle(.grouped)
        .navigationTitle(group.name)
        .onAppear { name = group.name }
        .sheet(isPresented: $isPasting) {
            PasteSites { sites in
                let known = Set(group.sites)
                group.sites += sites.filter { !known.contains($0) }
            }
        }
        .sheet(isPresented: $isShowingSites) { SiteList(sites: $group.sites) }
        .fileImporter(isPresented: $isPickingApps, allowedContentTypes: [.application], allowsMultipleSelection: true) { result in
            let ids = ((try? result.get()) ?? []).compactMap { Bundle(url: $0)?.bundleIdentifier }
            group.apps += ids.filter { !group.apps.contains($0) && !BlockGuard.untouchable.contains($0) }
        }
        .fileDialogDefaultDirectory(.applicationDirectory)
        .confirmationDialog("¿Borrar \"\(group.name)\"?", isPresented: $isDeleting) {
            Button("Borrar", role: .destructive, action: delete)
        } message: {
            Text("Se borran sus sitios, apps y horarios.")
        }
    }

    private func rename() {
        let given = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if given.isEmpty { name = group.name } else if given != group.name { group.name = given }
    }
}

private struct AppLabel: View {
    let id: String

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        HStack(spacing: 8) {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
            } else {
                Image(systemName: "app.dashed").frame(width: 20, height: 20)
            }
            Text(url?.deletingPathExtension().lastPathComponent ?? id)
        }
    }
}

private struct RuleRow: View {
    @Binding var rule: BlockSchedule.Rule
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Nombre del horario", text: $rule.name).labelsHidden().textFieldStyle(.plain)
                Spacer()
                Toggle(rule.name, isOn: $rule.isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
                Button("Quitar", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            if rule.kind == .daily {
                HStack(spacing: 5) {
                    ForEach(0 ..< 7, id: \.self) { day in
                        let isOn = rule.days.contains(day)
                        Button {
                            if isOn { rule.days.remove(day) } else { rule.days.insert(day) }
                        } label: {
                            Text(BlockText.days[day].prefix(2).capitalized).font(.caption.weight(.medium))
                                .frame(width: 30, height: 24)
                                .foregroundStyle(isOn ? .white : .primary)
                                .background(isOn ? AnyShapeStyle(.indigo) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(BlockText.fullDays[day])
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                    Spacer()
                    if !rule.isAllDay {
                        MinutePicker(title: "De", minutes: $rule.start)
                        MinutePicker(title: "a", minutes: $rule.end)
                    }
                }
                Toggle("Todo el día", isOn: Binding { rule.isAllDay } set: { allDay in
                    rule.start = allDay ? 0 : 9 * 60
                    rule.end = allDay ? 0 : 13 * 60
                })
                .toggleStyle(.checkbox)
            } else {
                Text(BlockText.describe(rule)).foregroundStyle(.secondary)
            }
            if let problem = BlockText.problem(with: rule) { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
    }
}

private struct MinutePicker: View {
    let title: String
    @Binding var minutes: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            DatePicker(title, selection: date, displayedComponents: .hourAndMinute).labelsHidden()
        }
        .fixedSize()
    }

    private var date: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

private struct PasteSites: View {
    let add: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let sites = Sites.parse(text)
        VStack(alignment: .leading, spacing: 12) {
            Text("Agregar sitios").font(.headline)
            Text("Pega la lista: uno por línea o separados por comas.").foregroundStyle(.secondary)
            TextEditor(text: $text).font(.body.monospaced()).frame(height: 220).accessibilityLabel("Lista de sitios")
            HStack {
                Text(sites.count == 1 ? "1 sitio" : "\(sites.count) sitios").foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Agregar") { add(sites); dismiss() }.keyboardShortcut(.defaultAction).disabled(sites.isEmpty)
            }
        }
        .padding(20).frame(width: 460)
    }
}

private struct SiteList: View {
    @Binding var sites: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        VStack(spacing: 12) {
            TextField("Buscar", text: $search).textFieldStyle(.roundedBorder)
            List(search.isEmpty ? sites : sites.filter { $0.localizedStandardContains(search) }, id: \.self) { site in
                HStack {
                    Text(site)
                    Spacer()
                    Button("Quitar", systemImage: "minus.circle") { sites.removeAll { $0 == site } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            HStack { Spacer(); Button("Listo") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 420, height: 460)
    }
}
