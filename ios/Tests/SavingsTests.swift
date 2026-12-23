import Foundation
import Testing
@testable import Alfonso

@MainActor struct SavingsTests {
    private static let answer = #"""
    {"goal":{"name":"Casa","total":120000,"starts_on":"2027-01-01","due_on":"2027-10-20"},
     "plan":{"paid":20000,"target":100000,"saved":20000,"remaining":80000,"saved_this_month":4000,"months_left":8,"monthly":10500,"expected":20000,"pace":8000,"projected":80000,"has_started":true},
     "accounts":[{"id":1,"name":"Alfonso","owner":"alfonso","balance":8000},{"id":2,"name":"Saida","owner":"saida","balance":12000}],
     "entries":[{"id":4,"account_id":2,"amount":4000,"note":null,"happened_on":"2027-03-02"},{"id":3,"account_id":1,"amount":-2000,"note":"Llantas","happened_on":"2027-02-20"},
                {"id":2,"account_id":2,"amount":8000,"note":null,"happened_on":"2027-02-10"},{"id":1,"account_id":1,"amount":10000,"note":null,"happened_on":"2027-01-10"}],
     "payments":[{"id":1,"name":"Enganche","amount":20000,"method":"Efectivo","paid_on":"2026-12-01","documents":[{"id":1,"name":"Recibo","mime_type":"application/pdf"}]}],"documents":[]}
    """#

    private func savings() throws -> Savings { try API.decode(Savings.self, from: Data(Self.answer.utf8)) }

    @Test func survivesTheCache() throws {
        let cache = DiskCache(name: "test-\(UUID().uuidString)")
        let savings = try savings()
        cache.write(savings, "savings")
        #expect(cache.read(Savings.self, "savings") == savings)
    }

    @Test func addsUpMonthByMonth() throws {
        let curve = try savings().curve(until: Day("2027-03-15"))
        #expect(curve.map(\.day.text) == ["2027-01-01", "2027-01-31", "2027-02-28", "2027-03-15"])
        #expect(curve.map(\.total) == [0, 10000, 16000, 20000])
    }

    @Test func furnishesTheHomeWithTheProgress() throws {
        var savings = try savings()
        #expect(savings.stage == 3)
        savings.goal?.total = 40100
        #expect(savings.stage == 9)
        savings.goal?.total = 40000
        #expect(savings.stage == 10)
        savings.goal = nil
        #expect(savings.stage == 0)
    }

    @Test func saysHowMuchWouldBeMissing() throws {
        let savings = try savings()
        let goal = try #require(savings.goal), plan = try #require(savings.plan)
        let outlook = try #require(SavingsScreen.outlook(goal, plan))
        #expect(!outlook.isEnough)
        #expect(outlook.text.contains("$20,000"))
    }

    @Test func readsAmountsWithCommas() {
        #expect(["40000", "1,2345", "12.345", ".5", "", "abc"].map(AmountField.grouped) == ["40,000", "12,345", "12.34", ".5", "", ""])
        #expect(AmountField.parse("40,000.50") == 40000.5)
        #expect(AmountField.parse("0") == nil)
    }

    @Test func aDayStaysTheSame() {
        #expect(Day(Day("2029-11-25").date) == Day("2029-11-25"))
        #expect(Day("2028-12-31") < Day("2029-01-01"))
    }
}
