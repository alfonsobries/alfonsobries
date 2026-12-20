import AVFoundation
import SwiftUI

/// A permission the app needs and the person turned off. The system won't ask
/// again, so the alert says what for and opens Settings.
enum Permission: String, Identifiable {
    case microphone, camera, notifications

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: "Sin acceso al micrófono"
        case .camera: "Sin acceso a la cámara"
        case .notifications: "Sin notificaciones"
        }
    }

    var message: String {
        switch self {
        case .microphone: "Para grabar notas de voz, activa el micrófono para Alfonso en Ajustes."
        case .camera: "Para tomar fotos, activa la cámara para Alfonso en Ajustes."
        case .notifications: "Para avisarte cuando se apagan o prenden los aires, activa las notificaciones en Ajustes."
        }
    }

    /// Asks the first time; says whether the camera can be used now.
    static func camera() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }
}

extension View {
    func permissionAlert(_ permission: Binding<Permission?>) -> some View {
        alert(permission.wrappedValue?.title ?? "", isPresented: Binding { permission.wrappedValue != nil } set: { if !$0 { permission.wrappedValue = nil } }, presenting: permission.wrappedValue) { _ in
            Button("Abrir Ajustes") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Ahora no", role: .cancel) {}
        } message: { permission in
            Text(permission.message)
        }
    }
}
