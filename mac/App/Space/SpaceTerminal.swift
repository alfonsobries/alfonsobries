import Foundation

/// The list on the terminal, driven with the keyboard.
final class SpaceTerminal {
    private enum Message: Sendable { case event(SpaceEvent), key(String), tick }
    private enum Mode { case list, search, confirm, working, done }

    private let options: SpaceCommand.Options
    private var items: [String: SpaceItem] = [:]
    private var marked: Set<String> = []
    private var cursor: String?
    private var top = 0
    private var section: SpaceKind.Section?
    private var search = ""
    private var sortsByAge = false
    private var isSearchingDisk = true
    private var mode = Mode.list
    private var notes: [String] = []
    private var frame = 0
    private var freed: Int64 = 0
    private var space = Disk.space()

    init(options: SpaceCommand.Options) { self.options = options }

    func run() async -> Int32 {
        var saved = termios()
        tcgetattr(STDIN_FILENO, &saved)
        var raw = saved
        cfmakeraw(&raw)
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        write("\u{1B}[?1049h\u{1B}[?25l")
        defer {
            write("\u{1B}[?25h\u{1B}[?1049l")
            tcsetattr(STDIN_FILENO, TCSAFLUSH, &saved)
            if freed > 0 { print("Se liberaron \(SpaceText.bytes(freed)).") }
        }

        let (messages, send) = AsyncStream.makeStream(of: Message.self)
        let events = SpaceCommand.events(options)
        let scan = Task.detached { for await event in events { send.yield(.event(event)) } }
        let clock = Task.detached { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(250)); send.yield(.tick) } }
        Thread.detachNewThread {
            var bytes = [UInt8](repeating: 0, count: 32)
            while true {
                let count = read(STDIN_FILENO, &bytes, 32)
                if count <= 0 { break }
                send.yield(.key(String(decoding: bytes[0 ..< count], as: UTF8.self)))
            }
        }
        defer { scan.cancel(); clock.cancel() }

        for await message in messages {
            switch message {
            case let .event(.found(item)): items[item.id] = item
            case let .event(.gone(id)): items[id] = nil; marked.remove(id)
            case .event(.ended): isSearchingDisk = false; draw()
            case .tick:
                frame += 1
                if frame % 40 == 1 { space = Disk.space() }
                if isSearchingDisk { draw() }
            case let .key(key):
                if await !press(key) { return 0 }
                draw()
            }
        }
        return 0
    }

    // MARK: Keys

    private var rows: [SpaceItem] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return items.values.filter { item in
            (section == nil || item.kind.section == section) && (words.isEmpty || "\(item.title) \(item.owner) \(item.kind.title) \(item.path ?? "")".localizedStandardContains(words))
        }.sorted { a, b in
            sortsByAge ? (a.lastUsed ?? .distantFuture, a.id) < (b.lastUsed ?? .distantFuture, b.id) : (b.freed, a.id) < (a.freed, b.id)
        }
    }

    private var chosen: [SpaceItem] { marked.compactMap { items[$0] } }

    private func press(_ key: String) async -> Bool {
        if key == "\u{3}" { return false }
        switch mode {
        case .search:
            switch key {
            case "\r": mode = .list
            case "\u{1B}": search = ""; mode = .list
            case "\u{7F}": search = String(search.dropLast())
            default: if !key.hasPrefix("\u{1B}") { search += key.filter { !$0.isNewline } }
            }
        case .confirm:
            if key == "s" || key == "y" { await clean() } else { mode = .list }
        case .done: mode = .list; notes = []
        case .working: break
        case .list: return pressOnList(key)
        }
        return true
    }

    private func pressOnList(_ key: String) -> Bool {
        let rows = rows, at = rows.firstIndex { $0.id == cursor } ?? 0
        func move(to index: Int) { cursor = rows.isEmpty ? nil : rows[min(max(0, index), rows.count - 1)].id }
        switch key {
        case "q": return false
        case "\u{1B}": if search.isEmpty { return false }; search = ""
        case "\u{1B}[A", "k": move(to: at - 1)
        case "\u{1B}[B", "j": move(to: at + 1)
        case "\u{1B}[5~": move(to: at - height)
        case "\u{1B}[6~": move(to: at + height)
        case "g", "\u{1B}[H": move(to: 0)
        case "G", "\u{1B}[F": move(to: rows.count - 1)
        case " ":
            guard rows.indices.contains(at) else { break }
            let item = rows[at]
            if item.canChoose { if marked.remove(item.id) == nil { marked.insert(item.id) } }
            move(to: at + 1)
        case "a":
            let ready = Set(rows.filter(\.isReady).map(\.id))
            if ready.isSubset(of: marked) { marked.subtract(ready) } else { marked.formUnion(ready) }
        case "\t", "\u{1B}[C": turn(1)
        case "\u{1B}[Z", "\u{1B}[D": turn(-1)
        case "s": sortsByAge.toggle()
        case "/": mode = .search
        case "o": if rows.indices.contains(at), let path = rows[at].path { Task { _ = await Shell.run("open", ["-R", path]) } }
        case "\r", "d": if !marked.isEmpty { mode = .confirm }
        default: break
        }
        return true
    }

    private func turn(_ step: Int) {
        let all: [SpaceKind.Section?] = [nil] + SpaceKind.Section.allCases.filter { $0 != .files }
        section = all[((all.firstIndex(of: section) ?? 0) + step + all.count) % all.count]
        cursor = nil
    }

    private func clean() async {
        mode = .working
        let before = Disk.unused()
        let list = SpaceItem.inOrder(chosen)
        for (index, item) in list.enumerated() {
            notes = ["Limpiando \(index + 1) de \(list.count): \(item.title)"]
            draw()
            let outcome = await SpaceCleaner().clean(item)
            if let problem = outcome.problem { notes.append("\(item.title): \(problem)"); failures.append("\(item.title): \(problem)") } else {
                items[item.id] = nil
                if item.kind == .worktrees, let path = item.path { items = items.filter { $0.value.checkout != path } }
            }
        }
        marked = []
        let gained = max(0, Disk.unused() - before)
        freed += gained
        space = Disk.space()
        notes = ["Se liberaron \(SpaceText.bytes(gained))."] + failures.map { "No se pudo. " + $0 }
        failures = []
        mode = .done
    }

    private var failures: [String] = []

    // MARK: Drawing

    private var screen: (rows: Int, columns: Int) {
        var size = winsize()
        return ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0 && size.ws_row > 0 ? (Int(size.ws_row), Int(size.ws_col)) : (24, 80)
    }

    private var height: Int { max(3, screen.rows - 9) }

    private func write(_ text: String) { FileHandle.standardOutput.write(Data(text.utf8)) }

    private static func style(_ text: String, _ code: String) -> String { "\u{1B}[\(code)m\(text)\u{1B}[0m" }

    nonisolated static func name(_ section: SpaceKind.Section?) -> String {
        switch section { case nil: "Todo"; case .worktrees: "Worktrees"; case .projects: "Proyectos"; case .tools: "Herramientas"; case .mac: "Sistema"; case .apps: "Apps"; case .files: "Archivos" }
    }

    /// Cut or filled to an exact width. Control characters in a name can't move the cursor.
    nonisolated static func fit(_ text: String, _ width: Int, right: Bool = false) -> String {
        let clean = String(text.map { $0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } ? "?" : $0 })
        if clean.count > width { return width < 2 ? String(clean.prefix(width)) : String(clean.prefix(width - 1)) + "…" }
        let space = String(repeating: " ", count: width - clean.count)
        return right ? space + clean : clean + space
    }

    private func draw() {
        let (_, columns) = screen
        let rows = rows, width = max(40, columns)
        let at = rows.firstIndex { $0.id == cursor } ?? 0
        if at < top { top = at }
        if at >= top + height { top = at - height + 1 }
        top = min(top, max(0, rows.count - height))

        var lines: [String] = []
        let spinner = isSearchingDisk ? String(["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"][frame % 10]) + " Buscando  " : ""
        let ready = items.values.filter(\.isReady).freed
        lines.append(Self.style(Self.fit(" Libre \(SpaceText.bytes(space.free)) de \(SpaceText.bytes(space.total))   \(spinner)Listo para limpiar: \(SpaceText.bytes(ready))", width), "1"))
        let tabs: [SpaceKind.Section?] = [nil] + SpaceKind.Section.allCases.filter { $0 != .files }
        lines.append(" " + tabs.map { $0 == section ? Self.style(" \(Self.name($0)) ", "7") : " \(Self.name($0)) " }.joined())
        lines.append("")

        for index in 0 ..< height {
            guard rows.indices.contains(top + index) else {
                lines.append(index == 0 && rows.isEmpty ? (isSearchingDisk ? "  Buscando…" : "  No hay nada aquí.") : "")
                continue
            }
            let item = rows[top + index]
            let box = marked.contains(item.id) ? "[x]" : item.canChoose ? "[ ]" : " - "
            let size = item.size.map { SpaceText.bytes($0.freed) } ?? "…"
            let age = SpaceText.age(item.lastUsed)
            let text = Self.fit(" \(box) \(Self.fit(size, 9, right: true))  \(Self.fit(item.kind.title, 20)) \(Self.fit("\(item.owner)  \(item.title)", max(10, width - 52)))  \(Self.fit(age, 13))", width)
            let color = item.isReady ? "32" : item.canChoose ? "39" : "2"
            lines.append(Self.style(text, top + index == at ? "7;" + color : color))
        }

        let current = rows.indices.contains(at) ? rows[at] : nil
        lines.append("")
        lines.append(" " + Self.fit(current.map { $0.path.map(SpaceText.path) ?? "" } ?? "", width - 2))
        let shared = current?.size?.isShared == true ? "Ocupa \(SpaceText.bytes(current?.size?.used ?? 0)), pero comparte casi todo. " : ""
        lines.append(" " + Self.style(Self.fit((current?.note.map { $0 + ". " } ?? "") + shared + (current?.kind.comesBack ?? ""), width - 2), "2"))
        let total = chosen.freed
        switch mode {
        case .list: lines.append(" " + Self.style(Self.fit("\(marked.count) elegidas, \(SpaceText.bytes(total))", width - 2), "1"))
        case .search: lines.append(" Buscar: \(Self.fit(search + "▏", width - 12))")
        case .confirm:
            let trash = chosen.count(where: \.goesToTrash)
            lines.append(" " + Self.style(Self.fit("¿Borrar \(marked.count) por \(SpaceText.bytes(total))?\(trash > 0 ? " \(trash) van a la Papelera." : "") s = sí, otra tecla = no", width - 2), "1;33"))
        case .working, .done: lines.append(" " + Self.style(Self.fit(notes.joined(separator: "  "), width - 2), "1"))
        }
        lines.append(" " + Self.style(Self.fit("espacio elige · a lo listo · enter borra · / busca · s orden · tab sección · o Finder · q sale", width - 2), "2"))
        write("\u{1B}[?2026h\u{1B}[H" + lines.map { $0 + "\u{1B}[K" }.joined(separator: "\r\n") + "\u{1B}[J\u{1B}[?2026l")
    }
}
