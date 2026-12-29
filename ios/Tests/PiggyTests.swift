@testable import Alfonso
import Foundation
import Testing

struct PiggyTests {
    @Test func countsWithTensUntilThereAreTooMany() {
        #expect(PiggyCoin.count(235) == [.ten: 23, .one: 5])
        #expect(PiggyCoin.count(1000) == [.ten: 100, .one: 0])
        #expect(PiggyCoin.count(1235) == [.hundred: 12, .ten: 3, .one: 5])
        #expect(PiggyCoin.count(-5) == [.ten: 0, .one: 0])
        #expect(PiggyCoin.count(900_000)[.hundred] == 180)
    }

    @Test func splitsAPriceIntoPlaces() {
        #expect(PiggyMath.places(price: 45, amount: 25, unit: .ten) == [1, 1, 0.5, 0, 0])
        // The last place is only worth what is left of the price.
        #expect(PiggyMath.places(price: 45, amount: 45, unit: .ten) == [1, 1, 1, 1, 1])
        #expect(PiggyMath.places(price: 20, amount: 500, unit: .ten) == [1, 1])
        for price in [1, 9, 10, 300, 301, 3000] {
            #expect(PiggyCoin.unit(for: price).map { PiggyMath.places(price: price, amount: 0, unit: $0).count <= 30 } == true)
        }
        #expect(PiggyCoin.unit(for: 3001) == nil)
    }

    @Test func tellsWhatSpendingDoesToTheDream() {
        let far = PiggyChoice(balance: 150, dream: 200, treat: 50)
        #expect(far.canBuy && far.missingNow == 50 && far.missingAfter == 100)
        #expect(far.text(treatLasts: false) == "Ahorita te faltan 50 pesos. Si compras esto, te van a faltar 100 pesos. Y hoy mismo se acaba.")
        #expect(PiggyChoice(balance: 220, dream: 200, treat: 50).text(treatLasts: true).hasPrefix("Ahorita ya te alcanza"))
        #expect(PiggyChoice(balance: 250, dream: 200, treat: 50).text(treatLasts: true).contains("los dos"))
        #expect(PiggyChoice(balance: 30, dream: 200, treat: 50).text(treatLasts: true) == "Todavía no te alcanza. Te faltan 20 pesos.")
    }

    @Test func knowsWhereTheMoneyIs() throws {
        let json = Data("""
        {"child":"andres","balance":80,"wishes":[],"entries":[
        {"id":3,"amount":-10,"emoji":"🍬","note":null,"happened_on":"2027-03-15","wish_id":null,"place":"parents"},
        {"id":2,"amount":50,"emoji":"🎂","note":null,"happened_on":"2027-03-14","wish_id":null,"place":"piggy"},
        {"id":1,"amount":40,"emoji":"👵","note":null,"happened_on":"2027-03-13","wish_id":null}]}
        """.utf8)
        let bank = try API.decode(PiggyBank.self, from: json)
        #expect(bank.held(.parents) == 30 && bank.held(.piggy) == 50)
        #expect(bank.usualPlace == .piggy && bank.usesPiggy)
        #expect(bank.payers(20) == [.parents, .piggy])
        #expect(bank.payers(45) == [.piggy])
        #expect(bank.payers(70).isEmpty)
        #expect(bank.payment(70).contains("$30") && bank.payment(70).contains("$40"))
    }

    @Test func tellsWhatBuyingOneWishDoesToAnother() {
        let near = PiggyVersus(balance: 205, price: 120, other: 300)
        #expect(near.canBuy && near.left == 85 && near.missingOther == 215)
        #expect(near.remaining == "Te quedan 85 pesos.")
        #expect(near.effect == "Para este te van a faltar 215 pesos. Ahorita te faltan 95 pesos.")
        #expect(PiggyVersus(balance: 305, price: 120, other: 300).effect == "Para este ya no te alcanza. Te van a faltar 115 pesos.")
        #expect(PiggyVersus(balance: 500, price: 120, other: 300).effect == "¡También te alcanza para este!")
        #expect(PiggyVersus(balance: 120, price: 120, other: 300).remaining == "Ya no te queda dinero.")

        let far = PiggyVersus(balance: 205, price: 300, other: 120)
        #expect(!far.canBuy && far.left == 0)
        #expect(far.spending == "Primero te falta juntar 95 pesos.")
        #expect(far.effect == "Para este empiezas otra vez desde cero. Cuesta 120 pesos.")
    }

    @Test func picksTheDream() throws {
        let json = Data("""
        {"child":"andres","balance":70,"entries":[{"id":1,"amount":70,"emoji":"🎂","note":null,"happened_on":"2027-03-15","wish_id":null}],"wishes":[
        {"id":1,"name":"Dino","emoji":"🦖","price":180,"is_main":false,"picture":null,"bought_on":null},
        {"id":2,"name":"Pelota","emoji":"⚽️","price":60,"is_main":false,"picture":"x","bought_on":null},
        {"id":3,"name":"Carro","emoji":"🚗","price":40,"is_main":true,"picture":null,"bought_on":"2027-03-01"}]}
        """.utf8)
        var bank = try API.decode(PiggyBank.self, from: json)
        // A bought one is not a dream anymore, whatever it was before.
        #expect(bank.dream?.name == "Pelota")
        #expect(bank.bought.map(\.name) == ["Carro"])
        bank.wishes[0].isMain = true
        #expect(bank.dream?.name == "Dino")
    }
}
