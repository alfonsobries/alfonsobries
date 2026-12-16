import Foundation

nonisolated struct Expense: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    var amount: Double
    var currency: String
    var description: String
    var merchant: String?
    var emoji: String?
    var note: String?
    var paidBy: String?
    var spentAt: Date
    var source: String?
    var category: ExpenseCategory?
    var account: PaymentAccount?
    var deleted: Bool
    /// What a chat answer did to it: created, updated or deleted.
    var action: String?

    var payer: Person.Member? { paidBy.flatMap(Person.Member.init) }
}

nonisolated struct ExpenseCategory: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    var name: String
    var emoji: String
    var archived: Bool
}

nonisolated struct PaymentAccount: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case creditCard = "credit_card", debitCard = "debit_card", cash, transfer, wallet

        var name: String {
            switch self {
            case .creditCard: "Tarjeta de crédito"
            case .debitCard: "Tarjeta de débito"
            case .cash: "Efectivo"
            case .transfer: "Transferencia"
            case .wallet: "Monedero"
            }
        }
    }

    let id: Int
    var name: String
    var emoji: String
    var kind: Kind
    var last4: String?
    var owner: String?
    var archived: Bool
}

nonisolated struct ExpenseSummary: Codable, Equatable, Sendable {
    struct CategoryShare: Codable, Equatable, Sendable, Identifiable {
        let category: ExpenseCategory?
        let total: Double
        let count: Int
        let share: Double
        var id: Int { category?.id ?? 0 }
    }

    struct PersonShare: Codable, Equatable, Sendable, Identifiable {
        let member: String
        let total: Double
        let share: Double
        var id: String { member }
        var name: String { Person.Member(rawValue: member)?.name ?? member.capitalized }
    }

    let total: Double
    let count: Int
    let previousTotal: Double
    let byCategory: [CategoryShare]
    let byPerson: [PersonShare]
}

/// The household's spending, one month at a time.
@Observable
final class ExpenseStore {
    struct Filter: Equatable {
        var category: Int?
        var payer: Person.Member?
        var account: Int?
        var search = ""
        var isEmpty: Bool { self == Filter() }
    }

    private nonisolated struct Page: Codable, Sendable { let data: [Expense]; let hasMore: Bool }

    private(set) var month: Date
    private(set) var expenses: [Expense] = []
    private(set) var summary: ExpenseSummary?
    private(set) var categories: [ExpenseCategory] = []
    private(set) var accounts: [PaymentAccount] = []
    private(set) var hasMore = false
    private(set) var isLoading = false
    private(set) var failure: String?
    var filter = Filter()
    var problem: String?

    let me: Person.Member
    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// For editors opened outside of this app, such as from the chat.
    static weak var shared: ExpenseStore?

    init(api: API, realtime: Realtime, cache: DiskCache, me: Person.Member) {
        self.api = api
        self.cache = cache
        self.me = me
        month = Self.start(of: .now)
        categories = cache.read([ExpenseCategory].self, "expense-categories") ?? []
        accounts = cache.read([PaymentAccount].self, "payment-accounts") ?? []
        restore()
        Self.shared = self
        _ = realtime.listen { [weak self] message in
            if message.event == "expenses.changed" { Task { await self?.refresh() } }
        }
    }

    static func start(of date: Date) -> Date { Calendar.current.dateInterval(of: .month, for: date)!.start }
    var isCurrentMonth: Bool { month == Self.start(of: .now) }
    private var end: Date { Calendar.current.date(byAdding: .month, value: 1, to: month)! }
    private var cacheKey: String { "expenses-\(month.formatted(.iso8601.year().month()))" }

    var days: [(day: Date, expenses: [Expense])] {
        Dictionary(grouping: expenses) { Calendar.current.startOfDay(for: $0.spentAt) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    func move(by months: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: months, to: month), next <= .now else { return }
        month = next
        expenses = []
        summary = nil
        restore()
        Task { await refresh() }
    }

    func refresh() async {
        loading?.cancel()
        let task = Task { await load() }
        loading = task
        await task.value
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let filter = filter, month = month
        do {
            async let page = page(before: nil)
            async let totals: ExpenseSummary = api.get("expenses/summary", query(paging: nil, searching: false))
            let (fresh, summary) = try await (page, totals)
            guard filter == self.filter, month == self.month, !Task.isCancelled else { return }
            expenses = fresh.data
            hasMore = fresh.hasMore
            self.summary = summary
            failure = nil
            if filter.isEmpty {
                cache.write(expenses, cacheKey)
                cache.write(summary, cacheKey + "-summary")
            }
            if categories.isEmpty || accounts.isEmpty { await loadOptions() }
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    func loadMore() async {
        guard hasMore, let last = expenses.last, let page = try? await page(before: last.id) else { return }
        let known = Set(expenses.map(\.id))
        expenses += page.data.filter { !known.contains($0.id) }
        hasMore = page.hasMore
    }

    func loadOptions() async {
        if let fresh: [ExpenseCategory] = try? await api.get("expense-categories") {
            categories = fresh
            cache.write(fresh, "expense-categories")
        }
        if let fresh: [PaymentAccount] = try? await api.get("payment-accounts") {
            accounts = fresh
            cache.write(fresh, "payment-accounts")
        }
    }

    private func restore() {
        expenses = cache.read([Expense].self, cacheKey) ?? []
        summary = cache.read(ExpenseSummary.self, cacheKey + "-summary")
    }

    private func page(before: Int?) async throws -> Page {
        try API.decode(Page.self, from: await api.data("GET", "expenses", query: query(paging: before, searching: true)))
    }

    private func query(paging before: Int?, searching: Bool) -> [String: String?] {
        [
            "from": month.iso, "to": end.iso, "category_id": filter.category.map(String.init), "paid_by": filter.payer?.rawValue,
            "payment_account_id": filter.account.map(String.init), "search": searching ? filter.search.orNil : nil, "before": before.map(String.init),
        ]
    }

    func save(_ expense: Expense?, _ body: [String: JSON]) async throws -> Expense {
        let saved: Expense = try await api.send(expense == nil ? "POST" : "PATCH", expense.map { "expenses/\($0.id)" } ?? "expenses", body)
        await refresh()
        return saved
    }

    func delete(_ expense: Expense) async throws {
        try await api.perform("DELETE", "expenses/\(expense.id)")
        expenses.removeAll { $0.id == expense.id }
        await refresh()
    }

    func restore(_ expense: Expense) async {
        do { try await api.perform("POST", "expenses/\(expense.id)/restore"); await refresh() } catch { problem = error.localizedDescription }
    }

    func saveCategory(_ category: ExpenseCategory?, name: String, emoji: String) async throws {
        try await api.perform(category == nil ? "POST" : "PATCH", category.map { "expense-categories/\($0.id)" } ?? "expense-categories", ["name": .string(name), "emoji": .string(emoji)])
        await loadOptions()
    }

    func deleteCategory(_ category: ExpenseCategory) async throws {
        try await api.perform("DELETE", "expense-categories/\(category.id)")
        await loadOptions()
    }

    func moveCategories(_ source: IndexSet, _ destination: Int) {
        categories.move(fromOffsets: source, toOffset: destination)
        let ids = categories.map { JSON.int($0.id) }
        Task {
            do { try await api.perform("PUT", "expense-categories/order", ["ids": .array(ids)]) } catch { problem = error.localizedDescription; await loadOptions() }
        }
    }

    func saveAccount(_ account: PaymentAccount?, _ body: [String: JSON]) async throws {
        try await api.perform(account == nil ? "POST" : "PATCH", account.map { "payment-accounts/\($0.id)" } ?? "payment-accounts", body)
        await loadOptions()
    }

    func deleteAccount(_ account: PaymentAccount) async throws {
        try await api.perform("DELETE", "payment-accounts/\(account.id)")
        await loadOptions()
    }
}
