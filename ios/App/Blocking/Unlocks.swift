import Foundation
import ManagedSettings

/// Time the other parent gives on one blocked app. The phone remembers which
/// app it asked for; the API only ever sees its name.
nonisolated enum Unlocks {
    /// One app or site asked for, and how the other parent answered.
    struct Ask: Codable, Equatable {
        enum Status: String, Codable, Sendable { case pending, approved, denied, expired }

        var id: Int
        var application: ApplicationToken?
        var domain: WebDomainToken?
        /// Asked from the app for a whole group, when the shield couldn't ask.
        var group: UUID?
        var name: String
        var askedAt: Date
        var status: Status = .pending
        /// While approved, when the app blocks again.
        var until: Date?

        func isWaiting(at now: Date = .now) -> Bool {
            status == .pending && now.timeIntervalSince(askedAt) < Unlocks.waitingTime
        }

        func isFree(at now: Date = .now) -> Bool {
            status == .approved && (until.map { now < $0 } ?? false)
        }

        func matches(application token: ApplicationToken?, domain web: WebDomainToken?) -> Bool {
            (token != nil && application == token) || (web != nil && domain == web)
        }
    }

    /// What one request looks like in the API.
    struct Remote: Decodable, Sendable {
        let id: Int
        let status: String
        let until: Date?
    }

    private struct Body: Encodable {
        let group: String
        let app: String?
        let minutes: Int
        let message: String?
    }

    /// Something to ask for, handed from the shield to the app, where there is
    /// room to choose the time and write a message.
    struct Draft: Codable, Equatable, Identifiable {
        var id = UUID()
        var groupName: String
        var name: String?
        var application: ApplicationToken?
        var domain: WebDomainToken?
        var wholeGroup: UUID?
        var madeAt = Date.now

        var subject: String { name ?? groupName }
        /// One left behind is not what the app was opened for.
        func isFresh(at now: Date = .now) -> Bool { now.timeIntervalSince(madeAt) < 10 * 60 }
    }

    enum Failure: Error { case signedOut, refused(String) }

    static let choices = [15, 30, 60, 120]
    /// What a shield offers. It fits three options, and the last one opens the app.
    static let shieldChoices = [15, 60]
    static let messageLimit = 200
    /// How long a request waits for an answer.
    static let waitingTime: TimeInterval = 2 * 60 * 60

    private static let key = "blocking-asks"
    private static let draftKey = "blocking-draft"

    static func leave(_ draft: Draft) {
        Vault.set((try? JSONEncoder().encode(draft)).map { String(decoding: $0, as: UTF8.self) }, for: draftKey)
    }

    /// The draft the shield left, once.
    static func takeDraft(at now: Date = .now) -> Draft? {
        guard let text = Vault.get(draftKey) else { return nil }
        Vault.set(nil, for: draftKey)
        guard let draft = try? JSONDecoder().decode(Draft.self, from: Data(text.utf8)), draft.isFresh(at: now) else { return nil }
        return draft
    }

    static func load() -> [Ask] {
        Vault.get(key).flatMap { try? JSONDecoder().decode([Ask].self, from: Data($0.utf8)) } ?? []
    }

    /// Keeps the last day: older answers matter to nobody.
    static func save(_ asks: [Ask], now: Date = .now) {
        let kept = asks.filter { now.timeIntervalSince($0.askedAt) < 24 * 60 * 60 || $0.isFree(at: now) }
        Vault.set((try? JSONEncoder().encode(kept)).map { String(decoding: $0, as: UTF8.self) }, for: key)
        Blocking.shareWithWidgets(asks: kept, now: now)
    }

    static func ask(for application: ApplicationToken?, domain: WebDomainToken?, in asks: [Ask] = load()) -> Ask? {
        asks.filter { $0.matches(application: application, domain: domain) }.max { $0.askedAt < $1.askedAt }
    }

    /// The apps and sites free right now, across every group.
    static func free(at now: Date = .now, in asks: [Ask] = load()) -> (applications: Set<ApplicationToken>, domains: Set<WebDomainToken>, groups: Set<UUID>) {
        let live = asks.filter { $0.isFree(at: now) }
        return (Set(live.compactMap(\.application)), Set(live.compactMap(\.domain)), Set(live.compactMap(\.group)))
    }

    /// When the next freed app blocks again.
    static func nextEnd(after now: Date = .now, in asks: [Ask] = load()) -> Date? {
        asks.filter { $0.isFree(at: now) }.compactMap(\.until).min()
    }

    /// The name the other parent goes by, for the shield and the app.
    static var partnerName: String { Vault.get("partner-name") ?? "Saida" }

    // MARK: - API

    /// Asks the other parent, and remembers the app under the request's id.
    static func request(group: String, name: String?, application: ApplicationToken?, domain: WebDomainToken?, minutes: Int, message: String? = nil, wholeGroup: UUID? = nil) async throws -> Ask {
        let remote = try await call("POST", "unlock-requests", body: Body(group: group, app: name.map { String($0.prefix(80)) }, minutes: minutes, message: message))
        var asks = load()
        asks.removeAll { $0.id == remote.id }
        let ask = Ask(id: remote.id, application: application, domain: domain, group: wholeGroup, name: name ?? group, askedAt: .now, status: Ask.Status(rawValue: remote.status) ?? .pending, until: remote.until)
        asks.append(ask)
        save(asks)
        return ask
    }

    /// Reads the answers to every request still waiting. True when one changed.
    @discardableResult
    static func refresh() async -> Bool {
        var asks = load()
        var changed = false
        for index in asks.indices where asks[index].status == .pending {
            guard let remote = try? await call("GET", "unlock-requests/\(asks[index].id)") else { continue }
            let status = Ask.Status(rawValue: remote.status) ?? .pending
            if status != asks[index].status || remote.until != asks[index].until {
                asks[index].status = status
                asks[index].until = remote.until
                changed = true
            }
        }
        if changed { save(asks) }
        return changed
    }

    private static func call(_ method: String, _ path: String, body: Body? = nil) async throws -> Remote {
        guard let token = Vault.get("api-token") else { throw Failure.signedOut }
        var request = URLRequest(url: Config.apiURL.appending(path: path), timeoutInterval: 12)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("es", forHTTPHeaderField: "Accept-Language")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw Failure.refused(message ?? "No se pudo enviar.")
        }
        struct Envelope: Decodable { let data: Remote }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Envelope.self, from: data).data
    }
}

/// Whether a blocked app or site can be asked for. Only what somebody put in a
/// group: the web filter covers sites too, and those are nobody else's business.
nonisolated enum AskRule: Equatable {
    case refused
    case named
    /// It may be the filter's, so its name is neither kept nor sent.
    case unnamed

    static func decide(isSite: Bool, isListed: Bool, isInGroup: Bool, isGroupCovering: Bool, filtersWeb: Bool) -> AskRule {
        guard isInGroup else { return .refused }
        // A site that came with a category looks the same as a filtered one.
        guard isSite, filtersWeb, !isListed else { return .named }
        return isGroupCovering ? .unnamed : .refused
    }

    static func decide(application: ApplicationToken?, domain: WebDomainToken?, group: BlockGroup?, plan: Blocking.Plan, asks: [Unlocks.Ask], at now: Date) -> AskRule {
        let isListed = domain.map { domain in plan.groups.contains { $0.selection.webDomainTokens.contains(domain) } } ?? false
        let free = Unlocks.free(at: now, in: asks)
        let isFree = group.map { free.groups.contains($0.id) } ?? false || domain.map(free.domains.contains) ?? false
        let isCovering = group.map { BlockLock.isLocked($0, at: now) } ?? false
        return decide(isSite: application == nil, isListed: isListed, isInGroup: group != nil, isGroupCovering: isCovering && !isFree, filtersWeb: plan.blocksAdult)
    }
}

/// What a group's shield covers once some of its apps are free.
nonisolated enum ShieldCut {
    struct Result<App: Hashable, Category: Hashable, Domain: Hashable> {
        var applications: Set<App>
        var categories: Set<Category>
        var categoryExceptions: Set<App>
        var domains: Set<Domain>
        var domainCategoryExceptions: Set<Domain>
    }

    static func cut<App: Hashable, Category: Hashable, Domain: Hashable>(
        applications: Set<App>, categories: Set<Category>, domains: Set<Domain>,
        freeApplications: Set<App>, freeDomains: Set<Domain>
    ) -> Result<App, Category, Domain> {
        Result(
            applications: applications.subtracting(freeApplications),
            categories: categories,
            categoryExceptions: categories.isEmpty ? [] : freeApplications,
            domains: domains.subtracting(freeDomains),
            domainCategoryExceptions: categories.isEmpty ? [] : freeDomains
        )
    }
}

/// The names the shield saw, so the button on it can say which app it asks for.
nonisolated enum ShieldMemory {
    struct Seen: Codable {
        var application: ApplicationToken?
        var domain: WebDomainToken?
        var name: String?
        var group: String?
    }

    private static let key = "shield-seen"

    static func remember(_ seen: Seen) {
        var all = load().filter { !(($0.application != nil && $0.application == seen.application) || ($0.domain != nil && $0.domain == seen.domain)) }
        all.append(seen)
        save(all)
    }

    private static func save(_ all: [Seen]) {
        Vault.set((try? JSONEncoder().encode(Array(all.suffix(40)))).map { String(decoding: $0, as: UTF8.self) }, for: key)
    }

    static func forget(application: ApplicationToken?, domain: WebDomainToken?) {
        guard lookup(application: application, domain: domain) != nil else { return }
        save(load().filter { !(($0.application != nil && $0.application == application) || ($0.domain != nil && $0.domain == domain)) })
    }

    static func lookup(application: ApplicationToken?, domain: WebDomainToken?) -> Seen? {
        load().last { ($0.application != nil && $0.application == application) || ($0.domain != nil && $0.domain == domain) }
    }

    private static func load() -> [Seen] {
        Vault.get(key).flatMap { try? JSONDecoder().decode([Seen].self, from: Data($0.utf8)) } ?? []
    }
}
