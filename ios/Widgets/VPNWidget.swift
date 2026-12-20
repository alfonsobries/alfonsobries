import AppIntents
import SwiftUI
import WidgetKit

struct SetVPNIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Prender o apagar la VPN"
    static let description = IntentDescription("Usa el último país y los mismos aparatos.")

    @Parameter(title: "Prendida") var value: Bool

    init() {}
    init(_ on: Bool) { value = on }

    func perform() async throws -> some IntentResult {
        try await Home.setVPN(value)
        ControlCenter.shared.reloadControls(ofKind: Home.vpnKind)
        return .result()
    }
}

struct VPNEntry: TimelineEntry {
    var date = Date.now
    var vpn: Home.VPN?
    var problem: Home.Failure?
}

struct VPNProvider: TimelineProvider {
    func placeholder(in context: Context) -> VPNEntry {
        VPNEntry(vpn: .init(on: true, state: "connected", country: "US", reach: "ok"))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (VPNEntry) -> Void) {
        Task { completion(await entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<VPNEntry>) -> Void) {
        Task {
            let entry = await entry()
            // A country takes about a minute to come up; after that, the app reloads it on changes.
            let settling = entry.vpn.map { $0.changing != nil || $0.state == "connecting" } ?? false
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(settling ? 30 : 30 * 60))))
        }
    }

    private func entry() async -> VPNEntry {
        do {
            return VPNEntry(vpn: try await Home.vpn())
        } catch let failure as Home.Failure {
            return VPNEntry(problem: failure)
        } catch {
            return VPNEntry(problem: .offline)
        }
    }
}

struct VPNWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Home.vpnKind, provider: VPNProvider()) { entry in
            VPNWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("VPN")
        .description("Prende o apaga la VPN de la casa.")
        .supportedFamilies([.systemSmall])
    }
}

private struct VPNWidgetView: View {
    let entry: VPNEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: icon).font(.title2).foregroundStyle(isOn ? .teal : .secondary)
                Spacer()
                if let vpn = entry.vpn, vpn.reach == "ok" {
                    Toggle(isOn: isOn, intent: SetVPNIntent(!isOn)) { EmptyView() }.labelsHidden().tint(.teal)
                }
            }
            Spacer(minLength: 4)
            Text("VPN").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .widgetURL(URL(string: "alfonsobries://vpn"))
    }

    private var isOn: Bool { entry.vpn?.on ?? false }

    private var icon: String { isOn ? "lock.shield.fill" : "shield.slash" }

    private var title: String {
        guard let vpn = entry.vpn else { return entry.problem == .notSetUp ? "Sin Mac" : "Sin conexión" }
        if vpn.reach != "ok" { return "Sin router" }
        if vpn.changing != nil { return "Cambiando…" }
        switch vpn.state {
        case "connected": return "Prendida"
        case "connecting": return "Conectando…"
        default: return "Apagada"
        }
    }

    private var detail: String {
        guard let vpn = entry.vpn else { return entry.problem == .notSetUp ? "Empareja tu Mac en la app" : "Tu Mac no respondió" }
        guard let country = vpn.country else { return "Elige un país en la app" }
        return "\(Home.flag(country)) \(Home.countryName(country))"
    }
}

struct VPNControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Home.vpnKind, provider: Provider()) { on in
            ControlWidgetToggle("VPN", isOn: on, action: SetVPNIntent()) { on in
                Label(on ? "Prendida" : "Apagada", systemImage: on ? "lock.shield.fill" : "shield.slash")
            }
            .tint(.teal)
        }
        .displayName("VPN")
        .description("Prende o apaga la VPN de la casa.")
    }

    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }
        func currentValue() async throws -> Bool { try await Home.vpn().on }
    }
}
