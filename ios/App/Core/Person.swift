import Foundation

nonisolated struct Person: Codable, Equatable, Sendable {
    enum Member: String, Codable, Sendable, CaseIterable {
        case alfonso, saida
        var name: String { rawValue.capitalized }
        var partner: Member { self == .alfonso ? .saida : .alfonso }
    }

    let id: Int
    let name: String
    let familyMember: String?

    var member: Member? { familyMember.flatMap(Member.init) }
    var firstName: String { member?.name ?? name.components(separatedBy: " ").first ?? name }
}
