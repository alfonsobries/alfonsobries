import SwiftUI

/// The house's VPN: on or off, which country, and who goes through it.
struct VPNScreen: View {
    @Bindable var store: VPNStore
    @AppStorage("vpn.recent") private var recent = "US,CA,GB,ES,JP"
    @State private var isPickingCountry = false

    var body: some View {
        NavigationStack {
            Group {
                if let status = store.status, status.reach == .ok || status.reach == .unknown && !status.devices.isEmpty {
                    content(status)
                } else if let status = store.status, status.reach != .unknown {
                    blocked(status.reach)
                } else if store.isUnreachable {
                    FailureView(message: "Tu Mac no responde. Revisa que esté prendida y con Tailscale.") { await store.refresh() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("VPN")
            .toolbar { CloseAppButton() }
            .sheet(isPresented: $isPickingCountry) {
                CountryPicker(store: store, current: store.status?.country) { choose($0) }
            }
        }
        .problem("No se pudo cambiar", $store.problem)
        .task {
            await store.refresh()
            // A country change takes the router about a minute.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(store.isChanging ? 3 : 20))
                if !Task.isCancelled { await store.refresh() }
            }
        }
    }

    private func content(_ status: HomeVPN) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                PowerCard(status: status, recent: recentCountries, isOn: Binding { status.on } set: { on in
                    if on {
                        choose(status.country ?? recentCountries.first ?? "US")
                    } else {
                        Task { await store.turnOff() }
                    }
                }, choose: choose, pick: { isPickingCountry = true })

                VStack(alignment: .leading, spacing: 12) {
                    Text("Quién usa la VPN").font(.headline)
                    Picker("Quién usa la VPN", selection: Binding { status.everyone } set: { everyone in Task { await store.setEveryone(everyone) } }) {
                        Text("Toda la casa").tag(true)
                        Text("Algunos aparatos").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(status.changing != nil)
                }
                .card(padding: 18)

                DeviceList(store: store, status: status)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .animation(.snappy, value: status)
        }
        .refreshable { await store.refresh() }
    }

    private func blocked(_ reach: HomeVPN.Reach) -> some View {
        let message = switch reach {
        case .setup: "Falta la cuenta de TP-Link en la Mac. En la carpeta companion corre ./install.sh vpn."
        case .password: "El router no aceptó la contraseña de TP-Link. Vuelve a guardarla con ./install.sh vpn en la Mac."
        default: "La Mac no encuentra el router. Revisa que esté conectada al wifi de la casa."
        }
        return ContentUnavailableView {
            Label("Sin acceso al router", systemImage: "wifi.router")
        } description: {
            Text(message)
        } actions: {
            Button("Reintentar") { Task { await store.refresh() } }.buttonStyle(.glassProminent)
        }
    }

    private var recentCountries: [String] { recent.split(separator: ",").map(String.init) }

    private func choose(_ code: String) {
        recent = ([code] + recentCountries.filter { $0 != code }).prefix(6).joined(separator: ",")
        Task { await store.turnOn(in: code) }
    }
}

/// The VPN on the Resumen page: on or off, and the recent countries.
struct VPNSummary: View {
    let store: VPNStore
    @AppStorage("vpn.recent") private var recent = "US,CA,GB,ES,JP"

    var body: some View {
        if let status = store.status, status.reach == .ok {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(status)).font(.body.weight(.medium))
                        Text(status.country.map { "\(VPNCountry.flag($0)) \(VPNCountry.name($0) ?? $0)" } ?? "Sin país").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if status.changing != nil || status.state == .connecting { ProgressView() }
                    Toggle("VPN", isOn: Binding { status.on } set: { on in
                        Task { on ? await store.turnOn(in: status.country ?? countries.first) : await store.turnOff() }
                    })
                    .labelsHidden().tint(.teal).disabled(status.changing != nil)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(countries, id: \.self) { code in
                            let isCurrent = status.on && status.country == code
                            Button { choose(code) } label: {
                                Text("\(VPNCountry.flag(code)) \(VPNCountry.name(code) ?? code)")
                                    .font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 34)
                                    .foregroundStyle(isCurrent ? .white : .primary)
                                    .background(isCurrent ? AnyShapeStyle(Color.teal) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
                            }
                            .buttonStyle(.pressable)
                            .disabled(status.changing != nil || isCurrent)
                            .accessibilityAddTraits(isCurrent ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .sensoryFeedback(.impact, trigger: status.on)
            .task(id: store.isChanging) {
                // A country change takes the router about a minute.
                while store.isChanging, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { await store.refresh(brief: true) }
                }
            }
        } else {
            Text(store.isUnreachable ? "Tu Mac no responde" : "Buscando la VPN").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var countries: [String] { recent.split(separator: ",").map(String.init) }

    private func title(_ status: HomeVPN) -> String {
        if status.changing != nil { return status.on ? "Cambiando…" : "Apagando…" }
        return switch status.state {
        case .connected: "Prendida"
        case .connecting: "Conectando…"
        default: "Apagada"
        }
    }

    private func choose(_ code: String) {
        recent = ([code] + countries.filter { $0 != code }).prefix(6).joined(separator: ",")
        Task { await store.turnOn(in: code) }
    }
}

private struct PowerCard: View {
    let status: HomeVPN
    let recent: [String]
    @Binding var isOn: Bool
    let choose: (String) -> Void
    let pick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(status.on ? Color.teal : Color(.tertiarySystemFill))
                    if status.changing != nil || status.state == .connecting {
                        ProgressView().tint(status.on ? .white : .secondary)
                    } else {
                        Image(systemName: status.on ? "lock.shield.fill" : "shield.slash").font(.title2).foregroundStyle(status.on ? .white : .secondary)
                    }
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle("VPN", isOn: $isOn).labelsHidden().tint(.teal).disabled(status.changing != nil)
            }

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(recent, id: \.self) { code in
                        let isCurrent = status.on && status.country == code
                        Button { choose(code) } label: {
                            Text("\(VPNCountry.flag(code)) \(VPNCountry.name(code) ?? code)")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14).frame(minHeight: 38)
                                .foregroundStyle(isCurrent ? .white : .primary)
                                .background(isCurrent ? AnyShapeStyle(Color.teal) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
                        }
                        .buttonStyle(.pressable)
                        .disabled(status.changing != nil || isCurrent)
                        .accessibilityAddTraits(isCurrent ? .isSelected : [])
                    }
                    Button(action: pick) {
                        Label("Otro país", systemImage: "globe").font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 38)
                            .background(Color(.tertiarySystemFill), in: .capsule)
                    }
                    .buttonStyle(.pressable)
                    .disabled(status.changing != nil)
                }
            }
            .scrollIndicators(.hidden)
        }
        .card(padding: 18)
        .sensoryFeedback(.impact, trigger: status.on)
        .sensoryFeedback(.success, trigger: status.state == .connected)
    }

    private var countryName: String? { status.country.flatMap { "\(VPNCountry.flag($0)) \(VPNCountry.name($0) ?? $0)" } ?? status.profile }

    private var title: String {
        if status.changing == "off" { return "Apagando…" }
        if status.on, status.changing == "on" || status.changing == "country" || status.state == .connecting { return "Conectando…" }
        return status.state == .connected ? "Prendida" : "Apagada"
    }

    private var subtitle: String {
        if status.on, let countryName { return "Sales por \(countryName)" }
        if status.changing == "devices" { return "Aplicando el cambio…" }
        return countryName.map { "Última vez: \($0)" } ?? "Elige un país para prenderla"
    }
}

private struct DeviceList: View {
    let store: VPNStore
    let status: HomeVPN
    @State private var shown: HomeVPN.Device?

    var body: some View {
        let favorites = status.devices.filter(\.favorite)
        let others = status.devices.filter { !$0.favorite }
        VStack(spacing: 14) {
            if !favorites.isEmpty { section("Favoritos", favorites) }
            section(favorites.isEmpty ? "Aparatos en la casa" : "Otros aparatos", others)
        }
        .sheet(item: $shown) { device in
            DeviceDetail(store: store, mac: device.mac).presentationDetents([.medium, .large])
        }
    }

    private func section(_ title: String, _ devices: [HomeVPN.Device]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(devices) { device in
                    DeviceRow(device: device, everyone: status.everyone, isBusy: status.changing != nil) { on in
                        Task { await store.set(device, inVPN: on) }
                    } showInfo: {
                        shown = device
                    }
                    if device.id != devices.last?.id { Divider().padding(.leading, 52) }
                }
            }
            .padding(.horizontal, 16)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
        }
    }
}

private struct DeviceRow: View {
    let device: HomeVPN.Device
    /// With the whole house on the VPN there is nothing to choose per device.
    let everyone: Bool
    let isBusy: Bool
    let change: (Bool) -> Void
    let showInfo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: showInfo) {
                HStack(spacing: 12) {
                    Image(systemName: device.icon).font(.body).foregroundStyle(device.vpn && !everyone ? .teal : .secondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name).lineLimit(1)
                        Text(device.online ? (device.vpn && !everyone ? "Por la VPN" : "Conectado") : "Desconectado").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "info.circle").font(.title3).foregroundStyle(.teal).frame(width: 36, height: 36)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Muestra qué es y deja cambiarle el nombre")
            if !everyone {
                Toggle(device.name, isOn: Binding { device.vpn } set: { change($0) }).labelsHidden().tint(.teal).disabled(isBusy)
            }
        }
        .frame(minHeight: 58)
        .opacity(device.online ? 1 : 0.6)
    }
}

/// What the router knows of a device, to tell which one it is, and its name in the app.
private struct DeviceDetail: View {
    let store: VPNStore
    let mac: String
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var naming: Bool

    private var device: HomeVPN.Device? { store.status?.devices.first { $0.mac == mac } }

    var body: some View {
        NavigationStack {
            if let device {
                List {
                    Section {
                        TextField(device.routerName ?? "Nombre", text: $name)
                            .focused($naming)
                            .submitLabel(.done)
                            .onSubmit { save(device) }
                        Toggle("Favorito", isOn: Binding { device.favorite } set: { on in Task { await store.set(device, favorite: on) } })
                            .tint(.teal)
                    } header: {
                        Text("Nombre")
                    } footer: {
                        if let original = device.routerName, original != device.name {
                            Text("En el router se llama \(original).")
                        }
                    }
                    Section {
                        row("Tipo", device.kindName)
                        if let maker = device.maker { row("Marca", maker) }
                    } header: {
                        Text("Qué es")
                    } footer: {
                        if device.private == true {
                            Text("Usa una dirección privada, como los iPhone, Android y Mac, así que no se sabe la marca.")
                        } else if let hint = device.makerHint {
                            Text("\(hint).")
                        }
                    }
                    Section("Conexión") {
                        row("Estado", device.online ? (device.vpn && store.status?.everyone == false ? "Conectado, por la VPN" : "Conectado") : "Desconectado")
                        if let connection = device.connectionName { row("Por", connection) }
                        if let signal = device.signal {
                            LabeledContent("Señal") {
                                Image(systemName: "wifi", variableValue: Double(signal) / 3).foregroundStyle(.teal)
                            }
                            .accessibilityValue(["", "Débil", "Buena", "Excelente"][min(signal, 3)])
                        }
                        if let place = device.place { row("Deco", place) }
                        if let ip = device.ip { row("IP", ip) }
                        row("MAC", device.mac)
                    }
                }
                .navigationTitle(device.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Listo") {
                            save(device)
                            dismiss()
                        }
                    }
                }
                .onAppear { name = device.name == device.routerName ? "" : device.name }
            } else {
                ContentUnavailableView("Ya no está en la lista", systemImage: "questionmark.circle")
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).textSelection(.enabled) }
    }

    private func save(_ device: HomeVPN.Device) {
        let given = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let current = device.name == device.routerName ? "" : device.name
        guard given != current else { return }
        Task { await store.rename(device, to: given) }
    }
}

private struct CountryPicker: View {
    let store: VPNStore
    let current: String?
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            Group {
                if store.countries.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(filtered) { country in
                        Button {
                            choose(country.code)
                            dismiss()
                        } label: {
                            HStack {
                                Text("\(country.flag)  \(country.localizedName)").foregroundStyle(.primary)
                                Spacer()
                                if country.code == current { Image(systemName: "checkmark").foregroundStyle(.teal) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    .searchable(text: $search, prompt: "Buscar país")
                }
            }
            .navigationTitle("País")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
        }
        .task { await store.loadCountries() }
    }

    private var filtered: [VPNCountry] {
        search.isEmpty ? store.countries : store.countries.filter { $0.localizedName.localizedStandardContains(search) || $0.name.localizedStandardContains(search) }
    }
}
