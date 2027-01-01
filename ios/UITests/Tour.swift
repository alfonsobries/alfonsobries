import XCTest

/// Walks the app against a local API and leaves a screenshot of every stop.
/// Takes its settings from the environment: TOUR_API, TOUR_TOKEN, TOUR_OUT.
final class Tour: XCTestCase {
    private let app = XCUIApplication()
    private let settings = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        continueAfterFailure = true
        guard let api = settings["TOUR_API"], let token = settings["TOUR_TOKEN"] else { throw XCTSkip("Needs a local API") }
        app.launchEnvironment = ["API_URL": api, "API_TOKEN": token, "MACHINE_LINK": settings["TOUR_MACHINE"] ?? "", "PARENT_GATE": "open", "VOICE_SAMPLE": settings["TOUR_VOICE"] ?? ""]
        if settings["TOUR_LARGE"] != nil { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] }
        app.launch()
    }

    private func shot(_ name: String, wait: TimeInterval = 0.8) {
        Thread.sleep(forTimeInterval: wait)
        let url = URL(filePath: settings["TOUR_OUT"] ?? NSTemporaryDirectory()).appending(path: "\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        let element = found.waitForExistence(timeout: 6) ? found : app.buttons[label].firstMatch
        guard element.exists else { return XCTFail("No \(label)", file: file, line: line) }
        element.tap()
    }

    private func openApp(_ name: String) {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Apps"].tap()
        let icon = app.buttons[name].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        icon.tap()
    }

    func testPiggyBank() {
        openApp("Regina")
        shot("piggy", wait: 5)
        app.swipeUp()
        shot("piggy-middle")
        app.swipeUp()
        shot("piggy-history")
        app.swipeDown()
        app.swipeDown()
        tap("Meter")
        XCTAssertTrue(app.buttons["Sumar 100 pesos"].waitForExistence(timeout: 5))
        app.buttons["Sumar 100 pesos"].tap()
        tap("Vendió algo")
        shot("piggy-add")
        app.buttons["Meter $100"].tap()
        shot("piggy-dropping", wait: 0.9)
        XCTAssertTrue(app.staticTexts["$305"].waitForExistence(timeout: 5) || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$305'")).firstMatch.exists)
        shot("piggy-enough", wait: 3)
        app.swipeUp()
        shot("piggy-dream-ready")
    }

    func testPiggyCompare() {
        openApp("Regina")
        app.swipeUp()
        shot("compare-door", wait: 2)
        app.buttons.matching(NSPredicate(format: "label CONTAINS '¿Cuál compro?'")).firstMatch.tap()
        shot("compare", wait: 2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Plumones' AND label CONTAINS 'pesos de 120 pesos'")).firstMatch.tap()
        shot("compare-second", wait: 2.5)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Muñeca' AND label CONTAINS 'pesos de 300 pesos'")).firstMatch.tap()
        shot("compare-first", wait: 2.5)
        tap("Cambiar Muñeca por otro")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Plumones' AND label CONTAINS 'pesos de 120 pesos'")).firstMatch.tap()
        shot("compare-swapped", wait: 2.5)
        // The bank below has a button with the same name.
        app.buttons.matching(identifier: "Comprar Plumones").allElementsBoundByIndex.last?.tap()
        app.buttons["Comprar por $120"].tap()
        XCTAssertTrue(app.staticTexts["Lo compré con mi ahorro"].waitForExistence(timeout: 8))
        shot("compare-bought", wait: 2.5)
    }

    func testPiggyChoice() {
        openApp("Andrés")
        shot("piggy-andres", wait: 4)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'En mi alcancía'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Sumar 50 pesos"].waitForExistence(timeout: 5))
        app.buttons["Sumar 50 pesos"].tap()
        shot("piggy-count")
        tap("Guardar")
        shot("piggy-counted", wait: 3)
        tap("Sacar")
        shot("piggy-take-out", wait: 1.5)
        tap("Cancelar")
        app.swipeUp()
        app.buttons.matching(NSPredicate(format: "label CONTAINS '¿Qué prefiero?'")).firstMatch.tap()
        shot("choice", wait: 1.5)
        app.buttons["Helado, 40 pesos"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Helado, $40'")).firstMatch.tap()
        shot("choice-treat", wait: 1.2)
        shot("choice-eaten", wait: 4)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Dinosaurio, $180'")).firstMatch.tap()
        shot("choice-dream", wait: 1.2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Helado, $40'")).firstMatch.tap()
        tap("Comprar Helado")
        shot("choice-pay", wait: 1.5)
        tap("De su alcancía")
        shot("choice-paid", wait: 3)
        tap("Editar, para papás")
        tap("Editar Dinosaurio")
        shot("wish-editor", wait: 1.5)
    }

    func testChat() {
        shot("chat-empty", wait: 2.5)
        tap("Chats")
        shot("chat-history", wait: 1.5)
        app.staticTexts["Fin de semana en Oaxaca"].firstMatch.tap()
        shot("chat-thread", wait: 2)
        tap("Chats")
        app.staticTexts["Script de respaldo"].firstMatch.tap()
        shot("chat-code", wait: 2.5)
        tap("Chat nuevo")
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("Gasté 85 en un café y 420 en el súper")
        shot("chat-typing")
        tap("Enviar")
        shot("chat-sending", wait: 0.6)
        XCTAssertTrue(app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 60))
        shot("chat-expenses", wait: 1)
        field.tap()
        field.typeText("Dame una tabla con 3 ideas de cena, tiempo y costo, y luego explica la primera paso a paso")
        tap("Enviar")
        shot("chat-stream-1", wait: 4)
        shot("chat-stream-2", wait: 2)
        shot("chat-stream-3", wait: 12)
    }

    func testChatPaste() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }
        UIPasteboard.general.image = image
        sleep(2)
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("Mira")
        shot("paste-typing", wait: 1)
        field.press(forDuration: 1.2)
        shot("paste-menu", wait: 1)
        let paste = app.menuItems["Pegar"].exists ? app.menuItems["Pegar"] : app.buttons["Pegar"].firstMatch
        if !paste.waitForExistence(timeout: 3) { return XCTFail("No Pegar") }
        paste.tap()
        let allow = app.buttons["Permitir pegar"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        shot("paste-photo", wait: 2)
        XCTAssertTrue(app.buttons["Quitar foto"].firstMatch.waitForExistence(timeout: 5))
    }

    func testLocationHistory() {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Apps"].tap()
        tap("Ajustes")
        app.staticTexts["Historial de ubicación"].firstMatch.tap()
        shot("history-off", wait: 2)
        app.switches["Guardar mi historial"].firstMatch.tap()
        let allow = app.alerts.buttons.element(boundBy: 0)
        if allow.waitForExistence(timeout: 3) { shot("history-ask", wait: 0.5); allow.tap() }
        shot("history-on", wait: 2)
    }

    func testApps() {
        app.tabBars.buttons["Apps"].tap()
        shot("apps", wait: 3)
        app.swipeRight()
        shot("summary", wait: 1)
        app.switches["Oficina"].firstMatch.tap()
        shot("summary-on", wait: 1.5)
        app.staticTexts["Gastos"].firstMatch.tap()
        shot("summary-open", wait: 1.5)
        tap("Cerrar")
        app.swipeLeft()
        tap("Ajustes")
        shot("settings", wait: 1.5)
        tap("Cerrar")
    }

    /// Only looks: switching would change the router of whichever Mac TOUR_MACHINE points to.
    func testVPN() {
        openApp("VPN")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Conectado'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        shot("vpn", wait: 1)
        row.tap()
        shot("vpn-device", wait: 2)
        app.swipeUp()
        shot("vpn-device-more", wait: 1)
        app.buttons["Listo"].firstMatch.tap()
        tap("Otro país")
        shot("vpn-countries", wait: 5)
    }

    func testBlocking() {
        app.tabBars.buttons["Apps"].tap()
        app.swipeLeft()
        openApp("Bloqueo")
        shot("blocking", wait: 2)
    }

    func testBlockingSchedules() {
        app.terminate()
        app.launchEnvironment["BLOCKING_PREVIEW"] = "1"
        app.launch()
        app.tabBars.buttons["Apps"].tap()
        app.swipeLeft()
        openApp("Bloqueo")
        shot("blocking-plan", wait: 2)
        app.buttons["Editar Trabajo"].firstMatch.tap()
        shot("blocking-group", wait: 1.5)
        app.buttons["Cancelar"].firstMatch.tap()
        let setup = #"{"groups":[{"name":"Redes","rules":[{"name":"Fin de semana","days":[5,6],"start":420,"end":1140}],"breaks":[{"start":780,"length":30}]},{"name":"Chat","rules":[{"name":"Fin de semana","days":[5,6],"start":420,"end":1140}],"freeFor":120}]}"#
        let data = Data(setup.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        app.open(URL(string: "alfonsobries://bloqueo/configurar?datos=\(data)")!)
        shot("blocking-link", wait: 2)
        app.buttons["Cargar"].firstMatch.tap()
        shot("blocking-loaded", wait: 1.5)
    }

    func testBlockingAsk() {
        app.terminate()
        app.launchEnvironment["BLOCKING_PREVIEW"] = "1"
        app.launch()
        app.tabBars.buttons["Apps"].tap()
        app.swipeLeft()
        openApp("Bloqueo")
        XCTAssertTrue(app.buttons["Editar Trabajo"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Bloqueados a toda hora. No se puede apagar ni pedir permiso."].exists)
        app.buttons["Bloquear"].firstMatch.tap()
        tap("1 hora")
        app.buttons["Pedirle a Saida"].firstMatch.tap()
        tap("Con un mensaje")
        XCTAssertTrue(app.buttons["Pedir"].waitForExistence(timeout: 5))
        tap("30 minutos")
        let field = app.textViews["Mensaje para Saida"].exists ? app.textViews["Mensaje para Saida"] : app.textFields["Mensaje para Saida"]
        field.tap()
        field.typeText("Es para contestar un mensaje")
        shot("blocking-ask", wait: 1)
        app.buttons["Pedir"].tap()
        XCTAssertTrue(app.alerts["Solicitud enviada"].waitForExistence(timeout: 10))
        shot("blocking-asked", wait: 1)
        app.alerts.buttons["Entendido"].tap()
        shot("blocking-waiting", wait: 1)
    }

    /// Puts the widget on the home screen and blocks from it with the app closed.
    func testBlockingWidget() {
        app.terminate()
        app.launchEnvironment["BLOCKING_PREVIEW"] = "1"
        app.launch()
        app.tabBars.buttons["Apps"].tap()
        app.swipeLeft()
        openApp("Bloqueo")
        XCTAssertTrue(app.buttons["Editar Trabajo"].firstMatch.waitForExistence(timeout: 6))
        app.terminate()
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2.5)
        shot("widget-edit", wait: 1)
        home.buttons.matching(NSPredicate(format: "label IN {'Edit', 'Editar'}")).firstMatch.tap()
        home.buttons.matching(NSPredicate(format: "label IN {'Add Widget', 'Agregar widget'}")).firstMatch.tap()
        let search = home.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("Alfonso")
        shot("widget-search", wait: 2)
        home.cells.matching(NSPredicate(format: "label BEGINSWITH 'Alfonso'")).firstMatch.tap()
        // VPN, Aires, and then this one.
        sleep(1)
        home.swipeLeft()
        sleep(1)
        home.swipeLeft()
        shot("widget-gallery", wait: 2)
        home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget' OR label CONTAINS 'Agregar widget'")).firstMatch.tap()
        XCUIDevice.shared.press(.home)
        shot("widget-home", wait: 3)
        let block = home.buttons["Bloquear Trabajo 1 hora"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 8))
        block.tap()
        XCTAssertTrue(home.buttons["Pedirle a Saida 15 minutos para Trabajo"].firstMatch.waitForExistence(timeout: 15))
        shot("widget-blocked", wait: 1)
    }

    func testUnlockAnswer() throws {
        guard let id = settings["TOUR_UNLOCK"] else { throw XCTSkip("Needs a request to answer") }
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Apps"].tap()
        app.swipeRight()
        shot("unlock-summary", wait: 3)
        app.open(URL(string: "alfonsobries://permiso/\(id)")!)
        shot("unlock-sheet", wait: 2.5)
        app.buttons["30 minutos"].firstMatch.tap()
        shot("unlock-answered", wait: 2)
    }

    func testSummaryVPN() {
        app.tabBars.buttons["Apps"].tap()
        app.swipeRight()
        shot("summary-vpn", wait: 6)
    }

    func testClimate() {
        openApp("Aires")
        shot("climate", wait: 2)
        app.swipeUp()
        shot("climate-automation", wait: 1)
        app.swipeDown()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sala'")).firstMatch.tap()
        shot("climate-unit", wait: 1.5)
        app.swipeUp()
        shot("climate-unit-2")
    }

    func testBoxes() {
        openApp("Cajas")
        shot("boxes", wait: 2)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Navidad'")).firstMatch.tap()
        shot("box", wait: 1.8)
        tap("Guardar algo")
        shot("box-add", wait: 1.5)
        tap("Cancelar")
        app.navigationBars.buttons.firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        tap("Imprimir etiquetas")
        shot("labels", wait: 2)
        tap("Cerrar")
        tap("Caja nueva")
        shot("box-new", wait: 1.5)
        tap("Cancelar")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("hdmi")
        shot("boxes-search", wait: 1)
    }

    func testExpenses() {
        openApp("Gastos")
        shot("expenses", wait: 2.5)
        app.swipeUp()
        shot("expenses-list")
        app.cells.element(boundBy: 3).tap()
        shot("expense", wait: 1.5)
        tap("Cancelar")
        tap("Nuevo gasto")
        shot("expense-new", wait: 1.5)
    }

    /// Needs TOUR_SCAN in the environment: "real" scans what is on the glass of
    /// the printer, anything else a sample.
    func testScanning() throws {
        guard let mode = settings["TOUR_SCAN"] else { throw XCTSkip("Needs a scanner") }
        app.terminate()
        if mode != "real" { app.launchEnvironment["PRINTER"] = "ready" }
        app.launchArguments += ["-apps.page", "apps"]
        app.launch()
        openApp("Escanear")
        let scan = app.buttons["Escanear"].firstMatch
        let isReady = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: scan)
        wait(for: [isReady], timeout: 20)
        shot("scan", wait: 1)
        scan.tap()
        shot("scan-arriving", wait: mode == "real" ? 12 : 2.2)
        app.buttons["Cancelar"].firstMatch.tap()
        XCTAssertTrue(scan.waitForExistence(timeout: 20))
        scan.tap()
        XCTAssertTrue(app.buttons["Escanear otra hoja"].firstMatch.waitForExistence(timeout: 60))
        shot("scan-page", wait: 1.5)
        tap("Girar")
        shot("scan-turned", wait: 1)
        app.buttons["Imprimir"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Epson"].firstMatch.waitForExistence(timeout: 20))
        shot("scan-print", wait: 2)
        app.buttons["Epson"].firstMatch.tap()
        shot("scan-print-epson", wait: 5)
        app.buttons["Cancelar"].firstMatch.tap()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        app.activate()
        shot("scan-back", wait: 2)
        app.buttons["Enviar"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Como PDF"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Como PDF"].firstMatch.tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
        shot("scan-send", wait: 3)
    }

    /// Needs TOUR_PRINT in the environment: paths the simulator can read, split by ";", one print each.
    func testPrinting() throws {
        guard let files = settings["TOUR_PRINT"] else { throw XCTSkip("Needs files to print") }
        app.terminate()
        app.launchEnvironment["PRINTER"] = "ready"
        app.launchArguments += ["-apps.page", "apps"]
        app.launch()
        openApp("Imprimir")
        shot("print", wait: 1.5)
        app.terminate()

        for (index, file) in files.split(separator: ";").enumerated() {
            app.launchEnvironment["PRINT_FILES"] = String(file)
            app.launch()
            openApp("Imprimir")
            XCTAssertTrue(app.buttons["Recortar"].firstMatch.waitForExistence(timeout: 30))
            shot("print-file-\(index)", wait: 1.5)
            let together = app.buttons["Las que quepan"].firstMatch
            if together.exists {
                together.tap()
                shot("print-together-\(index)", wait: 1)
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Toda la hoja'")).firstMatch.tap()
                shot("print-collage-\(index)", wait: 1)
            }
            guard index == 0 else { app.terminate(); continue }
            tap("Recortar")
            shot("print-crop", wait: 1.2)
            app.buttons.matching(NSPredicate(format: "label == 'Girar'")).allElementsBoundByIndex.last?.tap()
            shot("print-crop-turned", wait: 1)
            tap("Listo")
            shot("print-turned", wait: 1)
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foto grande'")).firstMatch.swipeLeft()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cartera'")).firstMatch.tap()
            app.swipeUp()
            for _ in 0 ..< 5 { app.steppers.firstMatch.buttons.element(boundBy: 1).tap() }
            app.swipeDown()
            tap("Las que quepan")
            shot("print-wallet", wait: 1)
            app.swipeUp()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Más opciones'")).firstMatch.tap()
            shot("print-options", wait: 1)
            tap("Listo")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Imprimir'")).firstMatch.tap()
            shot("print-failed", wait: 4)
            app.terminate()
        }

        app.launchEnvironment["PRINTER"] = "missing"
        app.launch()
        openApp("Imprimir")
        shot("print-missing", wait: 2.5)
    }

    /// Needs photos in the simulator. Looks for a real printer, and prints only with TOUR_PAPER.
    func testPrintFromPhotos() throws {
        guard settings["TOUR_PRINT"] != nil else { throw XCTSkip("Needs photos") }
        app.terminate()
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        shot("share-photos", wait: 3)
        for label in ["Continuar", "Continue", "Ahora no", "Not Now"] where photos.buttons[label].firstMatch.exists { photos.buttons[label].firstMatch.tap() }
        // Photos comes back to the last one open.
        let first = photos.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        if first.waitForExistence(timeout: 5) { first.tap() }
        let share = photos.buttons.matching(NSPredicate(format: "label IN {'Compartir', 'Share'}")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        share.tap()
        shot("share-sheet", wait: 3)
        let target = photos.descendants(matching: .any).matching(NSPredicate(format: "label == 'Alfonso' AND elementType != 2")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        target.tap()
        shot("share-editor", wait: 6)
        shot("share-found", wait: 8)
        guard settings["TOUR_PAPER"] != nil else { return }
        photos.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Imprimir,'")).firstMatch.tap()
        shot("share-sending", wait: 1.5)
        XCTAssertTrue(photos.staticTexts["¡Listo!"].firstMatch.waitForExistence(timeout: 180))
        shot("share-done")
    }

    func testSavings() {
        openApp("Ahorro")
        shot("savings", wait: 3)
        app.swipeUp()
        shot("savings-chart", wait: 1.5)
        app.swipeUp()
        app.swipeUp()
        shot("savings-payments", wait: 1)
        tap("Anotar ahorro")
        app.textFields["Monto"].firstMatch.typeText("40000")
        shot("savings-entry", wait: 1)
        tap("Guardar")
        shot("savings-saved", wait: 2.5)
        tap("Más")
        tap("Editar meta")
        shot("savings-goal", wait: 1.5)
        tap("Cancelar")
        tap("Cerrar")
        shot("savings-icon", wait: 1)
        app.swipeRight()
        app.swipeUp()
        shot("savings-summary", wait: 1)
        tap("Ahorro")
        Thread.sleep(forTimeInterval: 1.5)
        for _ in 0 ..< 3 { app.swipeUp() }
        tap("Recibo")
        shot("savings-receipt", wait: 2.5)
    }

    /// Copies from the list and from a document. TOUR_SCAN is a file the simulator can read, to upload as a scan.
    func testWallet() {
        if let scan = settings["TOUR_SCAN"] {
            app.terminate()
            app.launchEnvironment["WALLET_SCAN"] = scan
            app.launch()
        }
        openApp("Wallet")
        shot("wallet", wait: 2.5)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Copiar número, Pasaporte de Alfonso'")).firstMatch.tap()
        shot("wallet-copied", wait: 0.4)
        app.buttons["Copiar nacimiento de Alfonso, 01/01/1980"].firstMatch.tap()
        shot("wallet-birth", wait: 0.4)
        app.swipeUp()
        shot("wallet-more", wait: 1)
        app.swipeDown()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pasaporte,'")).firstMatch.tap()
        shot("wallet-passport", wait: 3)
        if settings["TOUR_SCAN"] != nil {
            XCTAssertTrue(app.staticTexts["Leído"].firstMatch.waitForExistence(timeout: 30))
            shot("wallet-read", wait: 1)
            tap("Cancelar")
            Thread.sleep(forTimeInterval: 1)
        }
        app.buttons["Pasaporte de Alfonso"].firstMatch.tap()
        shot("wallet-open", wait: 2)
        app.swipeUp()
        shot("wallet-details", wait: 1.5)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vence,'")).firstMatch.press(forDuration: 1)
        shot("wallet-dates", wait: 1)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'En inglés'")).firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Licencia,'")).firstMatch.tap()
        shot("wallet-card-first", wait: 0.7)
        shot("wallet-card", wait: 2)
        app.buttons["Licencia de Alfonso"].firstMatch.swipeLeft(velocity: .fast)
        shot("wallet-card-back", wait: 1.5)
        tap("Más")
        tap("Editar datos")
        shot("wallet-editor", wait: 1.5)
        tap("Cancelar")
    }

    func testWalletGlance() {
        app.launchArguments += ["-apps.page", "summary"]
        app.launch()
        app.tabBars.buttons["Apps"].tap()
        for _ in 0 ..< 3 { app.swipeUp() }
        shot("w-summary", wait: 1)
        app.terminate()
        app.launchArguments.removeLast(2)
        app.launchArguments += ["-apps.page", "apps"]
        app.launch()
        openApp("Wallet")
        shot("w-list", wait: 2)
        app.swipeUp()
        app.swipeUp()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pasaporte, Sin datos'")).firstMatch.tap()
        shot("w-empty", wait: 2.5)
    }

    func testSearch() {
        app.launchArguments += ["-apps.page", "apps"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Apps"].tap()
        shot("search-apps", wait: 2)
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("pasa")
        shot("search-results", wait: 1)
        tap("Pasaporte de Regina")
        shot("search-document", wait: 3)
    }

    /// The phone's own search finds the apps by name.
    func testSpotlight() {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Apps"].tap()
        Thread.sleep(forTimeInterval: 4)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let pill = home.descendants(matching: .any).matching(identifier: "spotlight-pill").firstMatch
        if pill.waitForExistence(timeout: 3) { pill.tap() } else { home.swipeDown() }
        let search = XCUIApplication(bundleIdentifier: "com.apple.Spotlight")
        XCTAssertTrue(search.wait(for: .runningForeground, timeout: 10))
        let field = search.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let old = field.value as? String, old != field.placeholderValue { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText("conectores")
        shot("spotlight", wait: 3)
        search.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Conectores'")).firstMatch.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        shot("spotlight-app", wait: 2)
    }

    /// And the documents, by name.
    func testSpotlightDocument() {
        openApp("Wallet")
        Thread.sleep(forTimeInterval: 5)
        XCUIDevice.shared.press(.home)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let pill = home.descendants(matching: .any).matching(identifier: "spotlight-pill").firstMatch
        if pill.waitForExistence(timeout: 3) { pill.tap() } else { home.swipeDown() }
        let search = XCUIApplication(bundleIdentifier: "com.apple.Spotlight")
        XCTAssertTrue(search.wait(for: .runningForeground, timeout: 10))
        let field = search.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let old = field.value as? String, old != field.placeholderValue { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText("pasaporte de regina")
        shot("spotlight-document", wait: 4)
        search.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Pasaporte de Regina'")).firstMatch.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        shot("spotlight-document-open", wait: 3)
    }

    /// A link to another document while one is open.
    func testWalletLink() {
        openApp("Wallet")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pasaporte,'")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        app.buttons["Pasaporte de Alfonso"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        app.open(URL(string: "alfonsobries://wallet/4")!)
        shot("wallet-link", wait: 3)
    }

    func testWalletVisa() {
        openApp("Wallet")
        shot("visa-list", wait: 2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Visa,'")).firstMatch.tap()
        shot("visa", wait: 2)
        app.swipeUp()
        shot("visa-details", wait: 1)
        app.navigationBars.buttons.firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Visa,'")).element(boundBy: 1).tap()
        tap("Más")
        tap("Editar datos")
        shot("visa-editor", wait: 1.5)
    }

    func testWalletFamily() {
        openApp("Wallet")
        shot("certificates-list", wait: 2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'CURP,'")).firstMatch.tap()
        shot("curp", wait: 2)
        app.navigationBars.buttons.firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        app.swipeUp()
        app.swipeUp()
        shot("family", wait: 1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Acta de matrimonio,'")).firstMatch.tap()
        shot("marriage", wait: 2)
    }

    /// Leaves the documents on the phone without going past the chat. Stop the
    /// API before running the next one.
    func testWalletIsStoredOnLaunch() {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 8)
    }

    func testWalletWithoutConnection() {
        openApp("Wallet")
        shot("offline-list", wait: 2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'CURP,'")).firstMatch.tap()
        shot("offline-document", wait: 2)
        app.swipeUp()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ver CURP'")).firstMatch.tap()
        shot("offline-scan", wait: 3)
        app.terminate()
        app.launch()
        openApp("Wallet")
        for _ in 0 ..< 5 { app.swipeUp() }
        shot("offline-foot", wait: 1)
    }

    func testWalletCards() {
        openApp("Wallet")
        for kind in ["Visa", "Licencia", "Pasaporte", "INE"] {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(kind),")).firstMatch.tap()
            shot("card-\(kind)", wait: 2)
            app.navigationBars.buttons.firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
        }
    }

    func testTranslator() {
        openApp("Traductor")
        shot("translator", wait: 1.5)
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("Oye, se me complicó la junta, ¿la podemos mover para el jueves?")
        tap("Traducir")
        XCTAssertTrue(app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 60))
        shot("translator-done", wait: 1)
    }

    /// Photo, cutout, suggested name and saving, five times in a row.
    func testStickers() {
        openApp("Cajas")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Campamento'")).firstMatch.tap()
        tap("Guardar algo")
        for index in 0 ..< 5 {
            tap("Elegir")
            let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Foto'")).element(boundBy: index)
            XCTAssertTrue(photo.waitForExistence(timeout: 10))
            if index == 0 { shot("sticker-library") }
            photo.tap()
            shot("sticker-cutting-\(index)", wait: 1.2)
            let name = app.textFields.firstMatch
            let named = expectation(for: NSPredicate { _, _ in (name.value as? String)?.isEmpty == false && name.value as? String != name.placeholderValue }, evaluatedWith: nil)
            wait(for: [named], timeout: 40)
            shot("sticker-\(index)")
            tap("Guardar y otra")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Guardaste'")).firstMatch.waitForExistence(timeout: 15))
            Thread.sleep(forTimeInterval: 1.5)
        }
        tap("Listo")
        shot("sticker-box", wait: 2)
        app.navigationBars.buttons.firstMatch.tap()
        shot("sticker-boxes", wait: 2)
    }

    /// A long chat with the Mac: it opens at the end, older messages come when
    /// going up, it can be summarized, and old chats go several at a time.
    /// Needs a stand-in for the Mac with a chat named "Chat pesado" and old ones.
    func testLongChat() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        tap("Asistente")
        tap("Mac de prueba")
        tap("Chats")
        shot("long-list", wait: 2)
        tap("Chat pesado")
        shot("long-end", wait: 3)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.012)).tap()
        shot("long-older", wait: 3)
        tap("Ver anteriores")
        shot("long-older-up", wait: 1.5)
        tap("Ir al final")
        shot("long-back", wait: 1.5)
        app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chat pesado'")).firstMatch.tap()
        shot("long-menu", wait: 1)
        tap("Resumir lo anterior")
        shot("long-summarizing", wait: 1.5)
        XCTAssertTrue(app.buttons["Lo anterior se resumió"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Lo anterior se resumió"].firstMatch.tap()
        shot("long-summary", wait: 1.5)
        let field = app.textViews["Pregunta lo que quieras"].firstMatch
        field.tap()
        field.typeText("¿Y qué sigue?")
        tap("Enviar")
        shot("long-answering", wait: 4)
        XCTAssertTrue(app.buttons["Enviar"].firstMatch.waitForExistence(timeout: 40))
        shot("long-answered")
        tap("Chats")
        tap("Elegir varios")
        tap("Más de 30 días")
        shot("long-choosing", wait: 1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Borrar '")).firstMatch.tap()
        shot("long-confirm", wait: 1)
        app.buttons.matching(NSPredicate(format: "label == 'Borrar'")).firstMatch.tap()
        shot("long-cleaned", wait: 2)
    }

    /// A chat with the Mac that has to ask before touching anything.
    func testMachine() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        tap("Asistente")
        shot("machine-menu")
        tap("Mac de prueba")
        shot("machine-welcome", wait: 2.5)
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("calc.py tiene un error. Corrígelo y pruébalo con python3.")
        tap("Enviar")
        shot("machine-thinking", wait: 4)
        for index in 0 ..< 6 {
            let allow = app.buttons["Permitir"].firstMatch
            guard allow.waitForExistence(timeout: 60) else { break }
            shot("machine-permission-\(index)", wait: 0.5)
            allow.tap()
        }
        _ = app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 90)
        shot("machine-done", wait: 1)
        tap("Chats")
        shot("machine-history", wait: 2)
    }

    /// A file goes to the Mac and another one comes back. Needs "ventas.csv" in
    /// the simulator's Files.
    func testMachineFiles() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        tap("Asistente")
        tap("Mac de prueba")
        Thread.sleep(forTimeInterval: 2.5)
        tap("Agregar foto o archivo")
        shot("files-menu")
        tap("Elegir archivos")
        shot("files-picker", wait: 3)
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'ventas'")).firstMatch
        if !file.waitForExistence(timeout: 3) {
            app.tabBars.buttons["Explorar"].firstMatch.tap()
            let local = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'En mi iPhone'")).firstMatch
            if !file.waitForExistence(timeout: 3), local.exists { local.tap() }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        file.tap()
        let open = app.buttons.matching(NSPredicate(format: "label IN {'Open', 'Abrir'}")).firstMatch
        if open.waitForExistence(timeout: 3) { open.tap() }
        shot("files-attached", wait: 2)
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("Haz una página HTML sencilla con una tabla de estos datos, guárdala como reporte.html y mándamela.")
        shot("files-draft")
        tap("Enviar")
        shot("files-sent", wait: 3)
        for index in 0 ..< 6 {
            let allow = app.buttons["Permitir"].firstMatch
            guard allow.waitForExistence(timeout: 45) else { break }
            shot("files-permission-\(index)", wait: 0.5)
            allow.tap()
        }
        _ = app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 90)
        shot("files-received", wait: 1)
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'reporte.html'")).firstMatch
        XCTAssertTrue(card.exists)
        card.tap()
        shot("files-preview", wait: 4)

        app.terminate()
        app.launch()
        tap("Asistente")
        tap("Mac de prueba")
        tap("Chats")
        Thread.sleep(forTimeInterval: 2)
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Haz una página HTML'")).firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        shot("files-reopened-end", wait: 1)
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        shot("files-reopened-start", wait: 1)
    }

    /// The keyboard leaves on a touch outside, writing turns the model on and
    /// the title turns it off. Needs the model to be off.
    func testMachineModel() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.3)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        shot("model-no-keyboard")
        tap("Asistente")
        tap("Mac de prueba")
        shot("model-off", wait: 2.5)
        field.tap()
        field.typeText("Corre uname -s y dime qué sale.")
        tap("Enviar")
        shot("model-waking", wait: 2)
        let allow = app.buttons["Permitir"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 180))
        shot("model-command")
        allow.tap()
        XCTAssertTrue(app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 120))
        shot("model-answer")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Corre uname'")).firstMatch.tap()
        shot("model-menu", wait: 1)
        tap("Apagar modelo")
        shot("model-stopping", wait: 4)
    }

    /// The models and folders of the Mac: the list, a new folder, and a chat
    /// that works in it.
    func testMachineModels() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        tap("Asistente")
        tap("Mac de prueba")
        shot("models-welcome", wait: 3)
        tap("Modelo")
        shot("models-list", wait: 2)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Carpeta:'")).firstMatch.tap()
        shot("models-folders", wait: 1)
        tap("Carpeta nueva")
        app.typeText("prueba-app")
        shot("models-new-folder")
        tap("Crear")
        shot("models-folder-made", wait: 2)
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("Corre pwd y dime solo la ruta.")
        tap("Enviar")
        let allow = app.buttons["Permitir"].firstMatch
        if allow.waitForExistence(timeout: 240) { shot("models-command"); allow.tap() }
        XCTAssertTrue(app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 120))
        shot("models-answer", wait: 1)
        app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Corre pwd'")).firstMatch.tap()
        shot("models-title-menu", wait: 1)
    }

    /// A voice note to the Mac, sent, answered, played and there after
    /// opening the chat again. VOICE_SAMPLE is the recording.
    func testMachineVoice() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        tap("Asistente")
        tap("Mac de prueba")
        tap("Nota de voz")
        shot("voice-recording", wait: 2)
        tap("Enviar nota")
        shot("voice-sent", wait: 1)
        XCTAssertTrue(app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 120))
        shot("voice-answer", wait: 1)
        tap("Escuchar nota de voz")
        shot("voice-playing", wait: 1)

        app.terminate()
        app.launch()
        tap("Asistente")
        tap("Mac de prueba")
        tap("Chats")
        Thread.sleep(forTimeInterval: 2)
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Dime en una frase'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Escuchar nota de voz"].waitForExistence(timeout: 10))
        shot("voice-reopened", wait: 2)
        tap("Escuchar nota de voz")
        shot("voice-reopened-playing", wait: 1)
    }

    /// A note where nobody speaks never reaches the model. VOICE_SAMPLE is silence.
    func testMachineSilentVoice() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        tap("Asistente")
        tap("Mac de prueba")
        tap("Nota de voz")
        Thread.sleep(forTimeInterval: 1)
        tap("Enviar nota")
        XCTAssertTrue(app.staticTexts["Tu Mac no oyó que dijeras algo. Graba la nota otra vez."].waitForExistence(timeout: 20))
        shot("voice-silent")
    }

    /// A photo is seen by the model and saved on the Mac.
    func testMachinePhoto() throws {
        guard settings["TOUR_MACHINE"]?.isEmpty == false else { throw XCTSkip("Needs a companion") }
        tap("Asistente")
        tap("Mac de prueba")
        Thread.sleep(forTimeInterval: 2.5)
        tap("Agregar foto o archivo")
        tap("Elegir fotos")
        Thread.sleep(forTimeInterval: 4)
        let photo = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        let add = app.buttons.matching(NSPredicate(format: "label IN {'Agregar', 'Añadir', 'Listo', 'Add', 'Done'}")).firstMatch
        if add.waitForExistence(timeout: 3) { add.tap() }
        Thread.sleep(forTimeInterval: 2)
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("¿Qué se ve en la foto? Una frase.")
        tap("Enviar")
        shot("photo-sent", wait: 2)
        _ = app.buttons["Copiar"].firstMatch.waitForExistence(timeout: 120)
        shot("photo-done", wait: 1)
    }

    /// Every screen at a glance, for checking a look: dark, large text.
    func testGlance() {
        shot("g-chat", wait: 2)
        app.tabBars.buttons["Apps"].tap()
        shot("g-apps", wait: 2.5)
        for (name, file) in [("Aires", "g-climate"), ("Cajas", "g-boxes"), ("Gastos", "g-expenses"), ("Traductor", "g-translator")] {
            app.buttons[name].firstMatch.tap()
            shot(file, wait: 2.5)
            tap("Cerrar")
            Thread.sleep(forTimeInterval: 1)
        }
        app.tabBars.buttons["Chat"].tap()
        tap("Chats")
        let code = app.staticTexts["Script de respaldo"].firstMatch
        if code.waitForExistence(timeout: 4) { code.tap(); shot("g-code", wait: 2) }
    }

    /// What a phone that had everything shows once the network is gone.
    func testOffline() throws {
        guard settings["TOUR_IS_OFFLINE"] != nil else { throw XCTSkip("Needs the API to be down") }
        app.tabBars.buttons["Apps"].tap()
        for (name, file) in [("Aires", "o-climate"), ("Cajas", "o-boxes"), ("Gastos", "o-expenses")] {
            app.buttons[name].firstMatch.tap()
            shot(file, wait: 2.5)
            if name == "Aires" { app.switches.firstMatch.tap(); shot("o-climate-change", wait: 2); app.alerts.buttons.firstMatch.tap() }
            tap("Cerrar")
            Thread.sleep(forTimeInterval: 1)
        }
        app.tabBars.buttons["Chat"].tap()
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("Hola")
        tap("Enviar")
        shot("o-chat", wait: 2.5)
        tap("Chats")
        shot("o-history", wait: 1.5)
    }
}
