import AuthenticationServices
import Foundation
import UIKit
import UserNotifications

nonisolated struct Person: Codable, Equatable, Sendable {
    enum Member: String, Codable, Sendable, CaseIterable {
        case alfonso, saida
        var name: String { rawValue.capitalized }
    }

    let id: Int
    let name: String
    let familyMember: String?

    var member: Member? { familyMember.flatMap(Member.init) }
    var firstName: String { member?.name ?? name.components(separatedBy: " ").first ?? name }
}

/// Who is using the app. The stored token is what signed in means: only the
/// API rejecting it ends the session, never a missing connection.
@Observable
final class Session {
    static let shared = Session()

    private(set) var person: Person?
    private(set) var api: API?
    private(set) var realtime: Realtime?
    private(set) var signInError: String?
    private(set) var isSigningIn = false

    private static let tokenKey = "api-token"
    private static let personKey = "person"

    var isSignedIn: Bool { api != nil && person != nil }

    func restore() {
        #if DEBUG
        if let token = ProcessInfo.processInfo.environment["API_TOKEN"] { Vault.set(token, for: Self.tokenKey) }
        #endif

        guard api == nil, let token = Vault.get(Self.tokenKey) ?? Vault.previousAppToken() else { return }
        Vault.set(token, for: Self.tokenKey)

        if let data = UserDefaults.standard.data(forKey: Self.personKey) {
            person = try? JSONDecoder().decode(Person.self, from: data)
        }

        connect(with: token)
        Task { await refreshPerson() }
    }

    func refreshPerson() async {
        guard let api, let data = try? await api.data("GET", "user"), let fresh = try? API.decode(Person.self, from: data) else { return }
        keep(fresh)
    }

    func signIn(with result: Result<ASAuthorization, Error>) async {
        signInError = nil

        let credential: ASAuthorizationAppleIDCredential
        switch result {
        case let .success(authorization):
            guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential else { return }
            credential = apple
        case let .failure(error):
            if (error as? ASAuthorizationError)?.code != .canceled {
                signInError = "Apple no pudo confirmar tu cuenta. Intenta de nuevo."
            }
            return
        }

        guard let identity = credential.identityToken.map({ String(decoding: $0, as: UTF8.self) }) else {
            signInError = "Apple no pudo confirmar tu cuenta. Intenta de nuevo."
            return
        }

        isSigningIn = true
        defer { isSigningIn = false }

        nonisolated struct Grant: Decodable, Sendable { let token: String; let user: Person }

        do {
            let name = credential.fullName.map { PersonNameComponentsFormatter().string(from: $0) }?.orNil
            let data = try await API(token: "").data("POST", "auth/apple", body: [
                "id_token": .string(identity), "name": JSON(name), "email": JSON(credential.email),
            ])
            let grant = try API.decode(Grant.self, from: data)
            Vault.set(grant.token, for: Self.tokenKey)
            keep(grant.user)
            connect(with: grant.token)
        } catch APIError.offline {
            signInError = APIError.offline.localizedDescription
        } catch {
            signInError = "No se pudo entrar. Esta app es solo para Alfonso y Saida."
        }
    }

    func signOut() {
        if let api { Task { try? await api.perform("POST", "auth/logout") } }
        end()
    }

    /// Drops everything that belongs to the person, so the next one to sign in
    /// on this phone never sees it.
    func end() {
        Vault.set(nil, for: Self.tokenKey)
        Machine.shared.unpair()
        UserDefaults.standard.removeObject(forKey: Self.personKey)
        DiskCache.clearAll()
        PresenceMonitor.shared.forget()
        LocationHistory.shared.forget()
        realtime?.stop()
        realtime = nil
        api = nil
        person = nil
        Router.shared.reset()
    }

    private func keep(_ fresh: Person) {
        person = fresh
        let partner = fresh.member.flatMap { me in Person.Member.allCases.first { $0 != me } }
        Vault.set(partner?.name, for: "partner-name")
        UserDefaults.standard.set(try? JSONEncoder().encode(fresh), forKey: Self.personKey)
    }

    private func connect(with token: String) {
        let api = API(token: token) { Task { @MainActor in Session.shared.end() } }
        self.api = api
        realtime = Realtime(api: api)
        WatchLink.shared.push(token: token)
        PresenceMonitor.shared.start(api: api)
        LocationHistory.shared.start(api: api)
        Task { await Push.shared.refresh() }
    }
}

/// Registers this phone for notifications with the API.
final class Push: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Push()

    /// Asks once: the other parent's requests for time and answers arrive here.
    func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized: UIApplication.shared.registerForRemoteNotifications()
        case .notDetermined: await ask()
        default: break
        }
    }

    @discardableResult
    func ask() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        return granted
    }

    func store(_ deviceToken: Data) {
        guard let api = Session.shared.api else { return }
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { try? await api.perform("POST", "push-tokens", ["apns_token": .string(token), "environment": .string(Self.environment)]) }
    }

    /// Which of Apple's two push services this build talks to. Only builds run
    /// from Xcode carry a provisioning profile that says development.
    private static var environment: String {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url)
        else { return "production" }
        let text = String(decoding: data, as: UTF8.self).filter { !$0.isWhitespace }
        return text.contains("<key>aps-environment</key><string>development</string>") ? "development" : "production"
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// UIKit expects the answer on the main thread; the async form of this
    /// method returns from another one and the system ends the app for it.
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        let link = (response.notification.request.content.userInfo["url"] as? String).flatMap(URL.init(string:))
        DispatchQueue.main.async {
            if let link { Router.shared.open(link) }
            completionHandler()
        }
    }
}
