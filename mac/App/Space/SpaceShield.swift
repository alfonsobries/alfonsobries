import Foundation

/// The last word before anything is deleted: it doesn't trust who asks.
nonisolated struct SpaceShield {
    var home = NSHomeDirectory()

    /// Never, neither them nor anything inside.
    private var closed: [String] {
        [".ssh", ".gnupg", ".aws", ".kube", ".config", ".local/bin", ".password-store", "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Mobile Documents",
         "Library/CloudStorage", "Library/Preferences/ByHost", "Library/Application Support/com.apple.TCC", "Library/Application Support/AddressBook",
         "Library/Application Support/com.alfonsobries.mac"].map { home + "/" + $0 }
    }

    /// Never whole, though what is inside can go.
    private var kept: Set<String> {
        var paths: Set = [home, home + "/Library", home + "/.claude", home + "/.claude/projects", home + "/.codex", home + "/.cursor", home + "/.local", home + "/.cache", home + "/.docker"]
        for name in ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications", "Projects", "Worktrees", ".Trash"] { paths.insert(home + "/" + name) }
        return paths
    }

    private static let packages = ["photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "sparsebundle"]

    /// Why it can't be deleted, or `nil` when it can.
    func refusal(_ path: String, action: SpaceItem.Action) -> String? {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }), !path.hasSuffix("/"), !path.contains("//") else { return "La ruta no es válida." }
        guard Disk.exists(path) else { return "Ya no existe." }
        let parent = (path as NSString).deletingLastPathComponent
        // A link on the way could lead somewhere else than what was reviewed.
        guard let real = realpath(parent, nil) else { return "No se puede leer." }
        defer { free(real) }
        guard String(cString: real) == parent else { return "Su ruta pasa por un enlace a otro lugar." }

        // Case doesn't tell two paths apart on this disk.
        let lower = path.lowercased()
        let isApp = path.hasPrefix("/Applications/") && path.hasSuffix(".app") && action == .trash
        guard isApp || path.hasPrefix(home + "/") else { return "Está fuera de tu carpeta." }
        if isApp { return nil }
        if kept.contains(where: { $0.lowercased() == lower }) { return "Es una carpeta que tu Mac necesita." }
        if parent == home + "/Library" { return "Es una carpeta que tu Mac necesita." }
        for base in closed.map({ $0.lowercased() }) where lower == base || lower.hasPrefix(base + "/") || base.hasPrefix(lower + "/") { return "Guarda llaves, correo o datos que no se tocan." }
        // Only the memory of each project, which has no other copy.
        if lower.hasPrefix(home.lowercased() + "/.claude/projects/"), path.split(separator: "/").last == "memory" || Disk.exists(path + "/memory") { return "Tiene la memoria del proyecto." }
        if Self.packages.contains((path as NSString).pathExtension.lowercased()) { return "Es una biblioteca: bórrala desde su app." }
        if path.contains("/.git/") || path.hasSuffix("/.git") { return "Es parte de un repositorio." }

        switch action {
        case .worktree: return nil
        case .delete, .trash:
            if !isCache(lower), let repository = Self.repository(in: path) { return "Adentro hay un repositorio: \(SpaceText.path(repository))" }
            return nil
        case .command, .emptyTrash: return nil
        }
    }

    /// Package managers keep clones of what they download here.
    private func isCache(_ lower: String) -> Bool {
        ["Library/Developer/Xcode/DerivedData", "Library/Caches", ".cache", ".cargo", ".npm", ".bun", ".gradle"].contains { lower.hasPrefix((home + "/" + $0 + "/").lowercased()) }
    }

    /// A checkout at the path or up to four folders below it. Packages bring
    /// none of their own, so those folders aren't opened.
    static func repository(in path: String, depth: Int = 4) -> String? {
        guard Disk.isFolder(path) else { return nil }
        if Disk.exists(path + "/.git") { return path }
        let name = (path as NSString).lastPathComponent
        guard depth > 0, !["node_modules", "vendor", "Pods", "SourcePackages", "checkouts", "repositories"].contains(name), let entries = Disk.entries(of: path) else { return nil }
        for entry in entries where entry.kind == .folder {
            if let found = repository(in: path + "/" + entry.name, depth: depth - 1) { return found }
        }
        return nil
    }
}
