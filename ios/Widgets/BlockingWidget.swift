import AppIntents
import SwiftUI
import WidgetKit

struct BlockGroupEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Grupo"
    static let defaultQuery = Query()

    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct Query: EntityQuery {
        func entities(for ids: [UUID]) async throws -> [BlockGroupEntity] { all().filter { ids.contains($0.id) } }
        func suggestedEntities() async throws -> [BlockGroupEntity] { all() }
        func defaultResult() async -> BlockGroupEntity? { all().first }

        private func all() -> [BlockGroupEntity] { BlockBoard.load().groups.map { BlockGroupEntity(id: $0.id, name: $0.name) } }
    }
}

enum BlockTime: Int, AppEnum, CaseIterable {
    case quarter = 15, half = 30, hour = 60, twoHours = 120

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tiempo"
    static let caseDisplayRepresentations: [BlockTime: DisplayRepresentation] = [
        .quarter: "15 minutos", .half: "30 minutos", .hour: "1 hora", .twoHours: "2 horas",
    ]

    var short: String { rawValue < 60 ? "\(rawValue) min" : "\(rawValue / 60) h" }
}

struct BlockingWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Bloqueo"
    static let description = IntentDescription("Elige el grupo y cuánto tiempo.")

    @Parameter(title: "Grupo") var group: BlockGroupEntity?
    @Parameter(title: "Tiempo para bloquear", default: .hour) var blockTime: BlockTime
    @Parameter(title: "Tiempo para pedir", default: .quarter) var askTime: BlockTime
}

struct BlockingEntry: TimelineEntry {
    var date: Date
    var group: BlockBoard.Group?
    var hasGroups = true
    var partner = "Saida"
    var problem: String?
    var blockTime = BlockTime.hour
    var askTime = BlockTime.quarter
}

struct BlockingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BlockingEntry {
        BlockingEntry(date: .now, group: .init(id: UUID(), name: "Redes", schedule: BlockSchedule()))
    }

    func snapshot(for configuration: BlockingWidgetIntent, in context: Context) async -> BlockingEntry {
        let entry = entries(for: configuration)[0]
        return context.isPreview && !entry.hasGroups ? placeholder(in: context) : entry
    }

    func timeline(for configuration: BlockingWidgetIntent, in context: Context) async -> Timeline<BlockingEntry> {
        let entries = entries(for: configuration)
        return Timeline(entries: entries, policy: entries.count > 1 ? .atEnd : .never)
    }

    private func entries(for configuration: BlockingWidgetIntent, now: Date = .now) -> [BlockingEntry] {
        let board = BlockBoard.load()
        let group = configuration.group.map { chosen in board.groups.first { $0.id == chosen.id } } ?? board.groups.first
        let problemEnd = board.problemUntil.flatMap { $0 > now ? $0 : nil }
        var moments = group?.moments(from: now) ?? [now]
        if let problemEnd { moments = Set(moments + [problemEnd]).sorted() }
        return moments.map { date in
            BlockingEntry(
                date: date, group: group, hasGroups: !board.groups.isEmpty, partner: board.partner,
                problem: problemEnd.map { date < $0 } == true ? board.problem : nil,
                blockTime: configuration.blockTime, askTime: configuration.askTime
            )
        }
    }
}

struct BlockingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: BlockBoard.kind, intent: BlockingWidgetIntent.self, provider: BlockingProvider()) { entry in
            BlockingWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Bloqueo")
        .description("Bloquea un grupo de apps, o pide tiempo cuando está bloqueado.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct BlockingWidgetView: View {
    let entry: BlockingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let group = entry.group { content(group, state: group.state(at: entry.date)) } else { missing }
        }
        .widgetURL(URL(string: "alfonsobries://bloqueo"))
    }

    private var missing: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "lock.open").font(.title2).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text("Bloqueo").font(.headline)
            Text(entry.hasGroups ? "Ese grupo ya no existe. Elige otro." : "Crea un grupo en la app.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func content(_ group: BlockBoard.Group, state: BlockBoard.Group.State) -> some View {
        let isClosed = state == .blocked || state == .waiting
        VStack(alignment: .leading, spacing: 0) {
            if family == .systemSmall {
                icon(isClosed)
                Spacer(minLength: 4)
                labels(group, state: state)
                Spacer(minLength: 6)
                buttons(group, state: state, times: [state == .open ? entry.blockTime : entry.askTime])
            } else {
                HStack(spacing: 12) {
                    icon(isClosed)
                    labels(group, state: state)
                }
                Spacer(minLength: 8)
                if state == .open || state == .blocked {
                    Text(state == .open ? "Bloquear por" : "Pedirle a \(entry.partner)").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
                }
                buttons(group, state: state, times: BlockTime.allCases)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func icon(_ isClosed: Bool) -> some View {
        Image(systemName: isClosed ? "lock.fill" : "lock.open").font(.title2).foregroundStyle(isClosed ? .indigo : .secondary)
    }

    private func labels(_ group: BlockBoard.Group, state: BlockBoard.Group.State) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(group.name).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Text(entry.problem ?? detail(group, state: state)).font(.caption).foregroundStyle(entry.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red)).lineLimit(2)
        }
    }

    private func detail(_ group: BlockBoard.Group, state: BlockBoard.Group.State) -> String {
        switch state {
        case .waiting: "Esperando a \(entry.partner)"
        case .given(let until): "Libre hasta \(BlockText.when(until, now: entry.date))"
        default: BlockText.reason(group.schedule, at: entry.date)
        }
    }

    @ViewBuilder private func buttons(_ group: BlockBoard.Group, state: BlockBoard.Group.State, times: [BlockTime]) -> some View {
        let isSmall = family == .systemSmall
        HStack(spacing: 8) {
            ForEach(times, id: \.self) { time in
                switch state {
                case .open:
                    Button(intent: BlockGroupIntent(group: group.id, minutes: time.rawValue)) { chip(isSmall ? "Bloquear \(time.short)" : time.short) }
                        .accessibilityLabel("Bloquear \(group.name) \(BlockText.duration(time.rawValue))")
                case .blocked:
                    Button(intent: AskForGroupIntent(group: group.id, minutes: time.rawValue)) { chip(isSmall ? "Pedir \(time.short)" : time.short) }
                        .accessibilityLabel("Pedirle a \(entry.partner) \(BlockText.duration(time.rawValue)) para \(group.name)")
                case .waiting, .given: EmptyView()
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func chip(_ title: String) -> some View {
        Text(title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 34).background(.indigo, in: .capsule)
    }
}
