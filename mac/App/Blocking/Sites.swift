import Foundation

/// The sites of a group, and whether an address belongs to one of them.
nonisolated enum Sites {
    /// Reads a pasted list: one per line or separated by commas, as domains,
    /// addresses or lines of a hosts file.
    static func parse(_ text: String) -> [String] {
        var seen: Set<String> = []
        return text.split(whereSeparator: \.isNewline)
            .map { $0.prefix { $0 != "#" } }
            .flatMap { $0.split { $0.isWhitespace || $0 == "," || $0 == ";" } }
            .compactMap { domain(String($0)) }
            .filter { seen.insert($0).inserted }
    }

    /// The bare domain in what somebody wrote, or nothing when it isn't one.
    static func domain(_ text: String) -> String? {
        var text = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        text = String(text.prefix { $0 != "/" && $0 != "?" && $0 != ":" })
        while text.hasPrefix("*.") { text.removeFirst(2) }
        for prefix in ["www.", "."] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if text.hasSuffix(".") { text.removeLast() }

        // Non-Latin domains compare in the form browsers report.
        if !text.allSatisfy(\.isASCII) { text = URL(string: "https://\(text)")?.host() ?? "" }

        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        // At least two parts, so "com" never blocks half the internet, and a
        // last part with letters, so the addresses of a hosts file don't count.
        guard parts.count > 1, text != "localhost.localdomain",
              parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }),
              parts.last?.contains(where: \.isLetter) == true
        else { return nil }
        return text
    }

    /// The site of the list an address belongs to: the site itself or anything under it.
    static func match(_ address: String, in sites: Set<String>) -> String? {
        guard var host = host(of: address) else { return nil }
        while true {
            if sites.contains(host) { return host }
            guard let dot = host.firstIndex(of: ".") else { return nil }
            host = String(host[host.index(after: dot)...])
        }
    }

    /// The site that keeps an address on pause, unless it was freed.
    static func paused(_ address: String, in sites: Set<String>, except free: Set<String>) -> String? {
        guard free.isEmpty || match(address, in: free) == nil else { return nil }
        return match(address, in: sites)
    }

    static func host(of address: String) -> String? {
        var address = address
        if address.hasPrefix("view-source:") { address.removeFirst("view-source:".count) }
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), var host = url.host()?.lowercased() else { return nil }
        if host.hasSuffix(".") { host.removeLast() }

        // A page opened through Google's translator is still that page.
        if host.hasSuffix(".translate.goog") {
            host = host.dropLast(".translate.goog".count)
                .replacingOccurrences(of: "--", with: "\u{0}").replacingOccurrences(of: "-", with: ".").replacingOccurrences(of: "\u{0}", with: "-")
        }
        return host
    }
}
