// Session Viewer: a menu bar list of Claude Code sessions.
// plugin/sessions.10s.py --json finds the sessions and their status, type and project; this file groups and shows them.
import AppKit
import Carbon.HIToolbox
import ServiceManagement

let repo = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
let script = repo.appendingPathComponent("plugin/sessions.10s.py").path
let logURL = repo.appendingPathComponent("logs/app.log")
let home = FileManager.default.homeDirectoryForCurrentUser.path
/// Everything in config.json; empty if there is none or it can't be read.
func settingsFile() -> [String: Any] {
    let data = try? Data(contentsOf: repo.appendingPathComponent("config.json"))
    return data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
}
func config(_ key: String) -> [Any] { settingsFile()[key] as? [Any] ?? [] }
/// The full path, or nil if it isn't one.
func fullPath(_ s: String) -> String? {
    let p = s == "~" || s.hasPrefix("~/") ? home + s.dropFirst() : s
    return p.hasPrefix("/") ? p : nil
}
/// The folders to watch: config.json's "claude_folders", else ~/.claude. Same rules as claude_folders() in the script.
let sessionsDirs: [String] = {
    let found = config("claude_folders").compactMap { ($0 as? String).flatMap(fullPath) }
    return (found.isEmpty ? [home + "/.claude"] : found).map { $0 + "/sessions" }
}()

/// A project whose sessions can be reopened by its own script: config.json's "reopen".
struct Project {
    let name, script: String
    var all: [Project] = [] // "Open all" only: the projects it opens, one after the other
    var ready: Bool { !all.isEmpty || FileManager.default.isExecutableFile(atPath: script) }
    var tip: String { !all.isEmpty ? all.map(\.name).joined(separator: ", ") : ready ? script : "Not found: \(script)" }
}
/// Read each time it is shown, so a change to config.json needs no restart. "Open all" comes last.
func projects() -> [Project] {
    let list: [Project] = config("reopen").compactMap {
        guard let p = $0 as? [String: Any], let name = p["name"] as? String, !name.isEmpty,
              let script = (p["script"] as? String).flatMap(fullPath) else { return nil }
        return Project(name: name, script: script)
    }
    let ready = list.filter(\.ready)
    return ready.count > 1 ? list + [Project(name: "Open all", script: "", all: ready)] : list
}

/// For a shell command.
func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

struct ListProblem: Error { let title, text: String }

/// Changes config.json, keeping whatever else is in it. A file that can't be read as settings is left alone.
func changeSettings(_ change: (inout [String: Any]) throws -> Void) throws {
    let file = repo.appendingPathComponent("config.json").resolvingSymlinksInPath()
    var settings: [String: Any] = [:]
    if FileManager.default.fileExists(atPath: file.path) {
        guard let data = try? Data(contentsOf: file),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["reopen"] == nil || json["reopen"] is [Any] else {
            throw ListProblem(title: "The settings file can't be read",
                              text: "Nothing was changed. There is a mistake somewhere in \(file.path).")
        }
        settings = json
    }
    try change(&settings)
    try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        .write(to: file, options: .atomic)
}

func changeReopenList(_ change: (inout [Any]) throws -> Void) throws {
    try changeSettings {
        var list = $0["reopen"] as? [Any] ?? []
        try change(&list)
        $0["reopen"] = list
    }
}

/// The script a project's folder already has for opening its sessions, if it has one.
func openScript(in folder: URL) -> URL? {
    ["scripts/open-sessions.sh", "open-sessions.sh"].map { folder.appendingPathComponent($0) }
        .first { FileManager.default.fileExists(atPath: $0.path) }
}

func sameFile(_ a: URL, _ b: URL) -> Bool { a.resolvingSymlinksInPath() == b.resolvingSymlinksInPath() }

/// Puts a project at the end of the list. Returns the name it got: a number is added if the name is taken.
func addToReopenList(name base: String, script: URL) throws -> String {
    guard FileManager.default.isExecutableFile(atPath: script.path) else {
        throw ListProblem(title: "\(script.lastPathComponent) isn't allowed to run yet",
                          text: "Nothing was added. In Terminal, run this, then add the project again:\n\nchmod +x \(quoted(script.path))")
    }
    let known = projects().filter(\.all.isEmpty)
    if let p = known.first(where: { sameFile(URL(fileURLWithPath: $0.script), script) }) {
        throw ListProblem(title: "\(p.name) is already on the list", text: "It uses the same script.")
    }
    var name = base, n = 2
    while known.contains(where: { $0.name == name }) || name == "Open all" { name = "\(base) \(n)"; n += 1 }
    try changeReopenList { $0.append(["name": name, "script": (script.path as NSString).abbreviatingWithTildeInPath]) }
    return name
}

/// Takes a project off the list, with its auto-clear settings. Its script is not touched.
func removeFromReopenList(_ p: Project) throws {
    try changeReopenList { list in
        guard let i = list.firstIndex(where: {
            guard let e = $0 as? [String: Any], let script = e["script"] as? String else { return false }
            return e["name"] as? String == p.name && fullPath(script) == p.script
        }) else { return }
        list.remove(at: i)
    }
    var auto = AutoSettings.load()
    if auto.rules.removeValue(forKey: AutoSettings.key(of: p)) != nil { try auto.save() }
}
let tickSeconds = 10.0 // catches an opening picker, which changes no session file

struct Row: Decodable {
    let name, tty, cwd, group, detail, type, project: String
    let sid: String // changes when the session is cleared
    let resume: String // what to type after clearing it, or ""; only filled in for "clear"
    let mark: String // a code that stands for the last line; only filled in for "clear"
    let passed, asked: Bool // that line says the loop check passed; a question to the user is still open
    let typeOrder: Int
    let age: Double
    var canClear: Bool { group == "clear" && tty.hasPrefix("ttys") }
}

/// Where a session stands, in menu order. "idle" is not here: it always goes in its own submenu.
let states = [(id: "needs", title: "Needs you", symbol: "questionmark.circle"),
              (id: "clear", title: "Ready to clear", symbol: "archivebox"),
              (id: "finished", title: "Just finished", symbol: "checkmark.circle"),
              (id: "working", title: "Working", symbol: "hourglass")]
/// Keys for the first nine sessions, top to bottom. Digits only: letters type into the search box.
let jumpKeys = "123456789".map(String.init)
// The first choice in each is the default. The ids are what gets saved.
let sortChoices = [(id: "status", title: "Status"), (id: "type", title: "Type"), (id: "project", title: "Project")]
let withinChoices = [(id: "needs", title: "Needs you first"), (id: "name", title: "By name")]
let placeChoices = [(id: "middle", title: "Middle of the screen"), (id: "icon", title: "Under the menu bar icon")]
func setting(_ key: String, _ choices: [(id: String, title: String)]) -> String {
    let saved = UserDefaults.standard.string(forKey: key)
    return choices.first { $0.id == saved }?.id ?? choices[0].id
}

let logQueue = DispatchQueue(label: "log")
/// Saves nothing unless config.json has "log": true. The README lists every kind of line.
func log(_ line: String) {
    guard settingsFile()["log"] as? Bool == true else { return }
    let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", timeZone: .current, calendar: .current))
    logQueue.async {
        let fm = FileManager.default
        try? fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = try? fm.attributesOfItem(atPath: logURL.path)[.size] as? Int, size > 512 * 1024 {
            let old = logURL.appendingPathExtension("old")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: logURL, to: old)
        }
        if !fm.fileExists(atPath: logURL.path) { fm.createFile(atPath: logURL.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: logURL) else { return }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data("\(stamp) \(line)\n".utf8))
        try? h.close()
    }
}

func ms(since t: Date) -> Int { Int(Date().timeIntervalSince(t) * 1000) }

func scan() -> [Row]? {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = ["-I", script, "--json"]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let kill = DispatchWorkItem { p.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: kill)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    kill.cancel()
    return p.terminationStatus == 0 ? try? JSONDecoder().decode([Row].self, from: data) : nil
}

func short(_ s: String, _ n: Int) -> String { s.count <= n ? s : s.prefix(n - 1) + "…" }

func clearTitle(_ r: Row) -> String {
    r.resume.isEmpty ? "Clear \(short(r.name, 40))" : "Clear and resume \(short(r.name, 40)) (\(r.resume))"
}

/// The small grey reminder on a row that Option + its number clears, or nil.
func clearHint(_ r: Row, key: String) -> String? { r.canClear && !key.isEmpty ? "⌥\(key) clear" : nil }

func ago(_ seconds: Double) -> String {
    let m = Int(max(0, seconds) / 60)
    return m < 1 ? "now" : m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h" : "\(m / 1440)d"
}

/// Symbols and counts drawn as one template image, so macOS colours it like the other menu bar icons.
typealias BarPart = (symbol: String, text: String?, label: String)
func barImage(_ parts: [BarPart]) -> NSImage {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
    let height = 18.0, gap = 3.0, between = 8.0
    let drawn = parts.map { p in
        (icon: NSImage(systemSymbolName: p.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage(),
         text: NSAttributedString(string: p.text ?? "", attributes: [.font: font]))
    }
    let widths = drawn.map { $0.icon.size.width + ($0.text.length > 0 ? gap + ceil($0.text.size().width) : 0) }
    let total = widths.reduce(0, +) + between * Double(max(0, parts.count - 1))
    let image = NSImage(size: NSSize(width: ceil(total), height: height), flipped: false) { _ in
        var x = 0.0
        for (d, w) in zip(drawn, widths) {
            let s = d.icon.size
            d.icon.draw(in: NSRect(x: x, y: (height - s.height) / 2, width: s.width, height: s.height))
            // Centre the digits themselves, not the line box around them.
            d.text.draw(at: NSPoint(x: x + s.width + gap, y: (height - font.capHeight) / 2 + font.descender))
            x += w + between
        }
        return true
    }
    image.isTemplate = true
    return image
}

/// True when every word typed starts a word of the name, ignoring capitals and accents: "ga" finds "Shop Gate".
func matches(_ name: String, _ query: String) -> Bool {
    func words(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    let names = words(name)
    return words(query).allSatisfy { typed in names.contains { $0.hasPrefix(typed) } }
}

enum Line {
    case heading(String)
    case session(Row, key: String)
    case project(Project, key: String)
    case clearAll([Row])
}

func clearAllTitle(_ n: Int) -> String { "Clear and resume all (\(n))" }

/// The listed sessions that are ready to clear.
func readyRows(_ lines: [Line]) -> [Row] {
    lines.compactMap { if case .session(let r, _) = $0, r.canClear { return r } else { return nil } }
}

/// What the search window lists. Idle sessions are only counted until something is typed.
/// `reopen` is the projects to offer, which there are only when nothing is open.
func searchLines(_ sections: [(title: String, rows: [Row])], idle: [Row], reopen: [Project], query: String) -> [Line] {
    if !reopen.isEmpty {
        let found = reopen.filter { matches($0.name, query) }
        if found.isEmpty { return [.heading("No project matches")] }
        return [.heading("No Claude sessions open"), .heading("Reopen a project")]
            + found.enumerated().flatMap { n, p -> [Line] in
                let line = Line.project(p, key: n < jumpKeys.count ? jumpKeys[n] : "")
                return p.all.isEmpty || n == 0 ? [line] : [.heading(""), line] // a gap above "Open all"
            }
    }
    let typed = !query.trimmingCharacters(in: .whitespaces).isEmpty
    var lines: [Line] = [], n = 0
    for (title, rows) in sections + (typed ? [("Idle a while", idle)] : []) {
        let found = rows.filter { matches($0.name, query) }
        if found.isEmpty { continue }
        lines.append(.heading("\(title) (\(found.count))"))
        for r in found {
            lines.append(.session(r, key: n < jumpKeys.count ? jumpKeys[n] : ""))
            n += 1
        }
    }
    // Below the last one that is ready: under "Ready to clear" when sorted by status.
    let ready = readyRows(lines)
    if ready.count > 1, let last = lines.lastIndex(where: { if case .session(let r, _) = $0 { return r.canClear } else { return false } }) {
        lines.insert(.clearAll(ready), at: last + 1)
    }
    if !typed, !idle.isEmpty { lines.append(.heading("Idle a while (\(idle.count)): type to find them")) }
    if lines.isEmpty { lines.append(.heading(typed ? "No session matches" : "No Claude sessions open")) }
    return lines
}

/// The list Command + Option + S opens: a search box over the sessions. Letters search, 1 to 9 jump.
/// It takes the keyboard without making this app the active one, so closing it returns to where you were.
final class SearchPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var choose: (Row) -> Void = { _ in }
    var reopen: (Project) -> Void = { _ in }
    var clear: (Row) -> Void = { _ in }
    var clearAll: ([Row]) -> Void = { _ in }
    var autoNote: (Row) -> (text: String, tip: String)? = { _ in nil }
    private var optionFree = false // Option has been up since the window opened, so it isn't left over from the hotkey
    private var optionHeld = false // rows that are ready to clear say what Option + number or a click will do
    private(set) var showing = false
    private(set) var lines: [Line] = []
    private var sections: [(title: String, rows: [Row])] = [], idle: [Row] = [], projects: [Project] = []
    private var scannedAt = Date(), symbols = false, top = 0.0, maxHeight = 0.0
    let field = NSTextField(), table = NSTableView(), usage = UsageLabel()
    private let scroll = NSScrollView()
    private lazy var scrollTop = scroll.topAnchor.constraint(equalTo: contentView!.topAnchor, constant: fieldHeight + 1)
    private let fieldHeight = 52.0, width = 600.0

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false // this app is never the active one
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        setAccessibilityLabel("Session Viewer search")

        let back = NSVisualEffectView()
        back.material = .menu
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 12
        back.layer?.masksToBounds = true
        contentView = back

        field.font = .systemFont(ofSize: 20)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.delegate = self

        table.addTableColumn(NSTableColumn(identifier: .init("session")))
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.refusesFirstResponder = true // typing always goes to the search box
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let line = NSBox()
        line.boxType = .separator
        for v in [field, line, usage, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            back.addSubview(v)
        }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -18),
            field.centerYAnchor.constraint(equalTo: back.topAnchor, constant: fieldHeight / 2),
            line.leadingAnchor.constraint(equalTo: back.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: back.trailingAnchor),
            line.topAnchor.constraint(equalTo: back.topAnchor, constant: fieldHeight),
            scroll.leadingAnchor.constraint(equalTo: back.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: back.trailingAnchor),
            usage.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            usage.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            usage.bottomAnchor.constraint(equalTo: scroll.topAnchor),
            scrollTop,
            scroll.bottomAnchor.constraint(equalTo: back.bottomAnchor),
        ])
    }

    override var canBecomeKey: Bool { true }

    /// Keeps its own copy of the sessions: only typing changes what is listed while it is open.
    /// `drop` is how far below the top of the screen it opens; `left` is where it starts, or nil to centre it.
    func load(_ sections: [(title: String, rows: [Row])], idle: [Row], projects: [Project], scannedAt: Date, symbols: Bool,
              on screen: NSRect, drop: Double, left: Double?) {
        (self.sections, self.idle, self.projects) = (sections, idle, projects)
        (self.scannedAt, self.symbols) = (scannedAt, symbols)
        optionHeld = false
        usage.show(usageLine())
        scrollTop.constant = fieldHeight + 1 + usage.room
        top = screen.maxY - drop
        maxHeight = screen.height - 2 * drop
        let x = min(max(left ?? screen.midX - width / 2, screen.minX + 6), screen.maxX - width - 6)
        setFrame(NSRect(x: x, y: top - 300, width: width, height: 300), display: false)
        field.stringValue = ""
        relist()
    }

    func present() {
        showing = true
        optionFree = !NSEvent.modifierFlags.contains(.option)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
        log("[APP] search=open lines=\(lines.count) key=\(isKeyWindow) age=\(ms(since: scannedAt))ms")
    }

    func dismiss(_ why: String) {
        if !showing { return }
        showing = false // first: closing the window also reports losing the keyboard
        log("[APP] search=close why=\(why) typed=\(field.stringValue.count)")
        orderOut(nil)
    }

    private func relist() {
        lines = searchLines(sections, idle: idle, reopen: projects, query: field.stringValue)
        table.reloadData()
        let content = lines.indices.last.map { table.rect(ofRow: $0).maxY } ?? 0
        let height = min(maxHeight, fieldHeight + usage.room + content + 12)
        setFrame(NSRect(x: frame.minX, y: top - height, width: width, height: height), display: true)
        contentView?.layoutSubtreeIfNeeded()
        select(lines.firstIndex(where: canPick))
        table.scrollRowToVisible(0) // shows the first heading too
    }

    private func canPick(_ l: Line) -> Bool { if case .heading = l { return false } else { return true } }

    private func select(_ i: Int?) {
        guard let i else { return table.deselectAll(nil) }
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    private func pick(_ i: Int, how: String) {
        guard lines.indices.contains(i) else { return }
        switch lines[i] {
        case .heading: return
        case .session(let r, _):
            if !r.tty.hasPrefix("ttys") { return NSSound.beep() } // no Terminal window to go to
            dismiss(how)
            choose(r)
        case .project(let p, _):
            if !p.ready { return NSSound.beep() } // its script is missing
            dismiss(how)
            reopen(p)
        case .clearAll(let rows):
            dismiss(how)
            clearAll(rows)
        }
    }

    /// Option + number: only a session that is ready to clear. On anything else it does nothing.
    private func pickToClear(_ i: Int, held: Bool) {
        guard case .session(let r, _) = lines[i], r.canClear, optionFree, !held else {
            return log("[APP] search=option-number result=ignored option_free=\(optionFree)")
        }
        dismiss("option-number")
        clear(r)
    }

    /// Redraws the rows that are ready to clear, keeping the selection.
    private func showOption(held: Bool) {
        if held == optionHeld { return }
        optionHeld = held
        let ready = lines.indices.filter { if case .session(let r, _) = lines[$0] { return r.canClear } else { return false } }
        table.reloadData(forRowIndexes: IndexSet(ready), columnIndexes: [0])
        log("[APP] search=option held=\(held) ready=\(ready.count)")
    }

    // MARK: Keys and clicks

    override func sendEvent(_ e: NSEvent) {
        let composing = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
        if e.type == .flagsChanged {
            let down = e.modifierFlags.contains(.option)
            if !down { optionFree = true }
            showOption(held: down && optionFree)
        }
        if e.type == .keyDown, !composing, e.modifierFlags.isDisjoint(with: [.command, .control]) {
            let option = e.modifierFlags.contains(.option) // it changes the character typed: 1 becomes ¡
            if option, e.charactersIgnoringModifiers == "0" { // every ready session listed, so a search narrows it
                let ready = readyRows(lines)
                if ready.isEmpty || !optionFree || e.isARepeat {
                    return log("[APP] search=option-zero result=ignored ready=\(ready.count) option_free=\(optionFree)")
                }
                dismiss("option-zero")
                return clearAll(ready)
            }
            if let key = option ? e.charactersIgnoringModifiers : e.characters, jumpKeys.contains(key) {
                let i = lines.firstIndex {
                    switch $0 {
                    case .session(_, key), .project(_, key): return true
                    default: return false
                    }
                }
                if let i { option ? pickToClear(i, held: e.isARepeat) : pick(i, how: "number") }
                return // a number with no session beside it does nothing
            }
        }
        super.sendEvent(e)
    }

    func controlTextDidChange(_: Notification) { relist() }

    func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(moveDown(_:)):
            if let i = lines.indices.first(where: { $0 > table.selectedRow && canPick(lines[$0]) }) { select(i) }
            log("[APP] search=down row=\(table.selectedRow)")
        case #selector(moveUp(_:)):
            if let i = lines.indices.last(where: { $0 < table.selectedRow && canPick(lines[$0]) }) { select(i) }
            log("[APP] search=up row=\(table.selectedRow)")
        case #selector(insertNewline(_:)):
            pick(table.selectedRow, how: "return")
        case #selector(cancelOperation(_:)):
            if field.stringValue.isEmpty { dismiss("escape") } else { field.stringValue = ""; relist() }
        default:
            return false
        }
        return true
    }

    @objc private func clicked() {
        let i = table.clickedRow
        if optionHeld, lines.indices.contains(i), case .session(let r, _) = lines[i], r.canClear { // as its row says
            dismiss("option-click")
            return clear(r)
        }
        pick(i, how: "click")
    }

    override func resignKey() {
        super.resignKey()
        dismiss("away")
    }

    // MARK: Rows

    func numberOfRows(in _: NSTableView) -> Int { lines.count }
    func tableView(_: NSTableView, shouldSelectRow i: Int) -> Bool { canPick(lines[i]) }
    func tableView(_: NSTableView, heightOfRow i: Int) -> CGFloat { canPick(lines[i]) ? 26 : 28 }

    func tableView(_: NSTableView, viewFor _: NSTableColumn?, row i: Int) -> NSView? {
        func text(_ s: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
            let t = NSTextField(labelWithString: s)
            t.font = font
            t.textColor = color
            t.lineBreakMode = .byTruncatingTail
            return t
        }
        func number(_ key: String) -> NSTextField {
            let t = text(key, .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), .secondaryLabelColor)
            t.alignment = .center
            t.widthAnchor.constraint(equalToConstant: key.count > 1 ? 30 : 16).isActive = true
            return t
        }
        var views: [NSView]
        switch lines[i] {
        case .heading(let title):
            views = [text(title, .systemFont(ofSize: 11, weight: .semibold), .secondaryLabelColor)]
        case .session(let r, let key):
            let clears = optionHeld && r.canClear
            let name = text(clears ? clearTitle(r) : r.detail.isEmpty ? r.name : "\(r.name): \(r.detail)", .systemFont(ofSize: 13),
                            r.tty.hasPrefix("ttys") ? .labelColor : .tertiaryLabelColor)
            name.toolTip = r.canClear && !key.isEmpty ? "Option + \(key): \(clearTitle(r))" : r.detail.isEmpty ? r.cwd : r.detail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            name.setContentHuggingPriority(.init(1), for: .horizontal) // below the other labels, so only the name stretches
            let age = text(ago(r.age + Date().timeIntervalSince(scannedAt)), .systemFont(ofSize: 11), .secondaryLabelColor)
            views = [number(key), name, age]
            if !clears, let hint = clearHint(r, key: key) {
                views.insert(text(hint, .systemFont(ofSize: 11), .secondaryLabelColor), at: 2)
            }
            if !clears, let note = autoNote(r) {
                let t = text(note.text, .systemFont(ofSize: 11), .secondaryLabelColor)
                t.toolTip = note.tip
                views.insert(t, at: 2)
            }
            if symbols, let s = states.first(where: { $0.id == r.group }),
               let image = NSImage(systemSymbolName: s.symbol, accessibilityDescription: s.title) {
                let icon = NSImageView(image: image)
                icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
                views.insert(icon, at: 1)
            }
        case .project(let p, let key):
            let name = text(p.name, .systemFont(ofSize: 13), p.ready ? .labelColor : .tertiaryLabelColor)
            name.toolTip = p.tip
            views = [number(key), name]
        case .clearAll(let rows):
            let name = text(clearAllTitle(rows.count), .systemFont(ofSize: 13), .labelColor)
            name.toolTip = rows.map(\.name).joined(separator: ", ")
            views = [number("⌥0"), name]
        }
        let cell = NSTableCellView(), stack = NSStackView(views: views)
        stack.spacing = 8
        stack.distribution = .fill // the name takes the spare room, so what follows it lines up at the right
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem!
    var barLabel = ""
    let menu = NSMenu()
    lazy var search = SearchPanel()
    var rows: [Row] = [], scannedAt = Date(), failed = false
    var isOpen = false, scanning = false, scanAgain = false
    var hotKey: EventHotKeyRef?, stream: FSEventStreamRef?
    var reopening: String?, waiting: [Project] = [] // the project whose script is running, and the ones after it
    var cameFrom: (app: NSRunningApplication, window: Int)? // where the user was before the first; window is Terminal's, or 0
    var reopenFailedOnce = false // a script failed since then
    var clearing = Set<String>() // the ttys of sessions being cleared
    var clearingAll = false
    var phoneWatch: DispatchSourceFileSystemObject?
    let auto = AutoClear()

    func applicationDidFinishLaunching(_: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "session-viewer"
        item.button?.imagePosition = .imageOnly
        showBar([("ellipsis", nil, "Loading sessions")])
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        registerHotKey()
        watchSessions()
        watchPhone()
        let t = Timer(timeInterval: tickSeconds, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        refresh()
    }

    // MARK: Finding sessions

    func refresh() {
        if scanning { scanAgain = true; return }
        scanning = true
        let start = Date()
        DispatchQueue.global(qos: .utility).async {
            let found = scan()
            DispatchQueue.main.async {
                self.scanning = false
                if (found == nil) != self.failed || self.rows.isEmpty {
                    log("[DIAG] name=scan ok=\(found != nil) sessions=\(found?.count ?? 0) (\(ms(since: start))ms)")
                }
                self.failed = found == nil
                if let found { self.rows = found; self.scannedAt = Date() }
                self.autoTick()
                if !self.isOpen { self.showCounts() }
                if self.scanAgain { self.scanAgain = false; self.refresh() }
            }
        }
    }

    func watchSessions() {
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let changed: FSEventStreamCallback = { _, info, _, _, _, _ in
            Unmanaged<App>.fromOpaque(info!).takeUnretainedValue().refresh()
        }
        stream = FSEventStreamCreate(nil, changed, &ctx, sessionsDirs as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        guard let stream else { log("[APP] watch=failed"); return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    // MARK: Showing them

    func group(_ g: String) -> [Row] { rows.filter { $0.group == g } }

    func showCounts() {
        if failed { return showBar([("exclamationmark.triangle", nil, "Couldn't read the sessions")]) }
        let shown: [BarPart] = [("needs", "questionmark.circle", "need you"), ("working", "hourglass", "working"),
                                ("finished", "checkmark.circle", "just finished"), ("clear", "archivebox", "ready to clear")]
            .map { ($0.1, "\(group($0.0).count)", "\(group($0.0).count) \($0.2)") }.filter { $0.text != "0" }
        showBar((shown.isEmpty ? [("moon.zzz", nil, "Nothing going on")] : shown) + usageParts())
    }

    /// The labels are the tooltip and what VoiceOver reads; they also say whether anything changed.
    func showBar(_ parts: [BarPart]) {
        let label = parts.map(\.label).joined(separator: ", ")
        if label == barLabel { return }
        barLabel = label
        item.button?.image = barImage(parts)
        item.button?.toolTip = label
        item.button?.setAccessibilityLabel("Session Viewer: \(label)")
    }

    func rowItem(_ r: Row, key: String) -> NSMenuItem {
        var label = short(r.name, 40)
        if !r.detail.isEmpty { label += ": " + short(r.detail, 60) }
        let i = NSMenuItem(title: "\(label)  · \(ago(r.age + Date().timeIntervalSince(scannedAt)))",
                           action: #selector(jump(_:)), keyEquivalent: key)
        i.keyEquivalentModifierMask = [] // active only while this menu is open
        i.target = self
        i.representedObject = r.tty
        i.toolTip = r.detail.isEmpty ? r.cwd : r.detail
        i.isEnabled = r.tty.hasPrefix("ttys")
        let note = autoNote(r), hints = [note?.text, clearHint(r, key: key)].compactMap { $0 }
        if let note { i.toolTip = [i.toolTip, note.tip].compactMap { $0 }.joined(separator: "\n") }
        if !hints.isEmpty {
            let font = NSFont.menuFont(ofSize: 0)
            let styled = NSMutableAttributedString(string: i.title, attributes: [.font: font])
            styled.append(NSAttributedString(string: "   " + hints.joined(separator: "   "), attributes: [
                .font: NSFont.menuFont(ofSize: font.pointSize - 2), .foregroundColor: NSColor.secondaryLabelColor]))
            i.attributedTitle = styled
        }
        return i
    }

    /// Takes the place of the row above it while Option is held.
    func clearItem(_ r: Row, key: String) -> NSMenuItem {
        let i = NSMenuItem(title: clearTitle(r), action: #selector(clearSession(_:)), keyEquivalent: key)
        i.keyEquivalentModifierMask = .option
        i.isAlternate = true
        i.target = self
        i.representedObject = r
        return i
    }

    func projectItem(_ p: Project, key: String) -> NSMenuItem {
        let i = NSMenuItem(title: p.name, action: #selector(reopenProject(_:)), keyEquivalent: key)
        i.keyEquivalentModifierMask = []
        i.target = self
        i.representedObject = p
        i.toolTip = p.tip
        i.isEnabled = p.ready
        return i
    }

    /// "Add a project", and "Remove a project" when there is one, below the projects.
    func addListItems(_ known: [Project], to target: NSMenu) {
        if !known.isEmpty { target.addItem(.separator()) }
        // Off while a project is reopening: Terminal would cover the dialog, and the dialog would take the script's keyboard.
        let free = reopening == nil
        let add = target.addItem(withTitle: "Add a project", action: nil, keyEquivalent: "")
        add.submenu = addMenu(known)
        add.isEnabled = free
        if known.isEmpty { return }
        let sub = NSMenu()
        sub.autoenablesItems = false
        for p in known where p.all.isEmpty {
            let i = sub.addItem(withTitle: p.name, action: #selector(removeProject(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = p
            i.toolTip = p.tip
        }
        let remove = target.addItem(withTitle: "Remove a project", action: nil, keyEquivalent: "")
        remove.submenu = sub
        remove.isEnabled = free
    }

    /// The projects with a session open that aren't on the list yet. Only these can be added: with no
    /// folder picker, a wrong folder can't be picked.
    func addMenu(_ known: [Project]) -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        var seen = Set<String>()
        for r in rows.sorted(by: { $0.project.localizedStandardCompare($1.project) == .orderedAscending })
        where !r.cwd.isEmpty && seen.insert(r.cwd).inserted {
            let script = openScript(in: URL(fileURLWithPath: r.cwd))
            if let script, known.contains(where: { $0.all.isEmpty && sameFile(URL(fileURLWithPath: $0.script), script) }) { continue }
            let i = sub.addItem(withTitle: script == nil ? "\(r.project): no script to open it" : r.project,
                                action: #selector(addProject(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = r
            i.isEnabled = script != nil
            i.toolTip = script?.path ?? "Looked for scripts/open-sessions.sh and open-sessions.sh in \(r.cwd)"
        }
        if sub.items.isEmpty {
            let why = rows.isEmpty ? "Open its sessions first, then add it here" : "Every open project is on the list"
            sub.addItem(withTitle: why, action: nil, keyEquivalent: "").isEnabled = false
        }
        return sub
    }

    /// The headings and their sessions, without the idle ones.
    func sections() -> [(title: String, rows: [Row])] {
        let sortBy = setting("sortBy", sortChoices)
        if sortBy == "status" {
            return states.map { ($0.title, group($0.id)) }.filter { !$0.1.isEmpty }
        }
        let byName = setting("sortWithin", withinChoices) == "name"
        let rank = Dictionary(uniqueKeysWithValues: states.enumerated().map { ($1.id, $0) })
        func before(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        let shown = rows.filter { rank[$0.group] != nil }
        return Dictionary(grouping: shown) { sortBy == "type" ? $0.type : $0.project }
            .sorted { a, b in
                let x = sortBy == "type" ? a.value[0].typeOrder : 0, y = sortBy == "type" ? b.value[0].typeOrder : 0
                return x != y ? x < y : before(a.key, b.key)
            }
            .map { title, rows in
                (title, rows.sorted { a, b in
                    if byName { return a.name != b.name ? before(a.name, b.name) : a.tty < b.tty }
                    return rank[a.group]! != rank[b.group]! ? rank[a.group]! < rank[b.group]! : a.age < b.age
                })
            }
    }

    /// Lists the choices for one setting, with a tick beside the current one.
    func addChoices(_ key: String, _ choices: [(id: String, title: String)], to sub: NSMenu) {
        sub.autoenablesItems = false
        let now = setting(key, choices)
        for c in choices {
            let i = sub.addItem(withTitle: c.title, action: #selector(changeSetting), keyEquivalent: "")
            i.target = self
            i.representedObject = [key, c.id]
            i.state = c.id == now ? .on : .off
        }
    }

    func addSettingMenus() {
        let sort = NSMenu(), place = NSMenu()
        addChoices("sortBy", sortChoices, to: sort)
        let sortBy = setting("sortBy", sortChoices)
        if sortBy != "status" { // status groups are already in order: newest first
            sort.addItem(.sectionHeader(title: "Within each \(sortBy)"))
            addChoices("sortWithin", withinChoices, to: sort)
        }
        let title = sortChoices.first { $0.id == sortBy }!.title
        menu.addItem(withTitle: "Sort by: \(title)", action: nil, keyEquivalent: "").submenu = sort
        addChoices("searchPlace", placeChoices, to: place)
        menu.addItem(withTitle: "Search opens", action: nil, keyEquivalent: "").submenu = place
        addUsageMenu()
    }

    func fill() {
        menu.removeAllItems()
        if let i = usageItem() { menu.addItem(i) }
        if failed {
            menu.addItem(withTitle: "Couldn't read the sessions", action: nil, keyEquivalent: "").isEnabled = false
        }
        var n = 0
        let byStatus = setting("sortBy", sortChoices) == "status"
        var ready: [Row] = [], afterReady = 0
        for (title, rows) in sections() {
            menu.addItem(.sectionHeader(title: "\(title) (\(rows.count))"))
            for r in rows {
                n += 1
                let key = n <= jumpKeys.count ? jumpKeys[n - 1] : ""
                for i in [rowItem(r, key: key)] + (r.canClear ? [clearItem(r, key: key)] : []) {
                    if !byStatus, let s = states.first(where: { $0.id == r.group }) { // the heading no longer says it
                        i.image = NSImage(systemSymbolName: s.symbol, accessibilityDescription: s.title)
                    }
                    menu.addItem(i)
                }
                if r.canClear { ready.append(r); afterReady = menu.items.count }
            }
        }
        if !ready.isEmpty {
            let i = NSMenuItem(title: clearAllTitle(ready.count), action: #selector(clearAllSessions(_:)), keyEquivalent: "0")
            i.keyEquivalentModifierMask = .option
            i.target = self
            i.representedObject = ready
            i.toolTip = ready.map(\.name).joined(separator: ", ")
            i.isHidden = ready.count == 1 // the key still works
            i.allowsKeyEquivalentWhenHidden = true
            menu.insertItem(i, at: afterReady)
        }
        let idle = group("idle")
        if !idle.isEmpty {
            menu.addItem(.separator())
            let sub = NSMenu()
            sub.autoenablesItems = false
            idle.forEach { sub.addItem(rowItem($0, key: "")) }
            menu.addItem(withTitle: "Idle a while (\(idle.count))", action: nil, keyEquivalent: "").submenu = sub
        }
        if rows.isEmpty, !failed {
            menu.addItem(withTitle: "No Claude sessions open", action: nil, keyEquivalent: "").isEnabled = false
        }
        let known = projects()
        if rows.isEmpty, !failed {
            menu.addItem(.sectionHeader(title: "Reopen a project"))
            for (k, p) in known.enumerated() {
                if !p.all.isEmpty { menu.addItem(.separator()) }
                menu.addItem(projectItem(p, key: k < jumpKeys.count ? jumpKeys[k] : ""))
            }
            addListItems(known, to: menu)
        } else {
            menu.addItem(.separator())
            let sub = NSMenu()
            sub.autoenablesItems = false
            for p in known {
                if !p.all.isEmpty { sub.addItem(.separator()) }
                sub.addItem(projectItem(p, key: ""))
            }
            addListItems(known, to: sub)
            menu.addItem(withTitle: "Reopen a project", action: nil, keyEquivalent: "").submenu = sub
        }
        menu.addItem(.separator())
        menu.addItem(autoMenuItem())
        addSettingMenus()
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Restart Session Viewer", action: #selector(restart), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Session Viewer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApp
    }

    func menuNeedsUpdate(_: NSMenu) { if !isOpen { fill() } }
    func menuWillOpen(_: NSMenu) {
        search.dismiss("menu")
        isOpen = true // rows stay exactly as shown until the menu closes
        log("[APP] menu=open rows=\(rows.count) age=\(ms(since: scannedAt))ms")
    }
    func menuDidClose(_: NSMenu) {
        isOpen = false
        log("[APP] menu=close")
        showCounts()
        refresh()
    }

    // MARK: Actions

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, info in
            let app = Unmanaged<App>.fromOpaque(info!).takeUnretainedValue()
            DispatchQueue.main.async { app.hotKeyPressed() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let rc = RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(cmdKey | optionKey),
                                     EventHotKeyID(signature: 0x5353_5657, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        log("[APP] launch hotkey=cmd+opt+s registered=\(rc == noErr) rc=\(rc)")
    }

    func hotKeyPressed() {
        log("[APP] hotkey=pressed menu=\(isOpen) search=\(search.showing)")
        if dialogIsUp() { return } // the search window couldn't be used under it
        if isOpen { menu.cancelTracking(); return }
        if search.showing { search.dismiss("hotkey"); return }
        openSearch()
    }

    func openSearch() {
        var screen = NSScreen.main ?? NSScreen.screens[0], left: Double?
        let underIcon = setting("searchPlace", placeChoices) == "icon"
        // If a crowded menu bar has hidden the icon, it opens at the top centre instead.
        if underIcon, let icon = item.button?.window, icon.occlusionState.contains(.visible) {
            screen = icon.screen ?? screen
            left = icon.frame.minX
        }
        let area = screen.visibleFrame
        search.choose = { [weak self] r in self?.jump(to: r.tty) }
        search.field.placeholderString = failed ? "Couldn't read the sessions" : "Type to search, or press a number"
        search.reopen = { [weak self] p in self?.reopen(p) }
        search.clear = { [weak self] r in self?.clearOne(r) }
        search.clearAll = { [weak self] rows in self?.clearAll(rows) }
        search.autoNote = { [weak self] r in self?.autoNote(r) }
        search.load(sections(), idle: group("idle"), projects: rows.isEmpty && !failed ? projects() : [], scannedAt: scannedAt,
                    symbols: setting("sortBy", sortChoices) != "status",
                    on: area, drop: underIcon ? 6 : area.height * 0.12, left: left)
        log("[APP] search place=\(underIcon ? "icon" : "middle") icon_found=\(left != nil) frame=\(NSStringFromRect(search.frame))")
        search.present()
    }

    @objc func jump(_ sender: NSMenuItem) {
        if let tty = sender.representedObject as? String { jump(to: tty) }
    }

    func jump(to tty: String) {
        guard tty.range(of: "^ttys[0-9]+$", options: .regularExpression) != nil else { return }
        let start = Date()
        let source = """
        tell application "Terminal"
          repeat with w in windows
            try
              repeat with t in tabs of w
                if tty of t is "/dev/\(tty)" then
                  if miniaturized of w then set miniaturized of w to false
                  set selected of t to true
                  set index of w to 1
                  activate
                  return "ok"
                end if
              end repeat
            end try
          end repeat
        end tell
        return "not-found"
        """
        var err: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue
        log("[APP] jump tty=\(tty) result=\(result ?? "error") code=\(err?[NSAppleScript.errorNumber] ?? 0) (\(ms(since: start))ms)")
        if err != nil { NSSound.beep() }
    }

    @objc func clearSession(_ sender: NSMenuItem) {
        if let r = sender.representedObject as? Row { clearOne(r) }
    }

    @objc func clearAllSessions(_ sender: NSMenuItem) {
        if let rows = sender.representedObject as? [Row] { clearAll(rows) }
    }

    func clearOne(_ r: Row) {
        clearAndResume(r) {
            switch $0 {
            case .problem(let title, let text), .notReady(let title, let text): self.tellLater(title, text)
            default: break
            }
        }
    }

    /// One after the other, going on past any that fail; then one message about those.
    /// With `report`, the outcome is handed to it as well, whether or not anything failed.
    func clearAll(_ rows: [Row], report: ((String) -> Void)? = nil) {
        if clearingAll {
            report?("Already clearing all. Nothing more was started.")
            return log("[APP] clear-all result=already-running")
        }
        clearingAll = true
        let start = Date()
        var left = rows, cleared = 0, skipped = 0, problems: [(title: String, text: String)] = []
        log("[APP] clear-all sessions=\(rows.count)")
        func next() {
            if !left.isEmpty {
                return clearAndResume(left.removeFirst()) {
                    switch $0 {
                    case .resumed, .cleared: cleared += 1
                    case .inProgress, .alreadyCleared: skipped += 1
                    case .problem(let title, let text), .notReady(let title, let text): problems.append((title, text))
                    }
                    next()
                }
            }
            clearingAll = false
            log("[APP] clear-all result=done failed=\(problems.count) (\(ms(since: start))ms)")
            let title = "\(problems.count) of \(rows.count) had a problem"
            let lines = problems.map { "\($0.title). \($0.text)" }
            if let report {
                var answer = problems.isEmpty ? ["Cleared \(cleared) session\(cleared == 1 ? "" : "s")"] : [title] + lines
                if skipped > 0 { answer.append("Skipped \(skipped): already being cleared, or cleared by someone else") }
                report(answer.joined(separator: "\n"))
            }
            if problems.isEmpty { return }
            tellLater(title, lines.joined(separator: "\n\n"))
        }
        next()
    }

    /// Not on the main queue, which would stand still while the dialog is up; and not over an open menu.
    func tellLater(_ title: String, _ text: String) {
        RunLoop.main.perform(inModes: [.default]) { self.inFront { self.tell(title, text) } }
    }

    /// What one clear-and-resume did.
    enum ClearOutcome {
        case resumed, cleared // by this run
        case inProgress, alreadyCleared // left alone
        case notReady(title: String, text: String) // left alone too: it has gone on since it was listed
        case problem(title: String, text: String)
    }

    /// Clears a session where it is, without bringing its window forward, then types its resume command.
    /// Looks again right before typing, and goes on to the resume command only once the session has been cleared.
    /// `done` is called on the main queue, with what it did.
    /// `still` is asked right before typing, whether the session may be cleared as it is now.
    func clearAndResume(_ r: Row, still: @escaping (Row) -> Bool = { $0.canClear }, done: @escaping (ClearOutcome) -> Void) {
        guard r.canClear, clearing.insert(r.tty).inserted else { return done(.inProgress) } // already being cleared
        let start = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            var resume = r.resume
            func now() -> Row? {
                let here = scan()?.filter { $0.tty == r.tty } ?? []
                return here.count == 1 ? here[0] : nil
            }
            func wait(_ seconds: Double, until test: (Row) -> Bool) -> Bool {
                let end = Date().addingTimeInterval(seconds)
                repeat {
                    if let row = now(), test(row) { return true }
                    Thread.sleep(forTimeInterval: 0.1)
                } while Date() < end
                return false
            }
            func type(_ first: Int, _ text: String) -> Bool { DispatchQueue.main.sync { self.type(first, text, into: r.tty) } }
            func finish(_ result: String, _ outcome: ClearOutcome) {
                log("[APP] clear tty=\(r.tty) resume=\(resume.isEmpty ? "none" : resume) result=\(result) (\(ms(since: start))ms)")
                DispatchQueue.main.async { self.clearing.remove(r.tty); self.refresh(); done(outcome) }
            }

            let found = now()
            if let found, found.sid != r.sid { return finish("already-cleared", .alreadyCleared) } // by hand, or while "clear all" was running
            guard let before = found, still(before) else {
                return finish("not-ready", .notReady(title: "\(r.name) wasn't cleared", text: "It is no longer ready to clear. Nothing was typed into it."))
            }
            resume = before.resume // the list may have been open for a while
            // Control + C empties the box whatever is in it. Control + U takes one line only, and the rest of a longer
            // draft would be sent with "/clear" at the end (measured 2026-12-27, Claude Code 2.1.356).
            guard type(3, "/clear") else {
                return finish("no-tab", .problem(title: "\(r.name) wasn't cleared", text: "Session Viewer couldn't type into its Terminal tab."))
            }
            guard wait(6, until: { $0.sid != r.sid }) else {
                return finish("not-cleared", .problem(title: "\(r.name) may not be cleared",
                                                      text: "/clear was typed into it, but it hasn't started afresh. Have a look at its window."))
            }
            let cleared = ms(since: start)
            if resume.isEmpty { return finish("cleared", .cleared) }
            // Start-up hooks also show as working. Also stops here if the session has gone: the tab may be a shell by now.
            guard wait(15, until: { $0.sid != r.sid && !["working", "needs"].contains($0.group) }) else {
                return finish("not-settled cleared=\(cleared)ms", .problem(title: "\(r.name) was cleared, but not resumed",
                                                                           text: "It wasn't ready for \(resume), so that wasn't typed. Have a look at its window."))
            }
            // Control + U here, not Control + C: twice in a row would quit Claude Code. A command may open a picker ("needs").
            guard type(21, resume), wait(6, until: { ["working", "needs"].contains($0.group) }) else {
                return finish("not-resumed cleared=\(cleared)ms", .problem(title: "\(r.name) was cleared, but may not have resumed",
                                                                           text: "\(resume) doesn't seem to have started. Have a look at its window."))
            }
            finish("resumed cleared=\(cleared)ms", .resumed)
        }
    }

    /// Types a control character, the text and Return into a Terminal tab, wherever its window is.
    func type(_ first: Int, _ text: String, into tty: String) -> Bool {
        guard tty.range(of: "^ttys[0-9]+$", options: .regularExpression) != nil,
              text.range(of: "^/[A-Za-z0-9_:./ -]+$", options: .regularExpression) != nil else { return false }
        let start = Date()
        // The Return is part of the text: Claude Code ignores a plain line feed, and what "do script" adds isn't documented.
        let source = """
        tell application "Terminal"
          repeat with w in windows
            try
              repeat with t in tabs of w
                if tty of t is "/dev/\(tty)" then
                  do script ((character id \(first)) & "\(text)" & (character id 13)) in t
                  return "ok"
                end if
              end repeat
            end try
          end repeat
        end tell
        return "not-found"
        """
        var err: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue
        log("[APP] type tty=\(tty) text=\(text) result=\(result ?? "error") code=\(err?[NSAppleScript.errorNumber] ?? 0) (\(ms(since: start))ms)")
        return result == "ok"
    }

    // MARK: Requests from the phone

    /// plugin/phone.py leaves a request in .state; this app does the clearing and leaves the answer there.
    func watchPhone() {
        phoneWatch?.cancel()
        phoneWatch = nil
        let state = repo.appendingPathComponent(".state")
        try? FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        let folder = open(state.path, O_EVTONLY)
        guard folder >= 0 else { return log("[PHONE] watch=failed") }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: [.write, .delete, .rename],
                                                               queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            if source.data.isDisjoint(with: [.delete, .rename]) { return self.takePhoneRequest() }
            log("[PHONE] watch=lost")
            self.watchPhone() // the watch stays with the old folder: make it again and watch that
        }
        source.setCancelHandler { close(folder) }
        source.resume()
        phoneWatch = source
        takePhoneRequest()
    }

    func takePhoneRequest() {
        let state = repo.appendingPathComponent(".state")
        let file = state.appendingPathComponent("phone.request")
        guard let data = try? Data(contentsOf: file),
              let written = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date,
              (try? FileManager.default.removeItem(at: file)) != nil else { return } // gone: the phone gave up on it
        // Left from while the app was closed: it must not clear anything later.
        if Date().timeIntervalSince(written) > 10 { return log("[PHONE] result=stale") }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
              let id = json["id"], let what = json["what"] else { return log("[PHONE] result=unreadable") }
        let start = Date(), kind = what == "all" ? "all" : "one"
        func answer(_ outcome: String, _ text: String) {
            log("[PHONE] request=\(kind) result=\(outcome) (\(ms(since: start))ms)")
            do {
                try JSONSerialization.data(withJSONObject: ["id": id, "text": text])
                    .write(to: state.appendingPathComponent("phone.result"), options: .atomic)
            } catch { log("[PHONE] request=\(kind) result=not-answered") }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let found = scan()
            DispatchQueue.main.async {
                guard let found else { return answer("scan-failed", "Couldn't read the sessions. Nothing was cleared.") }
                if what == "all" {
                    let ready = found.filter(\.canClear)
                    if ready.isEmpty { return answer("nothing-ready", "Nothing is ready to clear") }
                    let busy = self.clearingAll
                    return self.clearAll(ready) { text in
                        answer(busy ? "already-running" : "done sessions=\(ready.count)", text)
                    }
                }
                guard let r = found.first(where: { $0.sid == what && $0.canClear }) else {
                    return answer("not-ready", "That session is no longer ready to clear. Nothing was typed into it.")
                }
                self.clearAndResume(r) { outcome in
                    switch outcome {
                    case .resumed: answer("cleared", "Cleared and resumed \(r.name)")
                    case .cleared: answer("cleared", "Cleared \(r.name)")
                    case .inProgress: answer("already-clearing", "\(r.name) is already being cleared")
                    case .alreadyCleared: answer("already-cleared", "\(r.name) had already been cleared")
                    case .problem(let title, let text), .notReady(let title, let text):
                        answer("problem", "\(title). \(text)")
                        self.tellLater(title, text) // the phone may have stopped waiting
                    }
                }
            }
        }
    }

    @objc func reopenProject(_ sender: NSMenuItem) {
        if let p = sender.representedObject as? Project, !dialogIsUp() { reopen(p) }
    }

    /// Runs the project's script in a Terminal window of its own, one project at a time; others wait
    /// their turn. The window is closed when the script succeeds; if it fails, it stays open with the reason on it.
    func reopen(_ p: Project) {
        if !p.all.isEmpty {
            log("[APP] reopen all=\(p.all.count)")
            return p.all.forEach(reopen) // the first starts, the rest queue behind it
        }
        if let busy = reopening { // two scripts at once would fight over which window is in front
            if busy != p.name, !waiting.contains(where: { $0.name == p.name }) { waiting.append(p) }
            return log("[APP] reopen project=\(p.name) result=queued behind=\(busy) waiting=\(waiting.count)")
        }
        let start = Date(), state = repo.appendingPathComponent(".state")
        let result = state.appendingPathComponent("reopen.result"), ttyFile = state.appendingPathComponent("reopen.tty")
        let launcher = state.appendingPathComponent("reopen.command")
        let command = [repo.appendingPathComponent("plugin/reopen.sh").path, p.script, result.path, ttyFile.path]
            .map(quoted).joined(separator: " ")
        do {
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
            for old in [result, ttyFile] { try? FileManager.default.removeItem(at: old) }
            try "#!/bin/zsh\nexec \(command)\n".write(to: launcher, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
        } catch { return reopenFailed(p, "\(error)") }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            return reopenFailed(p, "no Terminal")
        }
        reopening = p.name
        if cameFrom == nil, let front = NSWorkspace.shared.frontmostApplication {
            cameFrom = (front, front.bundleIdentifier == "com.apple.Terminal" ? terminalFrontWindow() : 0)
        }
        // Opened as a file, not sent with "do script": macOS charges a "do script" window to this app, which
        // may not click Terminal's menu, so the project's script could not make tabs (seen 2026-12-27).
        NSWorkspace.shared.open([launcher], withApplicationAt: terminal, configuration: .init()) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error { return self.reopenFailed(p, "\(error)") }
                log("[APP] reopen project=\(p.name) result=started (\(ms(since: start))ms)")
                self.watchReopen(p, start: start, result: result, ttyFile: ttyFile)
            }
        }
    }

    /// One thing at a time: brings back a dialog that is still waiting for an answer.
    func dialogIsUp() -> Bool {
        guard let dialog = NSApp.modalWindow else { return false }
        NSApp.activate(ignoringOtherApps: true)
        dialog.makeKeyAndOrderFront(nil)
        return true
    }

    /// Shows a dialog in front of everything, then gives the keyboard back to the app that had it.
    func inFront(_ dialog: () -> Void) {
        if dialogIsUp() { return }
        let before = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        dialog()
        before?.activate()
    }

    func tell(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    @objc func addProject(_ sender: NSMenuItem) {
        guard let r = sender.representedObject as? Row, let script = openScript(in: URL(fileURLWithPath: r.cwd)),
              !dialogIsUp() else { return }
        do {
            let name = try addToReopenList(name: r.project, script: script)
            log("[APP] project-add name=\(name) result=ok")
        } catch { inFront { listFailed("project-add", error) } }
    }

    @objc func removeProject(_ sender: NSMenuItem) {
        guard let p = sender.representedObject as? Project else { return }
        inFront {
            let a = NSAlert()
            a.messageText = "Remove \(p.name) from the list?"
            a.informativeText = "Its script and its sessions stay as they are."
            a.addButton(withTitle: "Remove")
            a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return log("[APP] project-remove result=cancelled") }
            do {
                try removeFromReopenList(p)
                log("[APP] project-remove name=\(p.name) result=ok")
            } catch { listFailed("project-remove", error) }
        }
    }

    func listFailed(_ what: String, _ error: Error) {
        let problem = error as? ListProblem ?? ListProblem(title: "The list couldn't be saved", text: error.localizedDescription)
        log("[APP] \(what) result=failed error=\(problem.title)")
        tell(problem.title, problem.text)
    }

    func reopenFailed(_ p: Project, _ why: String) {
        log("[APP] reopen project=\(p.name) result=failed error=\(why)")
        reopening = nil
        waiting = []
        cameFrom = nil
        reopenFailedOnce = false
        NSSound.beep()
    }

    func terminalFrontWindow() -> Int {
        var err: NSDictionary?
        let source = "tell application \"Terminal\" to return id of front window"
        return Int(NSAppleScript(source: source)?.executeAndReturnError(&err).int32Value ?? 0)
    }

    /// After the last project: back to where the user was typing, unless they
    /// have gone to another app meanwhile, or a script failed and its window is there to be read.
    func goBack(failed: Bool) {
        guard let (app, window) = cameFrom else { return }
        cameFrom = nil
        reopenFailedOnce = false
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        if failed || front != "com.apple.Terminal" { return log("[APP] go-back skipped failed=\(failed) front=\(front)") }
        if window > 0 {
            let source = """
            tell application "Terminal"
              if not (exists window id \(window)) then return "gone"
              set index of window id \(window) to 1
              activate
            end tell
            return "ok"
            """
            var err: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue
            return log("[APP] go-back window=\(window) result=\(result ?? "error") front=\(terminalFrontWindow())")
        }
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            log("[APP] go-back app=\(app.bundleIdentifier ?? "?") front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")
        }
    }

    /// Waits for the script's exit code, then closes its window and starts the next project.
    func watchReopen(_ p: Project, start: Date, result: URL, ttyFile: URL) {
        func read(_ f: URL) -> String {
            ((try? String(contentsOf: f, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var window: Int? // found while the script holds its tty: afterwards macOS may give that tty to another tab
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] t in
            if window == nil { window = self?.terminalWindow(tty: read(ttyFile)) }
            let code = read(result)
            if code.isEmpty, -start.timeIntervalSinceNow < 180 { return }
            t.invalidate()
            log("[APP] reopen project=\(p.name) exit=\(code.isEmpty ? "timeout" : code) window=\(window ?? 0) (\(ms(since: start))ms)")
            if code != "0" { self?.reopenFailedOnce = true }
            if let self, self.waiting.isEmpty { self.goBack(failed: self.reopenFailedOnce) }
            // On success reopen.sh ends 2 s after writing its code, a moment to read "already open".
            DispatchQueue.main.asyncAfter(deadline: .now() + (code == "0" ? 3 : 0)) {
                guard let self else { return }
                if code == "0", let window { self.closeWindow(window) }
                self.reopening = nil
                if !self.waiting.isEmpty { self.reopen(self.waiting.removeFirst()) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
    }

    func terminalWindow(tty: String) -> Int? {
        guard tty.range(of: "^/dev/ttys[0-9]+$", options: .regularExpression) != nil else { return nil }
        let source = """
        tell application "Terminal"
          repeat with w in windows
            try
              if (count of tabs of w) is 1 and tty of tab 1 of w is "\(tty)" then return id of w
            end try
          end repeat
        end tell
        return 0
        """
        var err: NSDictionary?
        let id = Int(NSAppleScript(source: source)?.executeAndReturnError(&err).int32Value ?? 0)
        return id > 0 ? id : nil
    }

    func closeWindow(_ id: Int) {
        let source = """
        tell application "Terminal"
          if not (exists window id \(id)) then return "already-closed"
          if busy of tab 1 of window id \(id) then return "busy"
          close window id \(id)
        end tell
        return "ok"
        """
        var err: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue
        log("[APP] reopen-window close=\(result ?? "error") code=\(err?[NSAppleScript.errorNumber] ?? 0)")
    }

    /// Choosing closes the menu; the next opening uses the new setting.
    @objc func changeSetting(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? [String], choice.count == 2 else { return }
        UserDefaults.standard.set(choice[1], forKey: choice[0])
        log("[APP] setting \(choice[0])=\(choice[1])")
        showCounts()
    }

    /// Quits and opens again, to run a new build. A second copy quits itself at launch, so a small shell
    /// waits for this one to be gone before opening it.
    @objc func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$1\"",
                       String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do { try p.run() } catch {
            log("[APP] restart=failed error=\(error.localizedDescription)")
            return NSSound.beep()
        }
        log("[APP] restart")
        NSApp.terminate(nil)
    }

    @objc func toggleLogin() {
        let s = SMAppService.mainApp
        do {
            if s.status == .enabled { try s.unregister() } else { try s.register() }
            log("[APP] login=\(s.status == .enabled)")
        } catch {
            log("[APP] login=error \(error.localizedDescription)")
            NSSound.beep()
        }
    }
}

let app = App()
// "--add <folder>" and "--remove <name>" change the reopen list as the menu does, without dialogs. For checks.
if let i = CommandLine.arguments.firstIndex(where: { ["--add", "--remove"].contains($0) }), i + 1 < CommandLine.arguments.count {
    let value = CommandLine.arguments[i + 1]
    do {
        if CommandLine.arguments[i] == "--add" {
            let folder = URL(fileURLWithPath: value).standardizedFileURL
            guard let script = openScript(in: folder) else { print("no script in \(folder.path)"); exit(1) }
            print("added:", try addToReopenList(name: folder.lastPathComponent, script: script))
        } else {
            guard let p = projects().first(where: { $0.name == value && $0.all.isEmpty }) else { print("not on the list"); exit(1) }
            try removeFromReopenList(p)
            print("removed:", p.name)
        }
        exit(0)
    } catch {
        print("failed:", (error as? ListProblem).map { "\($0.title). \($0.text)" } ?? "\(error)")
        exit(1)
    }
}
// Prints the menu, or with --search the search window's list ("--search ga"), without showing anything. To try an order without saving it: -sortBy type -sortWithin name --dump
// --none shows it as it is with no sessions open.
if CommandLine.arguments.contains("--dump") {
    app.rows = CommandLine.arguments.contains("--none") ? [] : scan() ?? []
    if let i = CommandLine.arguments.firstIndex(of: "--search") {
        let query = CommandLine.arguments.dropFirst(i + 1).first ?? ""
        for line in searchLines(app.sections(), idle: app.group("idle"), reopen: app.rows.isEmpty ? projects() : [], query: query) {
            switch line {
            case .heading(let title): print("-", title)
            case .session(let r, let key): print(key.isEmpty ? "-" : key, r.name + (clearHint(r, key: key).map { " \($0)" } ?? ""))
            case .project(let p, let key): print(key.isEmpty ? "-" : key, p.name + (p.ready ? "" : " (not found)"))
            case .clearAll(let rows): print("⌥0", clearAllTitle(rows.count))
            }
        }
        exit(0)
    }
    app.fill()
    func printReopen(_ items: [NSMenuItem], _ indent: String) {
        for i in items {
            if !indent.isEmpty { print(indent, i.title + (i.isEnabled || i.isSeparatorItem ? "" : " (greyed out)")) }
            if i.title.hasSuffix(" a project"), let sub = i.submenu { printReopen(sub.items, indent + "    ") }
        }
    }
    for i in app.menu.items {
        let state = i.image?.accessibilityDescription.map { "[\($0)] " } ?? ""
        if i.isHidden { continue }
        print((i.keyEquivalentModifierMask == .option ? "⌥" : "") + (i.keyEquivalent.isEmpty ? "-" : i.keyEquivalent), state + i.title)
        if i.title.hasSuffix(" a project"), let sub = i.submenu { printReopen(sub.items, "    ") }
    }
    exit(0)
}
// "--auto-picture <file.png>" draws the auto-clear window into a file, without showing it.
if let i = CommandLine.arguments.firstIndex(of: "--auto-picture"), i + 1 < CommandLine.arguments.count {
    app.rows = scan() ?? []
    do { try app.auto.window.picture(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) } catch { print("failed: \(error)"); exit(1) }
    exit(0)
}
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = app
NSApplication.shared.run()
