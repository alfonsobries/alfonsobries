import Darwin
import Foundation
import OSLog
import Security
import SystemConfiguration

/// Runs as root since the Mac starts. It keeps the app open, puts back its plan
/// when somebody loosens it, and puts back the app when somebody deletes it.
nonisolated final class Watch {
    private let uid: uid_t
    private let gid: gid_t
    private let plan: PlanFile
    private let sealedPlan = PlanFile(url: URL(filePath: GuardPlace.folder + "/bloqueo.json"))
    private let copy = GuardPlace.folder + "/Alfonso.app"
    private let log = Logger(subsystem: GuardPlace.label, category: "guard")

    private var missingSince: Date?
    private var brokenSince: Date?
    private var copied: Data?
    private var tick = 0

    init?(uid: uid_t) {
        guard uid >= 500, let person = getpwuid(uid), let home = person.pointee.pw_dir.map({ String(cString: $0) }) else { return nil }
        self.uid = uid
        gid = person.pointee.pw_gid
        plan = PlanFile(url: URL(filePath: home + "/Library/Application Support/com.alfonsobries.mac/bloqueo.json"))
    }

    func run() -> Never {
        try? FileManager.default.createDirectory(atPath: GuardPlace.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        copied = Self.signature(copy)
        while true {
            autoreleasepool {
                checkPlan()
                if tick % 10 == 0 { checkApp() }
                keepOpen()
            }
            tick += 1
            sleep(3)
        }
    }

    // MARK: The plan

    private func checkPlan() {
        let sealed = try? sealedPlan.load()
        let isSealed = FileManager.default.fileExists(atPath: sealedPlan.url.path)
        let found: MacPlan? = asPerson {
            // Only a normal file: reading a pipe left there would wait forever.
            var info = stat()
            guard lstat(plan.url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 20_000_000 else { return nil }
            return try? plan.load()
        }
        switch Seal.judge(sealed: isSealed ? sealed : nil, found: found, now: .now) {
        case .nothing: break
        case let .accept(new):
            do { try write(new, to: sealedPlan.url) } catch { log.error("The plan couldn't be sealed") }
        case let .restore(old):
            log.notice("The plan was loosened by hand and was put back")
            asPerson { try? write(old, to: plan.url) }
        }
    }

    /// Without the checks of the app: here it is the one that decides.
    private func write(_ plan: MacPlan, to url: URL) throws {
        try JSONEncoder().encode(plan).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Files in somebody's folder are touched as that person: a link left there
    /// can't make root write somewhere else.
    @discardableResult private func asPerson<T>(_ work: () -> T) -> T {
        setegid(gid)
        seteuid(uid)
        defer { seteuid(0); setegid(0) }
        return work()
    }

    // MARK: The app

    /// Keeps a good copy of the app, and brings it back after a minute without it.
    /// An update takes seconds, so it never gets in its way.
    private func checkApp() {
        if let current = Self.signature(GuardPlace.app) {
            brokenSince = nil
            if current != copied, keepCopy() { copied = current }
            return
        }
        let since = brokenSince ?? .now
        brokenSince = since
        guard copied != nil, Date.now.timeIntervalSince(since) > 60 else { return }
        log.notice("The app was missing or changed and was put back")
        let new = "/Applications/.alfonso-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: new) }
        do {
            try FileManager.default.copyItem(atPath: copy, toPath: new)
            guard Self.signature(new) != nil else { return }
            own(new)
            try? FileManager.default.removeItem(atPath: GuardPlace.app)
            try FileManager.default.moveItem(atPath: new, toPath: GuardPlace.app)
            brokenSince = nil
        } catch { log.error("The app couldn't be put back") }
    }

    private func keepCopy() -> Bool {
        let new = copy + ".new"
        try? FileManager.default.removeItem(atPath: new)
        // Checked again once it is where nobody else can change it.
        guard (try? FileManager.default.copyItem(atPath: GuardPlace.app, toPath: new)) != nil, Self.signature(new) != nil else {
            try? FileManager.default.removeItem(atPath: new)
            return false
        }
        try? FileManager.default.removeItem(atPath: copy)
        return (try? FileManager.default.moveItem(atPath: new, toPath: copy)) != nil
    }

    /// Whoever updates the app has to be able to replace it.
    private func own(_ path: String) {
        lchown(path, uid, 80)
        for case let name as String in FileManager.default.enumerator(atPath: path) ?? .init() { lchown(path + "/" + name, uid, 80) }
    }

    /// What identifies this exact build, only when it is ours and nobody touched it.
    static func signature(_ path: String) -> Data? {
        var code: SecStaticCode?, requirement: SecRequirement?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(GuardPlace.appRequirement as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), requirement) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &info) == errSecSuccess
        else { return nil }
        return (info as? [CFString: Any])?[kSecCodeInfoUnique] as? Data
    }

    // MARK: Open

    private func keepOpen() {
        var seen: uid_t = 0
        // Only while this person is the one using the Mac.
        guard SCDynamicStoreCopyConsoleUser(nil, &seen, nil) != nil, seen == uid else { missingSince = nil; return }
        let program = GuardPlace.app + "/Contents/MacOS/Alfonso"
        let running = ProcessTable.read(of: uid).filter { $0.program == program && !$0.command.contains(" --") }
        if !running.isEmpty {
            missingSince = nil
            for process in running where process.isStopped { kill(process.pid, SIGCONT) }
            return
        }
        let since = missingSince ?? .now
        missingSince = since
        guard Date.now.timeIntervalSince(since) > 9, FileManager.default.fileExists(atPath: program) else { return }
        log.notice("The app was closed and was opened again")
        let open = Process()
        open.executableURL = URL(filePath: "/bin/launchctl")
        open.arguments = ["asuser", "\(uid)", "/usr/bin/sudo", "-u", "#\(uid)", "/usr/bin/open", "-g", GuardPlace.app]
        try? open.run()
        open.waitUntilExit()
        missingSince = nil
    }
}
