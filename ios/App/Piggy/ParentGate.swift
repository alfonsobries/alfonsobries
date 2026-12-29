import LocalAuthentication
import SwiftUI

/// Asks for the parent holding the phone before anything changes. Looking and
/// playing never needs it.
@Observable
final class ParentGate {
    var problem: String?

    func pass(_ reason: String) async -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["PARENT_GATE"] == "open" { return true }
        #endif
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where error.code == .passcodeNotSet {
            problem = "Este iPhone no tiene código. Ponle uno en Ajustes para que solo ustedes puedan mover el dinero."
        } catch {}
        return false
    }
}
