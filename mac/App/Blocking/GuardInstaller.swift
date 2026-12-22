import AppKit

/// Puts the service in place. macOS asks for the password in its own window, and
/// this app never sees it.
@Observable
final class GuardInstaller {
    enum State { case missing, old, ready }

    static let shared = GuardInstaller()

    private(set) var state = State.missing
    private(set) var isWorking = false
    var problem: String?

    private static let source = Bundle.main.bundlePath + "/Contents/Helpers/AlfonsoGuard"

    init() { check() }

    func check() {
        let files = FileManager.default
        guard files.fileExists(atPath: GuardPlace.daemon), files.fileExists(atPath: GuardPlace.program) else { state = .missing; return }
        state = NSDictionary(contentsOfFile: GuardPlace.daemon)?[GuardPlace.versionKey] as? Int ?? 0 >= GuardPlace.version ? .ready : .old
    }

    func install() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false; check() }
        let script = Self.script(source: Self.source, uid: getuid())
        let quoted = script.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
        let result = await Shell.run("osascript", ["-e", "do shell script \"\(quoted)\" with prompt \"Alfonso quiere proteger el bloqueo de esta Mac.\" with administrator privileges"], seconds: 300)
        // -128 is pressing Cancel.
        if !result.isGood, !result.problem.contains("-128") { problem = "No se pudo instalar. \(result.problem)" }
    }

    /// The copy is checked where only root can write, before it runs.
    nonisolated static func script(source: String, uid: uid_t) -> String {
        func quote(_ text: String) -> String { "'" + text.replacing("'", with: "'\\''") + "'" }
        let new = GuardPlace.program + ".new"
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>\
        <key>Label</key><string>\(GuardPlace.label)</string><key>\(GuardPlace.versionKey)</key><integer>\(GuardPlace.version)</integer><key>ProgramArguments</key><array><string>\(GuardPlace.program)</string><string>\(uid)</string></array>\
        <key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ProcessType</key><string>Background</string></dict></plist>
        """
        return [
            "set -e", "umask 022", "mkdir -p /Library/PrivilegedHelperTools",
            "install -o root -g wheel -m 755 \(quote(source)) \(quote(new))",
            "codesign --verify --strict -R=\(quote(GuardPlace.requirement)) \(quote(new)) || { rm -f \(quote(new)); exit 1; }",
            "mv -f \(quote(new)) \(quote(GuardPlace.program))",
            "printf '%s' \(quote(plist)) > \(quote(GuardPlace.daemon))",
            "chown root:wheel \(quote(GuardPlace.daemon))", "chmod 644 \(quote(GuardPlace.daemon))",
            "launchctl bootout system/\(GuardPlace.label) 2>/dev/null || true",
            "for i in 1 2 3 4 5; do launchctl bootstrap system \(quote(GuardPlace.daemon)) && exit 0; sleep 1; done", "exit 1",
        ].joined(separator: "\n")
    }
}
