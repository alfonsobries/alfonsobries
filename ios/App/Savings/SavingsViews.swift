import Charts
import SwiftUI

enum SavingsColor {
    static let tint = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.16, green: 0.62, blue: 0.76, alpha: 1) : UIColor(red: 0.05, green: 0.47, blue: 0.60, alpha: 1) })
    static let paid = Color.orange

    static func of(_ account: Savings.Account, in accounts: [Savings.Account]) -> Color {
        let same = accounts.filter { $0.owner == account.owner }
        let shade = 1 - Double(min(2, same.firstIndex(of: account) ?? 0)) * 0.3
        return switch account.member {
        case .alfonso: Color.blue.opacity(shade)
        case .saida: Color.pink.opacity(shade)
        case nil: Color.purple.opacity(shade)
        }
    }
}

/// The home, furnished as far as the money goes, with a hint of what is still missing.
struct HomeModel: View {
    let stage: Int

    var body: some View {
        ZStack {
            Image("Home\(stage)").resizable().scaledToFit().id(stage).transition(.opacity)
            Image("Home10").resizable().scaledToFit().opacity(stage < 10 ? 0.12 : 0)
        }
        .animation(.smooth(duration: 0.8), value: stage)
        .accessibilityHidden(true)
    }
}

/// The whole price in one line: what was paid, what each one saved and what is left.
struct SavingsBar: View {
    let savings: Savings
    var height: CGFloat = 20

    var body: some View {
        GeometryReader { proxy in
            let total = max(1, savings.goal?.total ?? 1)
            HStack(spacing: 0) {
                Rectangle().fill(SavingsColor.paid.gradient).frame(width: width(savings.plan?.paid ?? 0, of: total, in: proxy))
                ForEach(savings.accounts) { account in
                    Rectangle().fill(SavingsColor.of(account, in: savings.accounts).gradient).frame(width: width(account.balance, of: total, in: proxy))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Color(.tertiarySystemFill))
        .clipShape(.capsule)
        .animation(.smooth(duration: 0.8), value: savings)
        .accessibilityElement()
        .accessibilityLabel("Avance")
        .accessibilityValue(savings.progress.formatted(.percent.precision(.fractionLength(0))))
    }

    private func width(_ amount: Double, of total: Double, in proxy: GeometryProxy) -> CGFloat {
        proxy.size.width * min(1, max(0, amount) / total)
    }
}

/// How far this month's saving goes.
struct MonthBar: View {
    let saved: Double
    let needed: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(SavingsColor.tint.gradient).frame(width: proxy.size.width * min(1, max(0, saved) / max(1, needed)))
        }
        .frame(height: 10)
        .background(Color(.tertiarySystemFill), in: .capsule)
        .clipShape(.capsule)
        .animation(.smooth, value: saved)
        .accessibilityHidden(true)
    }
}

/// What they have saved against an even saving up to the date.
struct SavingsChart: View {
    let savings: Savings
    let goal: Savings.Goal
    let plan: Savings.Plan

    var body: some View {
        let curve = savings.curve(until: Day(.now))
        Chart {
            ForEach([Savings.Point(day: goal.startsOn, total: 0), Savings.Point(day: goal.dueOn, total: plan.target)]) { point in
                LineMark(x: .value("Fecha", point.day.date), y: .value("Plan", point.total), series: .value("Línea", "Plan"))
                    .lineStyle(.init(lineWidth: 2, lineCap: .round, dash: [2, 6])).foregroundStyle(Color.gray)
            }
            ForEach(curve) { point in
                AreaMark(x: .value("Fecha", point.day.date), y: .value("Ahorro", point.total))
                    .foregroundStyle(.linearGradient(colors: [SavingsColor.tint.opacity(0.35), SavingsColor.tint.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Fecha", point.day.date), y: .value("Ahorro", point.total), series: .value("Línea", "Ahorro"))
                    .lineStyle(.init(lineWidth: 3, lineCap: .round, lineJoin: .round)).foregroundStyle(SavingsColor.tint)
            }
            if let last = curve.last {
                PointMark(x: .value("Fecha", last.day.date), y: .value("Ahorro", last.total)).symbolSize(90).foregroundStyle(SavingsColor.tint)
            }
            PointMark(x: .value("Fecha", goal.dueOn.date), y: .value("Meta", plan.target))
                .symbol { Image(systemName: "flag.fill").font(.footnote).foregroundStyle(SavingsColor.paid) }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel { if let amount = value.as(Double.self) { Text(Self.short(amount)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .year)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.year(), anchor: .topLeading)
            }
        }
        .accessibilityLabel("Ahorro contra el plan")
    }

    /// "$500 mil", "$1.5 M": an axis has no room for zeros.
    static func short(_ amount: Double) -> String {
        if amount >= 1_000_000 { return "$" + (amount / 1_000_000).formatted(.number.locale(Format.locale).precision(.fractionLength(0 ... 1))) + " M" }
        if amount >= 1000 { return "$" + (amount / 1000).formatted(.number.locale(Format.locale).precision(.fractionLength(0))) + " mil" }
        return Format.money(amount, cents: false)
    }
}

/// The savings at a glance, for the summary page.
struct SavingsWidget: View {
    let store: SavingsStore

    var body: some View {
        if let savings = store.savings, let plan = savings.plan {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(savings.progress.formatted(.percent.precision(.fractionLength(0)))).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    Spacer()
                    Text("Faltan \(Format.money(plan.remaining, cents: false))").font(.subheadline).foregroundStyle(.secondary)
                }
                SavingsBar(savings: savings, height: 12)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(store.failure ?? "Pongan su meta y vean cómo van").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
