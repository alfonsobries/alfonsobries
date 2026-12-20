import AppIntents
import SwiftUI
import WidgetKit

struct SetUnitPowerIntent: AppIntent {
    static let title: LocalizedStringResource = "Prender o apagar un aire"
    static let isDiscoverable = false

    @Parameter(title: "Aire") var unit: String
    @Parameter(title: "Prendido") var on: Bool

    init() {}
    init(unit: String, on: Bool) {
        self.unit = unit
        self.on = on
    }

    func perform() async throws -> some IntentResult {
        try await Home.setPower(on, units: [unit])
        return .result()
    }
}

struct TurnOffUnitsIntent: AppIntent {
    static let title: LocalizedStringResource = "Apagar los aires"
    static let description = IntentDescription("Apaga todos los aires que estén prendidos.")

    func perform() async throws -> some IntentResult {
        try await Home.setPower(false, units: try await Home.units().filter(\.isOn).map(\.id))
        WidgetCenter.shared.reloadTimelines(ofKind: Home.climateKind)
        return .result()
    }
}

struct ClimateEntry: TimelineEntry {
    var date = Date.now
    var units: [Home.Unit]?
    var problem: Home.Failure?
}

struct ClimateProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClimateEntry {
        ClimateEntry(units: [.init(id: "1", name: "Recámara", online: true, state: .init(power: true)), .init(id: "2", name: "Oficina", online: true, state: .init(power: false))])
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (ClimateEntry) -> Void) {
        Task { completion(await entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<ClimateEntry>) -> Void) {
        Task { completion(Timeline(entries: [await entry()], policy: .after(.now.addingTimeInterval(15 * 60)))) }
    }

    private func entry() async -> ClimateEntry {
        do {
            return ClimateEntry(units: try await Home.units())
        } catch let failure as Home.Failure {
            return ClimateEntry(problem: failure)
        } catch {
            return ClimateEntry(problem: .offline)
        }
    }
}

struct ClimateWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Home.climateKind, provider: ClimateProvider()) { entry in
            ClimateWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Aires")
        .description("Ve cuáles aires están prendidos y apágalos.")
        .supportedFamilies([.systemSmall])
    }
}

private struct ClimateWidgetView: View {
    let entry: ClimateEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Aires").font(.headline)
                Spacer()
                if let units = entry.units {
                    Text(units.contains(where: \.isOn) ? "\(units.count(where: \.isOn)) prendidos" : "Apagados")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            if let units = entry.units {
                ForEach(units.prefix(4)) { unit in
                    Button(intent: SetUnitPowerIntent(unit: unit.id, on: !unit.isOn)) {
                        HStack(spacing: 6) {
                            Image(systemName: "power").font(.caption.weight(.bold)).foregroundStyle(unit.isOn ? .white : .secondary)
                                .frame(width: 22, height: 22).background(unit.isOn ? AnyShapeStyle(.blue) : AnyShapeStyle(.fill.secondary), in: .circle)
                            Text(unit.name).font(.caption).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!unit.online)
                    .opacity(unit.online ? 1 : 0.5)
                }
                Spacer(minLength: 0)
            } else {
                Spacer()
                Text(entry.problem == .notSetUp ? "Entra a la app" : "No se pudo ver los aires").font(.caption).foregroundStyle(.secondary)
            }
        }
        .widgetURL(URL(string: "alfonsobries://aires"))
    }
}

struct ClimateOffControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "climate-off") {
            ControlWidgetButton(action: TurnOffUnitsIntent()) {
                Label("Apagar aires", systemImage: "air.conditioner.horizontal")
            }
        }
        .displayName("Apagar aires")
        .description("Apaga todos los aires prendidos.")
    }
}
