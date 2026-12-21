import SwiftUI

struct PlugsScreen: View {
    @Bindable var store: PlugStore
    @State private var path: [String] = []
    @State private var isConfirmingUnlink = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var namespace

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch store.isLinked {
                case true?: if store.plugs.isEmpty { empty } else { grid }
                case false?: PlugLinkView(store: store)
                case nil: if let failure = store.failure { FailureView(message: failure) { await store.refresh() } } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Conectores")
            .toolbar {
                CloseAppButton()
                if store.isLinked == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Más", systemImage: "ellipsis") {
                            Button("Apagar todos", systemImage: "power") { store.turnAllOff() }.disabled(store.onCount == 0)
                            Button("Desconectar Smart Life", systemImage: "link", role: .destructive) { isConfirmingUnlink = true }
                        }
                    }
                }
            }
            .navigationDestination(for: String.self) { id in PlugScreen(store: store, id: id).navigationTransition(.zoom(sourceID: id, in: namespace)) }
            .confirmationDialog("¿Desconectar Smart Life?", isPresented: $isConfirmingUnlink, titleVisibility: .visible) {
                Button("Desconectar", role: .destructive) { Task { await store.unlink() } }
            } message: {
                Text("Los horarios dejan de correr hasta que lo vuelvas a conectar. No se borran.")
            }
        }
        .problem("No se pudo cambiar", $store.problem)
        .task {
            // Somebody can press the button of the plug while this is open.
            while !Task.isCancelled {
                await store.refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(spacing: 14) {
                if store.isStale, store.failure != nil { StaleBanner() }
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                        ForEach(store.plugs) { plug in
                            PlugTile(plug: plug, now: context.date) { store.turn(plug.id, on: !plug.isOn) } open: { path.append(plug.id) }
                                .matchedTransitionSource(id: plug.id, in: namespace) { $0.clipShape(.rect(cornerRadius: 26, style: .continuous)) }
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .refreshable { await store.refresh() }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Todavía no hay conectores", systemImage: "powerplug")
        } description: {
            Text("Agrégalos en Smart Life y aparecen aquí solos.")
        } actions: {
            Button("Buscar otra vez") { Task { await store.refresh() } }.buttonStyle(.glassProminent)
        }
    }
}

/// The whole tile is the switch; the corner opens its settings.
private struct PlugTile: View {
    let plug: Plug
    let now: Date
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        let isLit = plug.isOn && plug.online
        Button(action: plug.online ? toggle : open) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: PlugLabel.icon(plug)).font(.system(size: 26, weight: .medium)).symbolVariant(.fill)
                    .foregroundStyle(isLit ? AnyShapeStyle(.black.opacity(0.85)) : AnyShapeStyle(.secondary)).frame(height: 34)
                Spacer(minLength: 18)
                Text(plug.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                Text(PlugLabel.status(plug)).font(.subheadline).opacity(0.7).contentTransition(.numericText())
                Text(PlugLabel.next(plug, at: now) ?? " ").font(.footnote).opacity(0.7).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 2)
            }
            .foregroundStyle(isLit ? .black : .primary)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 158, alignment: .topLeading)
            .background { PlugGlow(isLit: isLit) }
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
            .contentShape(.rect(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.pressable)
        .opacity(plug.online ? 1 : 0.55)
        .overlay(alignment: .topTrailing) {
            Button("Ajustes de \(plug.name)", systemImage: "ellipsis", action: open).labelStyle(.iconOnly).font(.body.weight(.semibold))
                .foregroundStyle(isLit ? AnyShapeStyle(.black.opacity(0.6)) : AnyShapeStyle(.secondary)).frame(width: 48, height: 48).contentShape(.rect)
        }
        .animation(.snappy, value: plug)
        .sensoryFeedback(.impact, trigger: plug.isOn)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(plug.isOn ? .isSelected : [])
    }
}

struct PlugGlow: View {
    let isLit: Bool

    var body: some View {
        ZStack {
            Color(.secondarySystemGroupedBackground)
            LinearGradient(colors: [Color(red: 1, green: 0.86, blue: 0.40), Color(red: 1, green: 0.70, blue: 0.26)], startPoint: .top, endPoint: .bottom).opacity(isLit ? 1 : 0)
        }
    }
}

private struct PlugScreen: View {
    let store: PlugStore
    let id: String
    @State private var editing: Plug.Rule?

    var body: some View {
        if let plug = store.plug(id) {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                ScrollView {
                    VStack(spacing: 14) {
                        power(plug, now: context.date)
                        timer(plug, now: context.date)
                        rules(plug)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Apagar al salir").font(.headline)
                                Spacer()
                                Picker("Apagar al salir", selection: Binding { plug.leaving } set: { leaving in Task { await store.setLeaving(id, leaving) } }) {
                                    ForEach(Plug.Leaving.allCases, id: \.self) { Text($0.name).tag($0) }
                                }
                                .labelsHidden().tint(.orange)
                            }
                            Text(plug.leaving.detail).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).card(padding: 18)
                        icons(plug)
                    }
                    .padding(.horizontal, 16).padding(.bottom, 24)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(plug.name)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { rule in PlugRuleSheet(store: store, plug: id, rule: rule) }
        } else {
            ContentUnavailableView("Ya no está", systemImage: "powerplug", description: Text("Este conector ya no está en Smart Life."))
        }
    }

    private func power(_ plug: Plug, now: Date) -> some View {
        let isLit = plug.isOn && plug.online
        return Button { store.turn(id, on: !plug.isOn) } label: {
            VStack(spacing: 14) {
                Image(systemName: PlugLabel.icon(plug)).font(.system(size: 60, weight: .medium)).frame(height: 78)
                VStack(spacing: 3) {
                    Text(PlugLabel.status(plug)).font(.title2.weight(.semibold)).contentTransition(.numericText())
                    if let next = PlugLabel.next(plug, at: now) { Text(next).font(.subheadline).opacity(0.7) }
                }
            }
            .foregroundStyle(isLit ? .black : .primary)
            .frame(maxWidth: .infinity, minHeight: 230)
            .background { PlugGlow(isLit: isLit) }
            .clipShape(.rect(cornerRadius: 32, style: .continuous))
        }
        .buttonStyle(.pressable).disabled(!plug.online).opacity(plug.online ? 1 : 0.55)
        .animation(.snappy, value: plug)
        .sensoryFeedback(.impact, trigger: plug.isOn)
        .accessibilityHint(plug.isOn ? "Toca para apagar" : "Toca para prender")
    }

    private func timer(_ plug: Plug, now: Date) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Temporizador").font(.headline)
                Text(plug.timer.map { "Se \($0.on ? "prende" : "apaga") \(PlugLabel.when($0.at, now: now))" } ?? "\(plug.isOn ? "Apágalo" : "Préndelo") en un rato").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if plug.timer != nil {
                Button("Quitar") { Task { await store.cancelTimer(id) } }.buttonStyle(.bordered).buttonBorderShape(.capsule)
            } else {
                Menu("Poner") {
                    ForEach([15, 30, 60, 120, 240, 480], id: \.self) { minutes in
                        Button("\(plug.isOn ? "Apagar" : "Prender") en \(BlockText.duration(minutes))") { Task { await store.setTimer(id, minutes: minutes, on: !plug.isOn) } }
                    }
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        }
        .card(padding: 18)
    }

    private func rules(_ plug: Plug) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Horarios").font(.headline)
                Spacer()
                Button("Agregar", systemImage: "plus") { editing = PlugRuleKind.range.applied(to: .init(id: 0, weekdays: Set(0 ..< 7), isEnabled: true)) }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
            if plug.rules.isEmpty { Text("Se prende y se apaga a la hora que elijas, aunque no estés en casa.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(plug.rules) { rule in
                HStack {
                    Button { editing = rule } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PlugLabel.hours(rule)).font(.body.weight(.medium))
                            Text(PlugLabel.days(rule.weekdays)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityHint("Editar")
                    Toggle(PlugLabel.hours(rule), isOn: Binding { rule.isEnabled } set: { on in
                        var rule = rule
                        rule.isEnabled = on
                        Task { await store.save(rule, of: id) }
                    })
                    .labelsHidden().tint(.orange)
                }
            }
        }
        .card(padding: 18)
    }

    private func icons(_ plug: Plug) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Icono").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 10)], spacing: 10) {
                ForEach(PlugLabel.icons, id: \.self) { icon in
                    let isSelected = icon == PlugLabel.icon(plug)
                    Button { Task { await store.setIcon(id, icon) } } label: {
                        Image(systemName: icon).font(.title3).foregroundStyle(isSelected ? .black : .secondary).frame(width: 48, height: 48)
                            .background(isSelected ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                    }
                    .buttonStyle(.pressable).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .card(padding: 18)
    }
}

private struct PlugRuleSheet: View {
    let store: PlugStore
    let plug: String
    @State var rule: Plug.Rule
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { PlugRuleFields(rule: $rule) }
                if rule.id != 0 {
                    Section { Button("Borrar horario", role: .destructive) { work { await store.delete(rule, of: plug) } } }
                }
            }
            .navigationTitle(rule.id == 0 ? "Nuevo horario" : "Horario")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar", systemImage: "checkmark") { work { await store.save(rule, of: plug) } }.disabled(!PlugRuleFields.isValid(rule))
                }
            }
            .disabled(isSaving)
            .problem("No se pudo guardar", Binding { store.problem } set: { store.problem = $0 })
        }
        .presentationDetents([.medium, .large]).tint(.orange)
    }

    private func work(_ save: @escaping () async -> Bool) {
        isSaving = true
        Task {
            if await save() { dismiss() }
            isSaving = false
        }
    }
}

private struct PlugLinkView: View {
    let store: PlugStore
    @State private var link = PlugLink()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                switch link.phase {
                case .asking, .opening:
                    Image(systemName: "powerplug.fill").font(.system(size: 44)).foregroundStyle(.orange).padding(.top, 8)
                    Text("Conecta Smart Life").font(.title2.weight(.semibold))
                    Text("En Smart Life entra a Yo, toca el engrane y abre Cuenta y seguridad. Copia el Código de usuario.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    TextField("Código de usuario", text: $link.userCode).textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.center).font(.title3.monospaced())
                        .padding(14).background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 16)).onSubmit { link.start(store) }
                    if let problem = link.problem { Text(problem).font(.subheadline).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    Button { link.start(store) } label: {
                        Group { if case .opening = link.phase { ProgressView() } else { Text("Continuar") } }.frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.glassProminent).disabled(!link.canStart)
                case let .showing(code):
                    let image = Image(decorative: code, scale: 1)
                    Text("Escanéalo con Smart Life").font(.title2.weight(.semibold))
                    image.interpolation(.none).resizable().scaledToFit().frame(width: 220, height: 220).padding(16).background(.white, in: .rect(cornerRadius: 24))
                        .accessibilityLabel("Código QR para Smart Life")
                    Text("Es más fácil desde la app de la Mac. Si estás solo con el iPhone, guarda la imagen y elígela en el escáner de Smart Life.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    ShareLink(item: image, preview: SharePreview("Código para Smart Life", image: image)) { Label("Guardar imagen", systemImage: "square.and.arrow.down") }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    Button("Cancelar") { link.cancel() }
                case .expired:
                    Text("El código venció").font(.title2.weight(.semibold))
                    Button("Pedir otro") { link.start(store) }.buttonStyle(.glassProminent)
                }
            }
            .frame(maxWidth: .infinity).card(padding: 22).padding(.horizontal, 16)
        }
        .onDisappear { link.cancel() }
    }
}

/// Every plug with its switch, for the summary page.
struct PlugsWidget: View {
    let store: PlugStore

    var body: some View {
        VStack(spacing: 12) {
            ForEach(store.plugs.prefix(4)) { plug in
                HStack(spacing: 12) {
                    Image(systemName: PlugLabel.icon(plug)).foregroundStyle(plug.isOn && plug.online ? .orange : .secondary).frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(plug.name).font(.body.weight(.medium)).lineLimit(1)
                        Text(PlugLabel.next(plug, at: .now) ?? PlugLabel.status(plug)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if plug.online { Toggle(plug.name, isOn: Binding { plug.isOn } set: { store.turn(plug.id, on: $0) }).labelsHidden().tint(.orange) }
                }
                .frame(minHeight: 40)
            }
        }
        .animation(.snappy, value: store.plugs)
    }
}
