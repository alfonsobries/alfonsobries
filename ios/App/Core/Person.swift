import Foundation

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
