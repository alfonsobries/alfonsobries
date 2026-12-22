import Foundation

/// What the service does with the plan it finds, against the last one it accepted.
nonisolated enum Seal {
    enum Verdict: Equatable { case accept(MacPlan), restore(MacPlan), nothing }

    static func judge(sealed: MacPlan?, found: MacPlan?, now: Date) -> Verdict {
        guard let sealed else { return found.map(Verdict.accept) ?? .nothing }
        guard let found else {
            // A file deleted or broken by hand can't open anything.
            return sealed.blocksAdult || sealed.groups.contains { MacLock.isLocked($0, at: now) } ? .restore(sealed) : .nothing
        }
        if found == sealed { return .nothing }
        var allowed = MacLock.tightened(from: sealed, to: found, at: now)
        allowed.blocksAdult = found.blocksAdult || sealed.blocksAdult
        return allowed == found ? .accept(found) : .restore(allowed)
    }
}

/// Where the service lives, for whoever installs it and for the service itself.
nonisolated enum GuardPlace {
    /// Goes up when the service or the format of the plan changes: updating it takes
    /// the password, so an update of the app alone doesn't ask.
    static let version = 1
    static let versionKey = "AlfonsoVersion"
    static let label = "com.alfonsobries.guard"
    static let program = "/Library/PrivilegedHelperTools/com.alfonsobries.guard"
    static let daemon = "/Library/LaunchDaemons/com.alfonsobries.guard.plist"
    static let folder = "/Library/Application Support/com.alfonsobries.guard"
    static let app = "/Applications/Alfonso.app"
    static let requirement = #"anchor apple generic and certificate leaf[subject.OU] = "TY2LB9Y7DK""#
    static let appRequirement = requirement + #" and identifier "com.alfonsobries.mac""#
}
