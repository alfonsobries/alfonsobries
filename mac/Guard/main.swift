import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
guard getuid() == 0 else {
    print("Lo prende macOS. Para quitarlo: sudo \(GuardPlace.program) --quitar")
    exit(1)
}
if arguments == ["--quitar"] {
    for path in [GuardPlace.daemon, GuardPlace.folder, GuardPlace.program] { try? FileManager.default.removeItem(atPath: path) }
    let stop = Process()
    stop.executableURL = URL(filePath: "/bin/launchctl")
    stop.arguments = ["bootout", "system/" + GuardPlace.label]
    try? stop.run()
    stop.waitUntilExit()
    print("Listo. La app ya no se abre sola.")
    exit(0)
}
guard arguments.count == 1, let uid = uid_t(arguments[0]), let watch = Watch(uid: uid) else { exit(64) }
watch.run()
