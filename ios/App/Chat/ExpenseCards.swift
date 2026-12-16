import SwiftUI

/// The expenses an answer recorded or changed, each one tap from fixing.
struct ExpenseCards: View {
    let expenses: [Expense]
    @State private var editing: Expense?
    @State private var changed: [Int: Expense] = [:]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(expenses.enumerated()), id: \.element.id) { index, original in
                let expense = changed[original.id] ?? original
                if index > 0 { Divider().padding(.leading, 62) }
                Button { editing = expense } label: {
                    HStack(spacing: 12) {
                        Text(expense.emoji ?? "💸").font(.title3).frame(width: 38, height: 38).background(Color(.tertiarySystemFill), in: .circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(expense.description).font(.subheadline.weight(.semibold)).lineLimit(1).strikethrough(isGone(original, expense))
                            Text(detail(original, expense)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(Format.money(expense.amount, expense.currency)).font(.subheadline.weight(.semibold)).monospacedDigit().strikethrough(isGone(original, expense))
                    }
                    .padding(12)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .disabled(isGone(original, expense))
            }
        }
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
        .sheet(item: $editing) { expense in
            ExpenseEditor(expense: expense) { result in changed[expense.id] = result }
        }
    }

    private func isGone(_ original: Expense, _ current: Expense) -> Bool { original.action == "deleted" || current.deleted }

    private func detail(_ original: Expense, _ expense: Expense) -> String {
        if isGone(original, expense) { return "Borrado" }
        let parts = [original.action == "updated" ? "Corregido" : nil, expense.category?.name, expense.account?.name]
        return parts.compactMap(\.self).joined(separator: " · ")
    }
}
