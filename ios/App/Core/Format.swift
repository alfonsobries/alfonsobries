import Foundation

nonisolated enum Format {
    static let locale = Locale(identifier: "es_MX")

    static func money(_ amount: Double, _ currency: String = "MXN", cents: Bool = true) -> String {
        let hasCents = amount.rounded() != amount
        return amount.formatted(.currency(code: currency).locale(locale).precision(.fractionLength(cents && hasCents ? 2 : 0)))
    }

    static func day(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Hoy" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Ayer" }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let style = Date.FormatStyle(locale: locale).weekday(.wide).day().month(.wide)
        return date.formatted(sameYear ? style : style.year()).capitalizedFirst
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).hour().minute())
    }

    static func relative(_ date: Date) -> String {
        if date.timeIntervalSinceNow > -60 { return "hace un momento" }
        return date.formatted(.relative(presentation: .named).locale(locale))
    }

    static func month(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).month(.wide).year()).capitalizedFirst
    }

    static func temperature(_ value: Double) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(0 ... 1))) + "°"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded()).formatted(.time(pattern: .minuteSecond))
    }
}

nonisolated extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var orNil: String? { trimmed.isEmpty ? nil : trimmed }
}
