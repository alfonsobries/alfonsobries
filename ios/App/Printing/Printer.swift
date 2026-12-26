import Foundation
import Network

/// A printer on the wifi and what it says about itself.
nonisolated struct PrinterStatus: Equatable, Sendable {
    struct Ink: Equatable, Sendable, Identifiable {
        let name: String
        let level: Int
        var id: String { name }
    }

    var isBusy = false
    /// What somebody has to go and do, in plain words.
    var need: String?
    var inks: [Ink] = []
    var paper: Paper?

    init() {}

    init(_ answer: IPPResponse) {
        let reasons = answer.strings("printer-state-reasons")
        isBusy = answer.int("printer-state") == 4 || answer.bool("printer-is-accepting-jobs") == false
        need = Self.need(reasons)
        inks = zip(answer.strings("marker-names"), answer.ints("marker-levels")).compactMap { name, level in
            Self.ink(name).map { Ink(name: $0, level: min(max(level, 0), 100)) }
        }
        paper = answer.strings("media-ready").lazy.compactMap(Self.paper).first
    }

    static func need(_ reasons: [String]) -> String? {
        let known = [
            ("media-jam", "Se atoró una hoja. Sácala con cuidado y vuelve a intentar."),
            ("media-empty", "No tiene papel. Ponle hojas."),
            ("media-needed", "No tiene papel. Ponle hojas."),
            ("cover-open", "La tapa está abierta. Ciérrala."),
            ("door-open", "La tapa está abierta. Ciérrala."),
            ("marker-supply-empty", "Se acabó la tinta. Revisa los tanques."),
            ("marker-waste-full", "Hay que cambiar el cartucho de mantenimiento."),
            ("paused", "Está en pausa. Mira la pantalla de la impresora."),
            ("offline", "Está desconectada. Apágala y préndela."),
        ]
        // Warnings and reports don't stop a print.
        let stops = reasons.filter { !$0.hasSuffix("-report") && !$0.hasSuffix("-warning") }
        return known.first { reason, _ in stops.contains { $0.hasPrefix(reason) } }?.1
    }

    private static func ink(_ name: String) -> String? {
        ["Black": "Negro", "Gray": "Gris", "Red": "Rojo", "Cyan": "Azul", "Magenta": "Rosa", "Yellow": "Amarillo"].first { name.hasPrefix($0.key) }?.value
    }

    private static func paper(_ name: String) -> Paper? {
        ["na_letter_8.5x11in": .letter, "na_legal_8.5x14in": .legal, "na_index-4x6_4x6in": .photo4x6, "na_5x7_5x7in": .photo5x7][name]
    }
}

nonisolated enum PrintFailure: LocalizedError {
    case unreachable, busy, refused, unreadable

    var errorDescription: String? {
        switch self {
        case .unreachable: "La impresora dejó de responder. Revisa que siga prendida y vuelve a intentar."
        case .busy: "La impresora está ocupada con otra impresión. Espera a que termine y vuelve a intentar."
        case .refused: "La impresora no aceptó la hoja. Prueba con otro papel o calidad."
        case .unreadable: "No se pudo preparar la hoja."
        }
    }
}

/// The printers of the house. The first is the one everything starts on.
nonisolated enum PrinterKind: String, CaseIterable, Identifiable, Sendable {
    case canon, epson

    var id: String { rawValue }
    var name: String { self == .canon ? "Canon" : "Epson" }

    /// How it announces itself: one speaks AirPrint, the other only takes
    /// what it already understands.
    fileprivate var service: String { self == .canon ? "_ipp._tcp" : "_pdl-datastream._tcp" }

    fileprivate func matches(_ record: NWTXTRecord) -> Bool {
        switch self {
        case .canon: record["pdl"]?.contains("image/urf") == true && record["usb_MFG"]?.uppercased() != "EPSON"
        case .epson: record["usb_MFG"]?.uppercased() == "EPSON" || record["ty"]?.uppercased().hasPrefix("EPSON") == true
        }
    }

    /// The Epson has no draft for plain paper.
    var qualities: [PrintQuality] { self == .canon ? PrintQuality.allCases : [.normal, .high] }
}

nonisolated struct Printer: Hashable, Sendable {
    let name: String
    let host: String
    let port: Int
    var kind = PrinterKind.canon

    private var epson: EpsonPrinter { EpsonPrinter(host: host, port: port) }

    var uri: String { "ipp://\(host):\(port)/ipp/print" }

    func status() async throws -> PrinterStatus {
        if kind == .epson { return try await epson.status() }
        var request = IPPRequest(.printerAttributes, printer: uri)
        request.add(.keyword, "requested-attributes", "printer-state", "printer-state-reasons", "printer-is-accepting-jobs", "marker-names", "marker-levels", "media-ready")
        request.begin(.end)
        return PrinterStatus(try await ask(request))
    }

    func isDone(job: Int) async throws -> Bool {
        var request = IPPRequest(.jobAttributes, printer: uri)
        request.add(.integer, "job-id", job)
        request.begin(.end)
        // A job it no longer remembers is over.
        guard let state = try await ask(request).int("job-state") else { return true }
        return state >= 7
    }

    func cancel(job: Int) async {
        if kind == .epson { return await epson.reset() }
        var request = IPPRequest(.cancelJob, printer: uri)
        request.add(.integer, "job-id", job)
        request.begin(.end)
        _ = try? await ask(request)
    }

    /// Sends a file that already carries the request and the pages.
    func send(_ file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Int? {
        let watcher = UploadWatcher(progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: watcher, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            // The printer takes the pages as it prints them, so it can be slow.
            let (data, _) = try await session.upload(for: http(timeout: 600), fromFile: file)
            guard let answer = IPPResponse(data) else { throw PrintFailure.unreachable }
            guard answer.isSuccess else { throw [0x0506, 0x0507].contains(answer.status) ? PrintFailure.busy : PrintFailure.refused }
            return answer.int("job-id")
        } catch let error as URLError where error.code != .cancelled {
            throw PrintFailure.unreachable
        }
    }

    private func ask(_ request: IPPRequest) async throws -> IPPResponse {
        var http = http(timeout: 8)
        http.httpBody = request.data
        let (data, _) = try await URLSession.shared.data(for: http)
        guard let answer = IPPResponse(data) else { throw PrintFailure.unreachable }
        return answer
    }

    private func http(timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: "http://\(host):\(port)/ipp/print")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
        return request
    }
}

private nonisolated final class UploadWatcher: NSObject, URLSessionTaskDelegate, Sendable {
    let progress: @Sendable (Double) -> Void
    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_: URLSession, task _: URLSessionTask, didSendBodyData _: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { progress(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
    }
}

/// Keeps looking for the printer while a screen needs it.
@Observable final class PrinterFinder {
    enum State: Equatable { case searching, ready, missing, noWifi, denied }

    private(set) var printer: Printer?
    private(set) var status = PrinterStatus()
    private(set) var state = State.searching

    var kind: PrinterKind {
        didSet {
            guard kind != oldValue else { return }
            hunt?.cancel()
            printer = nil
            status = PrinterStatus()
            if state != .noWifi, state != .denied { state = .searching }
            standIn()
        }
    }

    private var hunt: Task<Found, Never>?

    init(_ kind: PrinterKind = .canon) { self.kind = kind }

    private func standIn() {
        guard let fake = Self.sample else { return }
        (printer, status, state) = fake
        printer?.kind = kind
        if kind == .epson { (status.inks, status.paper) = ([], nil) }
    }

    /// The address answers, but only for the printers the app can talk to.
    func run() async {
        if Self.sample != nil { return standIn() }
        async let network: Void = watchWifi()
        async let search: Void = browse()
        async let checks: Void = watchStatus()
        _ = await (network, search, checks)
    }

    func refresh() async {
        guard let printer, Self.sample == nil else { return }
        do {
            let status = try await printer.status()
            // Somebody may have picked another while this one answered.
            guard printer == self.printer else { return }
            self.status = status
            state = .ready
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard printer == self.printer else { return }
            self.printer = nil
            if state == .ready { state = .missing }
        }
    }

    private func watchStatus() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(4))
        }
    }

    private func watchWifi() async {
        for await path in NWPathMonitor() {
            let isHome = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) || path.availableInterfaces.contains { $0.type == .wifi }
            if !isHome { state = .noWifi; printer = nil } else if state == .noWifi { state = .searching }
        }
    }

    private func browse() async {
        while !Task.isCancelled {
            if printer == nil {
                let kind = kind, hunt = Task { await Self.search(kind) }
                self.hunt = hunt
                let found = await withTaskCancellationHandler { await hunt.value } onCancel: { hunt.cancel() }
                if Task.isCancelled { return }
                guard kind == self.kind else { continue }
                switch found {
                case let .found(printer): self.printer = printer; await refresh()
                case .denied: state = .denied
                case .nothing: if state != .noWifi { state = .missing }
                }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private enum Found: Sendable { case found(Printer), denied, nothing }

    private static func search(_ kind: PrinterKind) async -> Found {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: kind.service, domain: nil), using: NWParameters())
        let results = AsyncStream<Result<[NWBrowser.Result], NWError>> { stream in
            browser.browseResultsChangedHandler = { results, _ in stream.yield(.success(Array(results))) }
            browser.stateUpdateHandler = { state in
                switch state {
                case let .waiting(error), let .failed(error): stream.yield(.failure(error))
                default: break
                }
            }
            stream.onTermination = { _ in browser.cancel() }
            browser.start(queue: .global())
            // Bonjour answers at once or not at all.
            DispatchQueue.global().asyncAfter(deadline: .now() + 7) { stream.finish() }
        }

        for await result in results {
            switch result {
            case let .failure(error):
                if case let .dns(code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { return .denied }
            case let .success(found):
                for service in found.sorted(by: { "\($0.endpoint)" < "\($1.endpoint)" }) {
                    guard case let .service(name, _, _, _) = service.endpoint, case let .bonjour(record) = service.metadata,
                          kind.matches(record), let address = await resolve(service.endpoint) else { continue }
                    return .found(Printer(name: name, host: address.host, port: address.port, kind: kind))
                }
            }
        }
        return .nothing
    }

    /// Connecting is how the system turns a service into an address.
    private static func resolve(_ endpoint: NWEndpoint) async -> (host: String, port: Int)? {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        let states = AsyncStream<NWConnection.State> { stream in
            connection.stateUpdateHandler = { stream.yield($0) }
            stream.onTermination = { _ in connection.cancel() }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) { stream.finish() }
        }
        for await state in states {
            switch state {
            case .ready:
                guard case let .hostPort(.ipv4(host), port) = connection.currentPath?.remoteEndpoint else { return nil }
                return (host.rawValue.map(String.init).joined(separator: "."), Int(port.rawValue))
            case .failed, .cancelled: return nil
            default: continue
            }
        }
        return nil
    }

    /// `PRINTER=ready` and the like stand in for a printer in a debug build.
    private static var sample: (Printer?, PrinterStatus, State)? {
        #if DEBUG
            guard let name = ProcessInfo.processInfo.environment["PRINTER"], !name.contains(".") else { return nil }
            var status = PrinterStatus()
            status.inks = [("Negro", 40), ("Gris", 50), ("Rojo", 60), ("Azul", 60), ("Rosa", 60), ("Amarillo", 60)].map { .init(name: $0.0, level: $0.1) }
            status.paper = .letter
            switch name {
            case "ready": return (Printer(name: "Impresora", host: "127.0.0.1", port: 8631), status, .ready)
            case "paper": status.need = PrinterStatus.need(["media-empty-error"]); return (Printer(name: "Impresora", host: "127.0.0.1", port: 8631), status, .ready)
            case "wifi": return (nil, status, .noWifi)
            case "denied": return (nil, status, .denied)
            default: return (nil, status, .missing)
            }
        #else
            return nil
        #endif
    }
}
