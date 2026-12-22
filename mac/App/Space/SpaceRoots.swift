import Foundation

/// Where projects live on this Mac. The app and the terminal share the list.
nonisolated enum SpaceRoots {
    static let key = "espacio-carpetas"

    static var usual: [String] {
        ["Projects", "Worktrees", "Developer", "Code", "Sites", "dev", "src", "repos", "workspace"].map { NSHomeDirectory() + "/" + $0 }.filter(Disk.isFolder)
    }

    static var added: [String] {
        get { (UserDefaults.standard.stringArray(forKey: key) ?? []).filter(Disk.isFolder) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static var all: [String] { usual + added.filter { !usual.contains($0) } }

    /// Without it macOS hides some folders, or asks for each one.
    static var hasFullAccess: Bool { access(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db", R_OK) == 0 && FileHandle(forReadingAtPath: NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db") != nil }
}
