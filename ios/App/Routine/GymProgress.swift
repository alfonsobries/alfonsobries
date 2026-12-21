import SwiftUI

extension RoutineDay.Outcome {
    var color: Color {
        switch self {
        case .exercise: Color(red: 0.40, green: 0.82, blue: 0.56)
        case .rest: Color(red: 0.45, green: 0.66, blue: 0.98)
        case .draw: Color(red: 0.73, green: 0.56, blue: 0.98)
        case .lieDown: Color(red: 0.38, green: 0.80, blue: 0.86)
        case .cancelled: .gray
        case .emergency: .orange
        case .done: .blue
        }
    }
}

struct GymProgress: View {
    let store: GymStore
    let now: Date
    @State private var offset = 0

    var body: some View {
        let calendar = Routine.calendar()
        let month = calendar.date(byAdding: .month, value: offset, to: calendar.dateInterval(of: .month, for: now)?.start ?? now) ?? now
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                tile(store.stats.streak, store.stats.streak == 1 ? "seguido" : "seguidos", isMain: true)
                tile(store.stats.week, "esta semana")
                tile(store.stats.month, "este mes")
                tile(store.stats.total, "en total")
            }
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year().locale(Format.locale)).localizedUppercase).font(.headline)
                Spacer()
                Button("Mes anterior", systemImage: "chevron.left") { offset -= 1 }
                Button("Mes siguiente", systemImage: "chevron.right") { offset += 1 }.disabled(offset >= 0)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(Array("LMMJVSD".enumerated()), id: \.offset) { Text(String($1)).font(.caption).foregroundStyle(.secondary) }
                ForEach(0 ..< (calendar.component(.weekday, from: month) + 5) % 7, id: \.self) { _ in Color.clear.frame(height: 30) }
                ForEach(calendar.range(of: .day, in: .month, for: month) ?? 1 ..< 2, id: \.self) { number in
                    if let date = calendar.date(byAdding: .day, value: number - 1, to: month) { cell(number, date, calendar) }
                }
            }
        }
    }

    private func tile(_ value: Int, _ label: String, isMain: Bool = false) -> some View {
        VStack(spacing: 0) {
            Text("\(value)").font(.title.weight(.semibold).monospacedDigit()).foregroundStyle(isMain ? .green : .primary)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func cell(_ number: Int, _ date: Date, _ calendar: Calendar) -> some View {
        let outcome = store.days[Routine.key(date, calendar: calendar)]?.outcome
        return ZStack {
            RoundedRectangle(cornerRadius: 7).fill(outcome.map { $0.color.opacity(0.28) } ?? .clear)
            if let outcome { Image(systemName: outcome.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(outcome.color) } else {
                Text("\(number)").font(.callout.monospacedDigit()).foregroundStyle(store.routine.applies(on: date, calendar: calendar) ? .primary : .tertiary)
            }
        }
        .frame(height: 30)
        .overlay { if calendar.isDate(date, inSameDayAs: now) { RoundedRectangle(cornerRadius: 7).strokeBorder(.secondary) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.day().month(.wide).locale(Format.locale))).accessibilityValue(outcome?.label ?? "Sin registro")
        .help(outcome?.label ?? "")
    }
}

enum GymText {
    static func cancel(streak: Int) -> String {
        "Estoy seguro de que deseo cancelar " + (streak == 0 ? "la pausa de hoy" : "y terminar \(streak) \(streak == 1 ? "día" : "días") de racha")
    }

    static func emergency(_ routine: Routine) -> String {
        routine.emergency ?? "Voy a terminar esta pausa antes de tiempo. Sé que el trabajo puede esperar unos minutos y aun así decido regresar ahora."
    }

    static func today(_ store: GymStore, _ now: Date) -> String {
        let day = store.today(now)
        if let outcome = day?.outcome { return "Hoy: \(outcome.label)" }
        if store.phase(at: now).isCovering { return "En pausa" }
        let start = store.routine.start(on: now, day)
        return store.routine.applies(on: now) && now < start ? "Hoy a las \(BlockText.time(start))" : "Hoy no toca"
    }
}

/// The days, the hour and how long.
struct GymSchedule: View {
    let store: GymStore

    var body: some View {
        VStack(spacing: 10) {
            WeekdayPicker(weekdays: store.routine.weekdays, tint: .green) { days in edit { $0.weekdays = days } }
            HStack {
                picker("Empieza", store.routine.start, Array(stride(from: 6 * 60, to: 22 * 60, by: 10)), BlockText.time) { value in edit { $0.start = value } }
                Spacer()
                picker("Dura", store.routine.length, [20, 30, 40, 50, 60, 90], { "\($0) min" }) { value in edit { $0.length = value } }
            }
        }
    }

    private func picker(_ title: String, _ value: Int, _ options: [Int], _ name: @escaping (Int) -> String, _ choose: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Picker(title, selection: Binding { value } set: { choose($0) }) { ForEach(Set(options).union([value]).sorted(), id: \.self) { Text(name($0)).tag($0) } }.labelsHidden().fixedSize()
        }
    }

    private func edit(_ change: (inout Routine) -> Void) {
        var routine = store.routine
        change(&routine)
        Task { await store.save(routine) }
    }
}

/// The days of the week as buttons. One always stays on.
struct WeekdayPicker: View {
    let weekdays: Set<Int>
    let tint: Color
    let change: (Set<Int>) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array("LMMJVSD".enumerated()), id: \.offset) { index, letter in
                let isOn = weekdays.contains(index)
                Button { change(weekdays.symmetricDifference([index])) } label: {
                    Text(String(letter)).font(.callout.weight(.semibold)).foregroundStyle(isOn ? .white : .primary).frame(maxWidth: .infinity, minHeight: Self.height)
                        .background(isOn ? AnyShapeStyle(tint) : AnyShapeStyle(.quaternary), in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain).disabled(isOn && weekdays.count == 1)
                .accessibilityLabel(["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"][index]).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    #if os(macOS)
    private static let height: CGFloat = 28
    #else
    private static let height: CGFloat = 40
    #endif
}
