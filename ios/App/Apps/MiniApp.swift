import SwiftUI

enum MiniApp: String, CaseIterable, Identifiable {
    case climate = "aires"
    case plugs = "conectores"
    case boxes = "cajas"
    case expenses = "gastos"
    case savings = "ahorro"
    case printing = "imprimir"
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
        case .printing: "Imprimir"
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
        case .printing: .iconImprimir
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
        case .printing: .indigo
        case .translator: .indigo
        case .vpn: .teal
        case .blocking: .indigo
        case .gym: .green
        }
    }
}

struct AppIcon: View {
    let app: MiniApp
    var size: CGFloat = 64

    var body: some View {
        Image(app.icon).resizable().scaledToFit().frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.235, style: .continuous))
    }
}
