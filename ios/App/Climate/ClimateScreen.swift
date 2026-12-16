import SwiftUI

struct ClimateScreen: View {
    @Bindable var store: ClimateStore
    let me: Person.Member?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !store.isConfigured {
                    ContentUnavailableView("Sin aires conectados", systemImage: "air.conditioner.horizontal", description: Text("La cuenta de Carrier no está configurada en el servidor."))
                } else if store.units.isEmpty {
                    if let failure = store.failure { FailureView(message: failure) { await store.refresh() } } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                } else {
                    list
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Aires")
            .toolbar {
                CloseAppButton()
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Apagar todos") { store.turnAllOff() }.disabled(store.onCount == 0)
                }
            }
            .navigationDestination(for: String.self) { ClimateUnitScreen(store: store, id: $0) }
        }
        .problem("No se pudo cambiar", $store.problem)
        .task {
            await store.refresh()
            // Somebody can use the wall remote while this is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                if !Task.isCancelled { await store.refresh() }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 14) {
                if store.isStale, store.failure != nil { StaleBanner() }
                if let outdoor = store.outdoor {
                    Label("Afuera hay \(Format.temperature(outdoor))", systemImage: "sun.horizon").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
                ForEach(store.units) { unit in UnitCard(store: store, unit: unit) { path.append(unit.id) } }
                AutomationCard(store: store, me: me).padding(.top, 10)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .refreshable { await store.refresh() }
    }
}

private struct UnitCard: View {
    let store: ClimateStore
    let unit: ClimateUnit
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(unit.name).font(.headline)
                            if unit.online { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary) }
                        }
                        Text(status).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!unit.online)

                if unit.online {
                    Toggle(unit.name, isOn: Binding { unit.isOn } set: { store.setPower(unit, $0) }).labelsHidden().tint(.blue)
                }
            }

            if let state = unit.state, state.power {
                HStack {
                    step("minus", "Bajar", -1, state)
                    Spacer()
                    Text(Format.temperature(state.targetTemperature))
                        .font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText(value: state.targetTemperature))
                        .accessibilityLabel("Temperatura \(Format.temperature(state.targetTemperature))")
                    Spacer()
                    step("plus", "Subir", 1, state)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .card(padding: 18)
        .clipShape(.rect(cornerRadius: 24))
        .animation(.snappy, value: unit)
        .sensoryFeedback(.impact(weight: .light), trigger: unit.state?.targetTemperature)
        .sensoryFeedback(.impact, trigger: unit.isOn)
    }

    private var status: String {
        guard unit.online, let state = unit.state else { return "Sin conexión" }
        let inside = state.indoorTemperature.map { "Adentro \(Format.temperature($0))" }
        return [inside, state.power ? ClimateLabel.mode(state.mode).name : "Apagado"].compactMap(\.self).joined(separator: " · ")
    }

    private func step(_ icon: String, _ label: String, _ direction: Double, _ state: ClimateUnit.State) -> some View {
        let target = unit.capabilities.clamp(state.targetTemperature + direction * unit.capabilities.step)
        return Button {
            withAnimation(.snappy) { store.change(unit.id, ["target_temperature": .double(target)]) { $0.targetTemperature = target } }
        } label: {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(.blue).frame(width: 52, height: 52).background(Color.blue.opacity(0.12), in: .circle)
        }
        .buttonStyle(.pressable)
        .buttonRepeatBehavior(.enabled)
        .disabled(target == state.targetTemperature)
        .accessibilityLabel("\(label) temperatura de \(unit.name)")
    }
}

private struct ClimateUnitScreen: View {
    let store: ClimateStore
    let id: String

    var body: some View {
        if let unit = store.unit(id), let state = unit.state {
            let limits = unit.capabilities
            ScrollView {
                VStack(spacing: 26) {
                    TemperatureDial(value: state.targetTemperature, limits: limits, indoor: state.indoorTemperature, isOn: state.power, color: ClimateLabel.color(state.mode)) { target in
                        store.change(id, ["target_temperature": .double(target)]) { $0.targetTemperature = target }
                    }
                    .padding(.top, 8)

                    Button { store.setPower(unit, !state.power) } label: {
                        Label(state.power ? "Apagar" : "Prender", systemImage: "power").font(.headline).frame(minWidth: 130, minHeight: 34)
                    }
                    .modifier(PowerStyle(isOn: state.power))
                    // It fits in the opening at the bottom of the dial.
                    .padding(.top, -70)
                    .sensoryFeedback(.impact, trigger: state.power)

                    VStack(spacing: 22) {
                        HStack(spacing: 8) {
                            ForEach(limits.modes, id: \.self) { key in
                                let isSelected = key == state.mode
                                Button { store.change(id, ["mode": .string(key)]) { $0.mode = key } } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: ClimateLabel.mode(key).icon).font(.title3).frame(height: 26)
                                        Text(ClimateLabel.mode(key).name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                                    }
                                    .foregroundStyle(isSelected ? .white : .primary)
                                    .frame(maxWidth: .infinity, minHeight: 70)
                                    .background(isSelected ? AnyShapeStyle(ClimateLabel.color(key)) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)), in: .rect(cornerRadius: 18))
                                }
                                .buttonStyle(.pressable)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }

                        VStack(spacing: 0) {
                            menu("Velocidad", "wind", state.fanSpeed, limits.fanSpeeds, ClimateLabel.fan) { key in store.change(id, ["fan_speed": .string(key)]) { $0.fanSpeed = key } }
                            if limits.swings.count > 1 {
                                Divider().padding(.leading, 40)
                                menu("Dirección del aire", "arrow.up.and.down.and.arrow.left.and.right", state.swing, limits.swings, ClimateLabel.swing) { key in store.change(id, ["swing": .string(key)]) { $0.swing = key } }
                            }
                            if limits.eco {
                                Divider().padding(.leading, 40)
                                toggle("Ahorro", "leaf", state.eco) { on in store.change(id, ["eco": .bool(on)]) { $0.eco = on; if on { $0.turbo = false } } }
                            }
                            if limits.turbo {
                                Divider().padding(.leading, 40)
                                toggle("Turbo", "hare", state.turbo) { on in store.change(id, ["turbo": .bool(on)]) { $0.turbo = on; if on { $0.eco = false } } }
                            }
                            Divider().padding(.leading, 40)
                            toggle("Modo dormir", "moon", state.sleep) { on in store.change(id, ["sleep": .bool(on)]) { $0.sleep = on } }
                        }
                        .padding(.horizontal, 16)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
                    }
                    .disabled(!state.power)
                    .opacity(state.power ? 1 : 0.45)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.snappy, value: state.power)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(unit.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Sin conexión", systemImage: "wifi.slash", description: Text("Este aire dejó de responder."))
        }
    }

    private struct PowerStyle: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            if isOn { content.buttonStyle(.glass) } else { content.buttonStyle(.glassProminent) }
        }
    }

    private func menu(_ title: String, _ icon: String, _ value: String, _ options: [String], _ name: @escaping (String) -> String, _ choose: @escaping (String) -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 28)
            Text(title)
            Spacer()
            Picker(title, selection: Binding { value } set: { choose($0) }) { ForEach(options, id: \.self) { Text(name($0)).tag($0) } }.labelsHidden().tint(.secondary)
        }
        .frame(minHeight: 54)
    }

    private func toggle(_ title: String, _ icon: String, _ value: Bool, _ change: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 28)
            Toggle(title, isOn: Binding { value } set: { change($0) }).tint(.blue)
        }
        .frame(minHeight: 54)
    }
}

/// Drag around the ring to set the temperature.
private struct TemperatureDial: View {
    let value: Double
    let limits: ClimateUnit.Capabilities
    let indoor: Double?
    let isOn: Bool
    let color: Color
    let change: (Double) -> Void

    private let start = 135.0
    private let sweep = 270.0

    private var fraction: Double { (value - limits.minTemperature) / max(1, limits.maxTemperature - limits.minTemperature) }

    var body: some View {
        let width: CGFloat = 26
        ZStack {
            Circle().trim(from: 0, to: sweep / 360).stroke(Color(.tertiarySystemFill), style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(start))
            Circle().trim(from: 0, to: max(0.001, fraction * sweep / 360))
                .stroke(AngularGradient(colors: [color.mix(with: .white, by: 0.45), color], center: .center, startAngle: .degrees(0), endAngle: .degrees(sweep)), style: .init(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(start))
                .opacity(isOn ? 1 : 0)
            if isOn {
                Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 3, y: 1).frame(width: width - 6, height: width - 6)
                    .offset(x: 122).rotationEffect(.degrees(start + fraction * sweep))
            }
            VStack(spacing: 2) {
                Text(isOn ? Format.temperature(value) : "Apagado")
                    .font(.system(size: isOn ? 68 : 32, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText(value: value)).minimumScaleFactor(0.6)
                if let indoor { Text("Adentro \(Format.temperature(indoor))").font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .frame(width: 244, height: 244)
        .padding(width / 2)
        .contentShape(.circle)
        .gesture(DragGesture(minimumDistance: 4).onChanged { drag(to: $0.location, in: 244 + width) }, isEnabled: isOn)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement()
        .accessibilityLabel("Temperatura")
        .accessibilityValue(isOn ? Format.temperature(value) : "Apagado")
        .accessibilityAdjustableAction { direction in
            guard isOn else { return }
            change(limits.clamp(value + (direction == .increment ? limits.step : -limits.step)))
        }
    }

    private func drag(to point: CGPoint, in side: CGFloat) {
        let x = point.x - side / 2, y = point.y - side / 2
        guard hypot(x, y) > 50 else { return }
        var angle = atan2(y, x) * 180 / .pi - start
        if angle < 0 { angle += 360 }
        // The gap at the bottom belongs to whichever end is closer, and a
        // finger crossing it never jumps from one end to the other.
        if angle > sweep { angle = angle > sweep + (360 - sweep) / 2 ? 0 : sweep }
        let next = limits.clamp(limits.minTemperature + angle / sweep * (limits.maxTemperature - limits.minTemperature))
        guard next != value, abs(next - value) < (limits.maxTemperature - limits.minTemperature) / 2 else { return }
        withAnimation(.snappy(duration: 0.15)) { change(next) }
    }
}
