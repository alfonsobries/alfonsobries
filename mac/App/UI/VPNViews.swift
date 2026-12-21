import SwiftUI

private extension HomeVPN {
    var title: String {
        if changing == "off" { return "Apagando…" }
        if on, changing == "on" || changing == "country" || state == .connecting { return "Conectando…" }
        return state == .connected ? "Prendida" : "Apagada"
    }

    var place: String { country.map { "\(VPNCountry.flag($0)) \(VPNCountry.name($0) ?? $0)" } ?? "Sin país" }
    var isBusy: Bool { changing != nil || state == .connecting }
}

struct VPNCard: View {
    @Bindable var store: VPNStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let status = store.status, status.reach == .ok {
                PanelRow(icon: status.on ? "lock.shield.fill" : "shield.slash", tint: status.on ? .teal : .secondary, title: "VPN de la casa", detail: "\(status.title) · \(status.place)", open: open) {
                    VPNSwitch(store: store, status: status)
                }
            } else {
                PanelRow(icon: "shield.slash", tint: .secondary, title: "VPN de la casa", detail: VPNReach.text(store), open: open) {
                    if store.status == nil, !store.isUnreachable { ProgressView().controlSize(.small) }
                }
            }
            if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
        }
        .panelCard()
    }
}

enum VPNReach {
    static func text(_ store: VPNStore) -> String {
        if store.isUnreachable { return "Tu Mac Studio no responde" }
        return switch store.status?.reach {
        case nil, .ok, .unknown: "Buscando la VPN"
        case .setup: "Falta la cuenta del router"
        case .password: "El router no aceptó la contraseña"
        case .unreachable: "No se encuentra el router"
        }
    }
}

private struct VPNSwitch: View {
    let store: VPNStore
    let status: HomeVPN

    var body: some View {
        if status.isBusy { ProgressView().controlSize(.small) }
        Toggle("VPN", isOn: Binding { status.on } set: { on in Task { on ? await store.turnOn(in: status.country ?? "US") : await store.turnOff() } })
            .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(.teal).disabled(status.changing != nil)
    }
}

/// The country and who goes through it.
struct VPNPage: View {
    @Bindable var store: VPNStore
    @Binding var page: MenuPanel.Page

    var body: some View {
        PageHeader(title: "VPN de la casa") { page = .home } trailing: {
            if let status = store.status, status.reach == .ok { VPNSwitch(store: store, status: status) }
        }
        .task { await store.refresh() }
        if let status = store.status, status.reach == .ok {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(status.place).font(.title3.weight(.semibold))
                        Text(status.title).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cambiar país") { page = .countries }.disabled(status.changing != nil)
                }
                Picker("Quién usa la VPN", selection: Binding { status.everyone } set: { everyone in Task { await store.setEveryone(everyone) } }) {
                    Text("Toda la casa").tag(true)
                    Text("Algunos aparatos").tag(false)
                }
                .labelsHidden().pickerStyle(.segmented).disabled(status.changing != nil)
            }
            .panelCard()
            if !status.everyone { devices(status) }
            if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
        } else {
            HStack {
                Text(VPNReach.text(store)).foregroundStyle(.secondary)
                Spacer()
                Button("Reintentar") { Task { await store.refresh() } }
            }
            .panelCard()
        }
    }

    private func devices(_ status: HomeVPN) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                if status.devices.isEmpty { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                ForEach(status.devices.filter(\.favorite) + status.devices.filter { !$0.favorite }) { device in
                    HStack(spacing: 10) {
                        Image(systemName: device.icon).foregroundStyle(device.vpn ? .teal : .secondary).frame(width: 22)
                        Text(device.name).lineLimit(1)
                        Spacer()
                        Toggle(device.name, isOn: Binding { device.vpn } set: { on in Task { await store.set(device, inVPN: on) } })
                            .labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(.teal).disabled(status.changing != nil)
                    }
                    .opacity(device.online ? 1 : 0.55)
                }
            }
            .padding(12)
        }
        .frame(height: 260)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }
}

struct CountriesPage: View {
    let store: VPNStore
    let back: () -> Void
    @State private var search = ""
    @FocusState private var isSearching: Bool

    var body: some View {
        PageHeader(title: "País", back: back) {}
            .task { isSearching = true; await store.loadCountries() }
        TextField("Buscar país", text: $search).textFieldStyle(.roundedBorder).focused($isSearching).onSubmit { if let first = found.first { choose(first) } }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if store.countries.isEmpty { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding() }
                ForEach(found) { country in
                    Button { choose(country) } label: {
                        HStack {
                            Text("\(country.flag)  \(country.localizedName)")
                            Spacer()
                            if country.code == store.status?.country { Image(systemName: "checkmark").foregroundStyle(.teal) }
                        }
                        .padding(.horizontal, 12).frame(minHeight: 30).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
        }
        .frame(height: 320)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }

    private var found: [VPNCountry] {
        search.isEmpty ? store.countries : store.countries.filter { $0.localizedName.localizedStandardContains(search) || $0.name.localizedStandardContains(search) }
    }

    private func choose(_ country: VPNCountry) {
        Task { await store.turnOn(in: country.code) }
        back()
    }
}
