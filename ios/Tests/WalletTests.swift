import UIKit
import Testing
@testable import Alfonso

@MainActor struct WalletTests {
    private static let answer = #"""
    [{"id":1,"kind":"passport","holder":"andres","fields":{"number":"X00000001","expires_on":"2028-03-16"},"extras":[{"label":"Folio","value":"12"}],"files":[{"id":7,"mime_type":"application/pdf"},{"id":8,"mime_type":"image/jpeg"}]},
     {"id":2,"kind":"ine","holder":"saida","fields":{},"extras":[],"files":[]}]
    """#

    private func documents() throws -> [WalletDocument] { try API.decode([WalletDocument].self, from: Data(Self.answer.utf8)) }

    @Test func keepsTheNamesOfTheFields() throws {
        let documents = try documents()
        #expect(documents[0][.expiresOn] == "2028-03-16")
        #expect(documents[0].fileName(of: documents[0].files[1]) == "Pasaporte de Andrés 2.jpg")
        #expect(documents[1].isEmpty)
        let cache = DiskCache(name: "test-\(UUID().uuidString)")
        cache.write(documents, "wallet")
        #expect(cache.read([WalletDocument].self, "wallet") == documents)
    }

    @Test func findsTheBirthDateInAnyDocumentOfThePerson() throws {
        var documents = try documents()
        #expect(documents.birthDate(of: .saida) == nil)
        documents[1].fields["birth_date"] = "1980-02-01"
        #expect(documents.birthDate(of: .saida).map { WalletDate.dayFirst.text(Day($0)) } == "01/02/1980")
        #expect(documents.birthDate(of: .andres) == nil)
    }

    @Test(arguments: [
        ("2027-03-15", WalletExpiry.Level.fine, "Vence en un año"), ("2027-03-16", .soon, "Vence en un año"), ("2027-09-15", .soon, "Vence en 6 meses"),
        ("2027-09-16", .near, "Vence en 6 meses"), ("2027-12-16", .urgent, "Vence en 3 meses"), ("2028-03-01", .urgent, "Vence en 15 días"),
        ("2028-03-15", .urgent, "Vence mañana"), ("2028-03-16", .urgent, "Vence hoy"), ("2028-03-17", .expired, "Venció ayer"), ("2028-03-28", .expired, "Venció hace 12 días"),
        ("2024-01-01", .fine, "Vence en 4 años"),
    ])
    func saysHowLongIsLeft(today: String, level: WalletExpiry.Level, text: String) {
        let expiry = WalletExpiry(day: Day("2028-03-16"))
        #expect(expiry.level(from: Day(today)) == level)
        #expect(expiry.text(from: Day(today)) == text)
    }

    @Test func writesDatesLikeForms() {
        #expect(WalletDate.allCases.map { $0.text(Day("2031-04-05")) } == ["05/04/2031", "04/05/2031", "2031-04-05", "05 APR 2031"])
    }

    // The specimens of the international standard for travel documents.
    @Test func readsAPassport() {
        let found = WalletReader.read(["P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", "L898902C36UTO7408122F1204159ZE184226B<<<<<10"], as: .passport, today: Day("2026-12-25"))
        #expect(found == [.number: "L898902C3", .birthDate: "1974-08-12", .expiresOn: "2012-04-15", .name: "ANNA MARIA ERIKSSON"])
    }

    @Test func ignoresAMachineZoneThatDoesNotAddUp() {
        #expect(WalletReader.machineZone("L898902C46UTO7408122F1204159ZE184226B<<<<<10", today: Day("2026-12-25")) == nil)
        // An O where only a zero can be.
        #expect(WalletReader.machineZone("L898902C36UTO74O8122F12O4159ZE184226B<<<<<10", today: Day("2026-12-25"))?.birth == "1974-08-12")
    }

    @Test func leavesTheVisaNumberToWhatIsPrinted() {
        let zone = "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
        let found = WalletReader.read(["Control Number", "20190000000001", "Z0000001", zone], as: .visa, today: Day("2026-12-25"))
        #expect(found[.number] == "Z0000001")
        #expect(found[.controlNumber] == "20190000000001")
        #expect(found[.expiresOn] == "2012-04-15")
        #expect(WalletReader.read(["Z0000001", "Z0000002"], as: .visa)[.number] == nil)
    }

    @Test func readsAnAmericanVisa() {
        let lines = ["Issuing Post Name", "GUADALAJARA", "Control Number", "20190000000001", "Visa Type /Class", "R B1/B2", "Passport Number", "X00000001", "01JAN1980", "MEXI", "M", "05APR2021", "03APR2031", "Z0000001"]
        #expect(WalletReader.read(lines, as: .visa) == [
            .issuingPost: "Guadalajara", .controlNumber: "20190000000001", .kind: "B1/B2", .passportNumber: "X00000001",
            .birthDate: "1980-01-01", .issuedOn: "2021-04-05", .expiresOn: "2031-04-03", .number: "Z0000001",
        ])
        // Without the three dates there is no telling which is which.
        #expect(WalletReader.read(["05APR2021", "03APR2031"], as: .visa).isEmpty)
    }

    @Test func onlyWorriesAboutWhatMatters() throws {
        func document(_ kind: String) throws -> WalletDocument {
            try API.decode([WalletDocument].self, from: Data(#"[{"id":1,"kind":"\#(kind)","holder":"saida","fields":{"expires_on":"2028-03-16"},"extras":[],"files":[]}]"#.utf8))[0]
        }
        #expect(try document("visa").expiry?.level(from: Day("2027-10-01")) == .near)
        #expect(try document("ine").expiry?.level(from: Day("2027-10-01")) == .fine)
        #expect(try document("ine").expiry?.level(from: Day("2027-12-16")) == .urgent)
        #expect(try document("license").expiry == nil)
    }

    @Test func readsBothSidesOfAnINE() {
        let found = WalletReader.read(["CLAVE DE ELECTOR EJEMPL80010114H100", "CURP EEEE800101HJCXXX09", "SECCIÓN 0001 VIGENCIA 2021 - 2031", "IDMEX0000000017<<0001000000001"], as: .ine)
        #expect(found == [.electorKey: "EJEMPL80010114H100", .curp: "EEEE800101HJCXXX09", .birthDate: "1980-01-01", .section: "0001", .expiresOn: "2031-12-31", .cic: "000000001", .ocr: "0001000000001"])
    }

    @Test func readsTheDatesOfALicense() {
        let found = WalletReader.read(["Expedición: 02/05/2024", "VENCIMIENTO", "02/05/2028", "31/02/2029"], as: .license)
        #expect(found == [.issuedOn: "2024-05-02", .expiresOn: "2028-05-02"])
    }

    @Test func putsWhoeverHoldsThePhoneFirst() {
        #expect(WalletDocument.Holder.ordered(for: .saida).map(\.rawValue) == ["saida", "alfonso", "regina", "andres", "family"])
    }

    @Test func opensADocumentFromALink() throws {
        let router = Router()
        try router.open(#require(URL(string: "alfonsobries://wallet/12")))
        #expect(router.app == .wallet)
        #expect(router.walletDocumentID == 12)
        router.walletDocumentID = nil
        try router.open(#require(URL(string: "alfonsobries://wallet")))
        #expect(router.walletDocumentID == nil)
    }

    @Test func findsAppsByWhatTheyAreFor() {
        let apps = MiniApp.available(to: .saida)
        #expect(!apps.contains(.vpn))
        #expect(MiniApp.matching("pasa", in: apps) == [.wallet])
        #expect(MiniApp.matching("frio", in: apps) == [.climate])
        #expect(MiniApp.matching("ahorro", in: apps).first == .savings)
    }

    @Test func putsSeveralPagesInOnePDF() async throws {
        let page = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { UIColor.white.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 300, height: 200)) }
        let scan = try await WalletScan.make(from: [page, page])
        #expect(scan.type == "application/pdf")
        #expect(WalletScan.pages(of: scan.data, limit: 9).count == 2)
        #expect(try await WalletScan.make(from: scan.data).data == scan.data)
        await #expect(throws: WalletScan.Failure.self) { try await WalletScan.make(from: Data("text".utf8)) }
    }

    @Test func skipsTheKindsItDoesNotKnow() throws {
        let answer = #"[{"id":1,"kind":"library_card","holder":"saida"},{"id":2,"kind":"curp","holder":"saida","fields":{"curp":"EEEE800101HJCXXX09"},"extras":[],"files":[]}]"#
        let documents = try API.decode(WalletList.self, from: Data(answer.utf8)).documents
        #expect(documents.map(\.id) == [2])
        #expect(documents[0][documents[0].mainField] == "EEEE800101HJCXXX09")
    }

    @Test func readsACURP() {
        let lines = ["Clave:", "EEEE800101HJCXXX09", "Nombre", "Entidad de registro:", "GOBIERNO DE", "MÉXICO", "CIUDAD DE MÉXICO", "EVA EJEMPLO EJEMPLO", "PRESENTE", "Ciudad de México, a 15 de noviembre de 2024"]
        #expect(WalletReader.read(lines, as: .curp) == [.curp: "EEEE800101HJCXXX09", .name: "EVA EJEMPLO EJEMPLO", .birthDate: "1980-01-01", .registeredIn: "Ciudad de México"])
    }

    @Test func readsAVisaThatIsACard() {
        let lines = ["01 JAN 1980", "05 APR 2021", "03 APR 2031", "B1/B2 VISA/BORDER CROSSING CARD", "V00000001", "VBUSA0000000000<MEX000000000<<", "EJEMPLO<EJEMPLO<<EVA<<<<<<<<<<"]
        #expect(WalletReader.read(lines, as: .visa) == [.birthDate: "1980-01-01", .issuedOn: "2021-04-05", .expiresOn: "2031-04-03", .kind: "B1/B2", .name: "EVA EJEMPLO EJEMPLO"])
    }

    @Test func theFamilyOnlyKeepsWhatItShares() throws {
        #expect(WalletDocument.Holder.family.kinds == [.marriage])
        #expect(!WalletDocument.Holder.saida.kinds.contains(.marriage))
        #expect(WalletDocument.Holder.ordered(for: .saida).last == .family)
        let document = WalletDocument(id: 1, kind: .marriage, holder: .family, fields: [:], extras: [], files: [])
        #expect(document.title == "Acta de matrimonio")
    }

    @Test func doesNotGuessWhoseCURPACertificateMeans() {
        #expect(WalletReader.read(["EEEE800101HJCXXX09", "EEEE800101MJCXXX09"], as: .birth).isEmpty)
        #expect(WalletReader.read(["EEEE800101HJCXXX09"], as: .birth)[.birthDate] == "1980-01-01")
        #expect(WalletReader.read(["EEEE800101HJCXXX09"], as: .marriage).isEmpty)
    }

    @Test func findsTheScansStoredOnThePhone() throws {
        let documents = try documents()
        let cache = DiskCache(name: "test-\(UUID().uuidString)")
        cache.write(documents, "wallet")
        let place = cache.folder("wallet").appending(path: "7", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data("scan".utf8).write(to: place.appending(path: "Pasaporte de Andrés.pdf"))

        let api = API(baseURL: URL(string: "http://localhost")!, token: "")
        let store = WalletStore(api: api, realtime: Realtime(api: api), cache: cache, me: .alfonso)

        #expect(store.url(of: documents[0].files[0], in: documents[0]).flatMap { try? Data(contentsOf: $0) } == Data("scan".utf8))
        #expect(store.missingScans == 1)
    }
}
