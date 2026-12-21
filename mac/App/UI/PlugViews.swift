import SwiftUI

/// The plugs in the first page: their switches while they are few.
struct PlugsCard: View {
    @Bindable var store: PlugStore
    let open: () -> Void
    let openPlug: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelRow(icon: "powerplug.fill", tint: store.onCount > 0 ? .orange : .secondary, title: "Conectores", detail: detail, open: open) {
                if store.onCount > 1 { Button("Apagar todos") { store.turnAllOff() }.buttonStyle(.borderless).font(.subheadline) }
            }
            if store.plugs.count <= 3 {
                ForEach(store.plugs) { plug in PlugRow(store: store, plug: plug) { openPlug(plug.id) } }
            }
            if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
        }
        .panelCard()
    }

    private var detail: String {
        guard let isLinked = store.isLinked else { return store.failure ?? "Buscando" }
        if !isLinked { return "Conecta Smart Life" }
        if store.isStale, store.failure != nil { return "Sin conexión" }
        if store.plugs.isEmpty { return "Aún no hay conectores" }
        return store.onCount == 0 ? "Todos apagados" : store.onCount == 1 ? "1 prendido" : "\(store.onCount) prendidos"
    }
}

private struct PlugRow: View {
    let store: PlugStore
    let plug: Plug
    let open: () -> Void

    var body: some View {
        PanelRow(icon: PlugLabel.icon(plug), tint: plug.isOn && plug.online ? .orange : .secondary, title: plug.name, detail: PlugLabel.next(plug, at: .now) ?? PlugLabel.status(plug), open: open) {
            if plug.online { Toggle(plug.name, isOn: Binding { plug.isOn } set: { store.turn(plug.id, on: $0) }).labelsHidden().toggleStyle(.switch).controlSize(.small) }
        }
        .animation(.snappy, value: plug)
    }
}

struct PlugsPage: View {
    @Bindable var store: PlugStore
    let openPlug: (String) -> Void
    let back: () -> Void

    var body: some View {
        PageHeader(title: "Conectores", back: back) {
            if store.isLinked == true {
                Menu("Más", systemImage: "ellipsis") {
                    Button("Apagar todos") { store.turnAllOff() }.disabled(store.onCount == 0)
                    Menu("Desconectar Smart Life") { Button("Sí, desconectar") { Task { await store.unlink() } } }
                }
                .labelStyle(.iconOnly).menuIndicator(.hidden).buttonStyle(.borderless).fixedSize()
            }
        }
        if store.isLinked == false {
            PlugLinkCard(store: store)
        } else if store.plugs.isEmpty {
            Text(store.failure ?? "Agrégalos en Smart Life y aparecen aquí solos.").foregroundStyle(.secondary).panelCard()
        } else {
            ScrollView {
                VStack(spacing: 8) { ForEach(store.plugs) { plug in PlugRow(store: store, plug: plug) { openPlug(plug.id) } } }.panelCard()
            }
            .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 460).fixedSize(horizontal: false, vertical: true)
        }
        if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
    }
}

private struct PlugLinkCard: View {
    let store: PlugStore
    @State private var link = PlugLink()

    var body: some View {
        VStack(spacing: 10) {
            switch link.phase {
            case .asking, .opening:
                Text("Conecta Smart Life").font(.headline)
                Text("En Smart Life: Yo, engrane, Cuenta y seguridad, Código de usuario.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                TextField("Código de usuario", text: $link.userCode).textFieldStyle(.roundedBorder).multilineTextAlignment(.center).autocorrectionDisabled().onSubmit { link.start(store) }
                if let problem = link.problem { Text(problem).font(.subheadline).foregroundStyle(.orange).multilineTextAlignment(.center) }
                if case .opening = link.phase { ProgressView().controlSize(.small) } else {
                    Button("Continuar") { link.start(store) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!link.canStart)
                }
            case let .showing(code):
                Text("Escanéalo con Smart Life").font(.headline)
                Image(decorative: code, scale: 1).interpolation(.none).resizable().frame(width: 180, height: 180).padding(10).background(.white, in: .rect(cornerRadius: 14))
                    .accessibilityLabel("Código QR para Smart Life")
                Text("En Smart Life toca + y luego Escanear, y confirma.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Cancelar") { link.cancel() }.buttonStyle(.borderless)
            case .expired:
                Text("El código venció").font(.headline)
                Button("Pedir otro") { link.start(store) }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6).panelCard()
        .onDisappear { link.cancel() }
    }
}

struct PlugPage: View {
    @Bindable var store: PlugStore
    let id: String
    let back: () -> Void
    @State private var editing: Plug.Rule?

    var body: some View {
        if let plug = store.plug(id) {
            PageHeader(title: plug.name, back: back) {
                Toggle(plug.name, isOn: Binding { plug.isOn } set: { store.turn(id, on: $0) }).labelsHidden().toggleStyle(.switch).disabled(!plug.online)
            }
            HStack(spacing: 12) {
                Menu {
                    ForEach(PlugLabel.icons, id: \.self) { icon in Button { Task { await store.setIcon(id, icon) } } label: { Image(systemName: icon) } }
                } label: {
                    Image(systemName: PlugLabel.icon(plug)).font(.title2).frame(width: 44, height: 44)
                        .foregroundStyle(plug.isOn && plug.online ? AnyShapeStyle(.black) : AnyShapeStyle(.secondary))
                        .background(plug.isOn && plug.online ? AnyShapeStyle(.orange) : AnyShapeStyle(.quaternary), in: .circle)
                }
                .buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Cambiar icono")
                VStack(alignment: .leading, spacing: 1) {
                    Text(PlugLabel.status(plug)).font(.headline)
                    if let next = PlugLabel.next(plug, at: .now) { Text(next).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .panelCard()
            timer(plug)
            rules(plug)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Apagar al salir")
                    Spacer()
                    Picker("Apagar al salir", selection: Binding { plug.leaving } set: { leaving in Task { await store.setLeaving(id, leaving) } }) {
                        ForEach(Plug.Leaving.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Text(plug.leaving.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .panelCard()
            if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
        } else {
            PageHeader(title: "Conectores", back: back) {}
            Text("Este conector ya no está en Smart Life.").foregroundStyle(.secondary).panelCard()
        }
    }

    private func timer(_ plug: Plug) -> some View {
        HStack {
            Text("Temporizador")
            Spacer()
            if let timer = plug.timer {
                Text("Se \(timer.on ? "prende" : "apaga") \(PlugLabel.when(timer.at, now: .now))").foregroundStyle(.secondary)
                Button("Quitar") { Task { await store.cancelTimer(id) } }
            } else {
                Menu(plug.isOn ? "Apagar en" : "Prender en") {
                    ForEach([15, 30, 60, 120, 240, 480], id: \.self) { minutes in
                        Button(BlockText.duration(minutes)) { Task { await store.setTimer(id, minutes: minutes, on: !plug.isOn) } }
                    }
                }
                .fixedSize()
            }
        }
        .panelCard()
    }

    private func rules(_ plug: Plug) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Horarios")
                Spacer()
                if editing == nil { Button("Agregar") { editing = PlugRuleKind.range.applied(to: .init(id: 0, weekdays: Set(0 ..< 7), isEnabled: true)) } }
            }
            ForEach(plug.rules) { rule in
                if editing?.id == rule.id { editor } else {
                    HStack {
                        Button { editing = rule } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(PlugLabel.hours(rule))
                                Text(PlugLabel.days(rule.weekdays)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityHint("Editar")
                        Toggle(PlugLabel.hours(rule), isOn: Binding { rule.isEnabled } set: { on in
                            var rule = rule
                            rule.isEnabled = on
                            Task { await store.save(rule, of: id) }
                        })
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
            }
            if editing?.id == 0 { editor }
        }
        .panelCard()
    }

    @ViewBuilder private var editor: some View {
        if let rule = editing {
            VStack(alignment: .leading, spacing: 10) {
                PlugRuleFields(rule: Binding { editing ?? rule } set: { editing = $0 })
                HStack {
                    if rule.id != 0 { Button("Borrar", role: .destructive) { Task { if await store.delete(rule, of: id) { editing = nil } } } }
                    Spacer()
                    Button("Cancelar") { editing = nil }
                    Button("Guardar") { Task { if await store.save(rule, of: id) { editing = nil } } }.buttonStyle(.borderedProminent).disabled(!PlugRuleFields.isValid(rule))
                }
            }
            .padding(10).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
    }
}
