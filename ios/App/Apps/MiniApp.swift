import SwiftUI

enum MiniApp: String, CaseIterable, Identifiable {
    case climate = "aires"
    case plugs = "conectores"
    case boxes = "cajas"
    case expenses = "gastos"
    case savings = "ahorro"
    case regina, andres
    case wallet = "wallet"
    case printing = "imprimir"
    case scanning = "escanear"
    case translator = "traductor"
    case vpn = "vpn"
    case blocking = "bloqueo"
    case gym = "gimnasio"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .climate: "Aires"
        case .plugs: "Conectores"
        case .boxes: "Cajas"
        case .expenses: "Gastos"
        case .savings: "Ahorro"
        case .regina: "Regina"
        case .andres: "Andrés"
        case .wallet: "Wallet"
        case .printing: "Imprimir"
        case .scanning: "Escanear"
        case .translator: "Traductor"
        case .vpn: "VPN"
        case .blocking: "Bloqueo"
        case .gym: "Gimnasio"
        }
    }

    var icon: ImageResource {
        switch self {
        case .climate: .iconAires
        case .plugs: .iconConectores
        case .boxes: .iconCajas
        case .expenses: .iconGastos
        case .savings: .iconAhorro
        case .regina: .iconRegina
        case .andres: .iconAndres
        case .wallet: .iconWallet
        case .printing: .iconImprimir
        case .scanning: .iconEscanear
        case .translator: .iconTraductor
        case .vpn: .iconVPN
        case .blocking: .iconBloqueo
        case .gym: .iconGimnasio
        }
    }

    var tint: Color {
        switch self {
        case .climate: .blue
        case .plugs: .orange
        case .boxes: .orange
        case .expenses: .green
        case .savings: SavingsColor.tint
        case .regina: PiggyChild.regina.tint
        case .andres: PiggyChild.andres.tint
        case .wallet: .indigo
        case .printing: .indigo
        case .scanning: .teal
        case .translator: .indigo
        case .vpn: .teal
        case .blocking: .indigo
        case .gym: .green
        }
    }
}

extension MiniApp {
    /// Other words someone would look for it with.
    var keywords: [String] {
        switch self {
        case .climate: ["aire acondicionado", "clima", "temperatura", "calor", "frío"]
        case .plugs: ["enchufes", "contactos", "luces", "lámpara", "timer"]
        case .boxes: ["bodega", "guardar", "etiquetas", "inventario"]
        case .expenses: ["dinero", "compras", "tarjeta", "presupuesto"]
        case .savings: ["dinero", "meta", "departamento"]
        case .regina, .andres: ["banco", "alcancía", "ahorros", "frasco", "monedas", "domingo", "juguetes"]
        case .wallet: ["cartera", "documentos", "pasaporte", "visa", "INE", "licencia", "identificación"]
        case .printing: ["impresora", "fotos", "fotocopiar", "Canon", "Epson"]
        case .scanning: ["escáner", "digitalizar", "documentos", "PDF", "copias", "Epson"]
        case .translator: ["traducir", "inglés", "idioma"]
        case .vpn: ["país", "internet", "red"]
        case .blocking: ["bloquear", "redes", "tiempo", "foco"]
        case .gym: ["ejercicio", "rutina", "entrenar"]
        }
    }

    /// The VPN goes through Alfonso's Mac, which only pairs with his phone, and
    /// the gym is his routine.
    static func available(to member: Person.Member?) -> [MiniApp] {
        allCases.filter { ![.vpn, .gym].contains($0) || member == .alfonso }
    }

    /// Names first, so what one types is on top.
    static func matching(_ search: String, in apps: [MiniApp]) -> [MiniApp] {
        let named = apps.filter { $0.name.localizedStandardContains(search) }
        return named + apps.filter { app in !named.contains(app) && app.keywords.contains { $0.localizedStandardContains(search) } }
    }
}

struct AppIcon: View {
    let app: MiniApp
    var size: CGFloat = 64

    var body: some View {
        Image(app.icon).resizable().scaledToFit().frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.235, style: .continuous))
    }
}
