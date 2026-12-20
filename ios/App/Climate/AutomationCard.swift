import CoreLocation
import MapKit
import SwiftUI

/// Switching the units off when the house is left alone, and everything that
/// has to be right on this phone for that to work.
struct AutomationCard: View {
    @Bindable var store: ClimateStore
    let me: Person.Member?
    @State private var isChoosingHome = false
    @State private var missing: Permission?
    private var monitor: PresenceMonitor { .shared }

    var body: some View {
        if let automation = store.automation {
            VStack(alignment: .leading, spacing: 16) {
                Toggle(isOn: Binding { automation.enabled } set: { on in
                    Task {
                        await store.setAutomation(enabled: on)
                        if on, !(await Push.shared.ask()) { missing = .notifications }
                    }
                }) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Apagar al salir").font(.headline)
                        Text("Cuando no queda nadie se apagan, y al llegar alguien vuelven a prenderse los mismos.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .tint(.blue)

                if automation.enabled {
                    ForEach(automation.people) { person in PersonPresence(person: person, isMe: person.member == me?.rawValue) }
                    Divider()
                    thisPhone
                    home(automation)
                }
            }
            .card(padding: 18)
            .animation(.snappy, value: automation)
            .sheet(isPresented: $isChoosingHome) { HomePicker(store: store, current: automation.home) }
            .task(id: monitor.lastReport) { await store.refreshAutomation() }
            .permissionAlert($missing)
        }
    }

    @ViewBuilder private var thisPhone: some View {
        if let need {
            VStack(alignment: .leading, spacing: 10) {
                Label(need.title, systemImage: "location.slash.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text(need.detail).font(.subheadline).foregroundStyle(.secondary)
                Button(need.action) { monitor.requestAccess() }.buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let problem = monitor.problem, monitor.lastReport?.delivered != true {
            VStack(alignment: .leading, spacing: 10) {
                Label("Tu iPhone no ha podido avisar", systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text(problem).font(.subheadline).foregroundStyle(.secondary)
                Button("Intentar otra vez") { monitor.check() }.buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        } else if let report = monitor.lastReport {
            Label("Este iPhone avisó \(Format.relative(report.at))", systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
        } else if monitor.home != nil {
            Label("Buscando tu ubicación", systemImage: "location").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func home(_ automation: ClimateAutomation) -> some View {
        Button { isChoosingHome = true } label: {
            HStack {
                Label(automation.home == nil ? "Marca dónde está la casa" : "Ubicación de la casa", systemImage: "house")
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 36)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(automation.home == nil ? .blue : .primary)
    }

    private var need: (title: String, detail: String, action: String)? {
        switch monitor.authorization {
        case .notDetermined: ("Falta tu ubicación", "El iPhone tiene que saber cuándo sales y cuándo llegas.", "Dar permiso")
        case .authorizedWhenInUse: ("Falta el permiso \"Siempre\"", "Con la app cerrada el iPhone no puede avisar que saliste. Elige \"Siempre\" en Ubicación.", "Cambiar permiso")
        case .authorizedAlways:
            monitor.isPrecise ? nil : ("Falta la ubicación exacta", "Con la ubicación aproximada no se distingue si estás en casa. Activa \"Ubicación exacta\".", "Abrir Ajustes")
        default: ("La ubicación está desactivada", "Elige \"Siempre\" en Ubicación para que los aires sepan cuándo sales.", "Abrir Ajustes")
        }
    }
}

private struct PersonPresence: View {
    let person: ClimateAutomation.Member
    let isMe: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: person.presence == .home ? "house.fill" : person.presence == .away ? "figure.walk" : "questionmark")
                .foregroundStyle(person.presence == .home ? .green : person.presence == .away ? .blue : .secondary)
                .frame(width: 36, height: 36).background(Color(.tertiarySystemFill), in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(person.firstName).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let since = (person.changedAt).map { " desde \(Format.relative($0))" } ?? ""
        return switch person.presence {
        case .home: "En casa" + since.replacingOccurrences(of: "desde hace un momento", with: "hace un momento")
        case .away: "Fuera" + since.replacingOccurrences(of: "desde hace un momento", with: "hace un momento")
        case nil: isMe ? "Todavía no avisas desde este iPhone" : "Su iPhone no ha avisado. Cuenta como en casa."
        }
    }
}

private struct HomePicker: View {
    let store: ClimateStore
    @State private var camera: MapCameraPosition
    @State private var center: CLLocationCoordinate2D?
    @State private var radius: Double
    @State private var isSaving = false
    @State private var isLocating = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: ClimateStore, current: PresenceMonitor.Home?) {
        self.store = store
        _radius = State(initialValue: max(100, current?.radius ?? 150))
        _center = State(initialValue: current?.center)
        _camera = State(initialValue: current.map { .region(.init(center: $0.center, latitudinalMeters: 700, longitudinalMeters: 700)) } ?? .userLocation(fallback: .automatic))
    }

    var body: some View {
        NavigationStack {
            Map(position: $camera) {
                if let center { MapCircle(center: center, radius: radius).foregroundStyle(.blue.opacity(0.18)).stroke(.blue, lineWidth: 2) }
                UserAnnotation()
            }
            .onMapCameraChange(frequency: .continuous) { center = $0.region.center }
            .overlay { Image(systemName: "house.circle.fill").font(.system(size: 38)).foregroundStyle(.white, .blue).shadow(radius: 4, y: 2).allowsHitTesting(false).accessibilityHidden(true) }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 14) {
                    Text("Mueve el mapa hasta que la casa quede en el centro.").font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        Text("Zona").font(.subheadline)
                        Slider(value: $radius, in: 100 ... 500, step: 25) { Text("Tamaño de la zona") }
                        Text("\(Int(radius)) m").font(.subheadline.monospacedDigit()).frame(width: 58, alignment: .trailing)
                    }
                    Button { Task { await goToMe() } } label: {
                        HStack { if isLocating { ProgressView().controlSize(.small) }; Label("Estoy en casa ahora", systemImage: "location.fill") }.frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(isLocating)
                }
                .padding(18).glassEffect(in: .rect(cornerRadius: 28)).padding(12)
            }
            .navigationTitle("La casa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save() } }.disabled(center == nil || isSaving) }
            }
            .problem("No se encontró tu ubicación", $problem)
        }
        .tint(.blue)
    }

    private func goToMe() async {
        isLocating = true
        defer { isLocating = false }
        do {
            let location = try await PresenceMonitor.shared.locate()
            withAnimation { camera = .region(.init(center: location.coordinate, latitudinalMeters: 700, longitudinalMeters: 700)) }
        } catch is CancellationError {
        } catch {
            problem = "Revisa que la app tenga permiso de ubicación e intenta de nuevo."
        }
    }

    private func save() async {
        guard let center else { return }
        isSaving = true
        await store.setHome(.init(latitude: center.latitude, longitude: center.longitude, radius: radius))
        isSaving = false
        if store.problem == nil { dismiss() }
    }
}
