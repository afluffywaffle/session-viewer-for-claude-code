// Session Viewer: a menu bar list of Claude Code sessions.
// plugin/sessions.10s.py --json finds the sessions and their status, type and project; this file groups and shows them.
import AppKit
import Carbon.HIToolbox
import ServiceManagement

let repo = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
let script = repo.appendingPathComponent("plugin/sessions.10s.py").path
let logURL = repo.appendingPathComponent("logs/app.log")
/// The folders to watch: config.json's "claude_folders", else ~/.claude. Same rules as claude_folders() in the script.
let sessionsDirs: [String] = {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let data = try? Data(contentsOf: repo.appendingPathComponent("config.json"))
    let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    let found = (json?["claude_folders"] as? [Any] ?? []).compactMap { $0 as? String }
        .map { $0 == "~" || $0.hasPrefix("~/") ? home + $0.dropFirst() : $0 }
        .filter { $0.hasPrefix("/") }
    return (found.isEmpty ? [home + "/.claude"] : found).map { $0 + "/sessions" }
}()
let tickSeconds = 10.0 // catches an opening picker, which changes no session file

struct Row: Decodable {
    let name, tty, cwd, group, detail, type, project: String
    let typeOrder: Int
    let age: Double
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
func log(_ line: String) {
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

func ago(_ seconds: Double) -> String {
    let m = Int(max(0, seconds) / 60)
    return m < 1 ? "now" : m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h" : "\(m / 1440)d"
}

/// Symbols and counts drawn as one template image, so macOS colours it like the other menu bar icons.
func barImage(_ parts: [(symbol: String, count: Int?)]) -> NSImage {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
    let height = 18.0, gap = 3.0, between = 8.0
    let drawn = parts.map { p in
        (icon: NSImage(systemSymbolName: p.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage(),
         text: NSAttributedString(string: p.count.map(String.init) ?? "", attributes: [.font: font]))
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
}

/// What the search window lists. Idle sessions are only counted until something is typed.
func searchLines(_ sections: [(title: String, rows: [Row])], idle: [Row], query: String) -> [Line] {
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
    if !typed, !idle.isEmpty { lines.append(.heading("Idle a while (\(idle.count)): type to find them")) }
    if lines.isEmpty { lines.append(.heading(typed ? "No session matches" : "No Claude sessions open")) }
    return lines
}

/// The list Command + Option + S opens: a search box over the sessions. Letters search, 1 to 9 jump.
/// It takes the keyboard without making this app the active one, so closing it returns to where you were.
final class SearchPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var choose: (Row) -> Void = { _ in }
    private(set) var showing = false
    private(set) var lines: [Line] = []
    private var sections: [(title: String, rows: [Row])] = [], idle: [Row] = []
    private var scannedAt = Date(), symbols = false, top = 0.0, maxHeight = 0.0
    let field = NSTextField(), table = NSTableView()
    private let scroll = NSScrollView()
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
        for v in [field, line, scroll] as [NSView] {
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
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: back.bottomAnchor),
        ])
    }

    override var canBecomeKey: Bool { true }

    /// Keeps its own copy of the sessions: only typing changes what is listed while it is open.
    /// `drop` is how far below the top of the screen it opens; `left` is where it starts, or nil to centre it.
    func load(_ sections: [(title: String, rows: [Row])], idle: [Row], scannedAt: Date, symbols: Bool,
              on screen: NSRect, drop: Double, left: Double?) {
        (self.sections, self.idle, self.scannedAt, self.symbols) = (sections, idle, scannedAt, symbols)
        top = screen.maxY - drop
        maxHeight = screen.height - 2 * drop
        let x = min(max(left ?? screen.midX - width / 2, screen.minX + 6), screen.maxX - width - 6)
        setFrame(NSRect(x: x, y: top - 300, width: width, height: 300), display: false)
        field.stringValue = ""
        relist()
    }

    func present() {
        showing = true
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
        lines = searchLines(sections, idle: idle, query: field.stringValue)
        table.reloadData()
        let content = lines.indices.last.map { table.rect(ofRow: $0).maxY } ?? 0
        let height = min(maxHeight, fieldHeight + content + 12)
        setFrame(NSRect(x: frame.minX, y: top - height, width: width, height: height), display: true)
        contentView?.layoutSubtreeIfNeeded()
        select(lines.firstIndex(where: isSession))
        table.scrollRowToVisible(0) // shows the first heading too
    }

    private func isSession(_ l: Line) -> Bool { if case .session = l { return true } else { return false } }

    private func select(_ i: Int?) {
        guard let i else { return table.deselectAll(nil) }
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    private func pick(_ i: Int, how: String) {
        guard lines.indices.contains(i), case .session(let r, _) = lines[i] else { return }
        if !r.tty.hasPrefix("ttys") { return NSSound.beep() } // no Terminal window to go to
        dismiss(how)
        choose(r)
    }

    // MARK: Keys and clicks

    override func sendEvent(_ e: NSEvent) {
        let composing = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
        if e.type == .keyDown, !composing, e.modifierFlags.isDisjoint(with: [.command, .option, .control]),
           let key = e.characters, jumpKeys.contains(key) {
            let i = lines.firstIndex { if case .session(_, key) = $0 { return true } else { return false } }
            if let i { pick(i, how: "number") }
            return // a number with no session beside it does nothing
        }
        super.sendEvent(e)
    }

    func controlTextDidChange(_: Notification) { relist() }

    func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(moveDown(_:)):
            if let i = lines.indices.first(where: { $0 > table.selectedRow && isSession(lines[$0]) }) { select(i) }
            log("[APP] search=down row=\(table.selectedRow)")
        case #selector(moveUp(_:)):
            if let i = lines.indices.last(where: { $0 < table.selectedRow && isSession(lines[$0]) }) { select(i) }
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

    @objc private func clicked() { pick(table.clickedRow, how: "click") }

    override func resignKey() {
        super.resignKey()
        dismiss("away")
    }

    // MARK: Rows

    func numberOfRows(in _: NSTableView) -> Int { lines.count }
    func tableView(_: NSTableView, shouldSelectRow i: Int) -> Bool { isSession(lines[i]) }
    func tableView(_: NSTableView, heightOfRow i: Int) -> CGFloat { isSession(lines[i]) ? 26 : 28 }

    func tableView(_: NSTableView, viewFor _: NSTableColumn?, row i: Int) -> NSView? {
        func text(_ s: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
            let t = NSTextField(labelWithString: s)
            t.font = font
            t.textColor = color
            t.lineBreakMode = .byTruncatingTail
            return t
        }
        var views: [NSView]
        switch lines[i] {
        case .heading(let title):
            views = [text(title, .systemFont(ofSize: 11, weight: .semibold), .secondaryLabelColor)]
        case .session(let r, let key):
            let name = text(r.detail.isEmpty ? r.name : "\(r.name): \(r.detail)", .systemFont(ofSize: 13),
                            r.tty.hasPrefix("ttys") ? .labelColor : .tertiaryLabelColor)
            name.toolTip = r.detail.isEmpty ? r.cwd : r.detail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            name.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let age = text(ago(r.age + Date().timeIntervalSince(scannedAt)), .systemFont(ofSize: 11), .secondaryLabelColor)
            let number = text(key, .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), .secondaryLabelColor)
            number.alignment = .center
            number.widthAnchor.constraint(equalToConstant: 16).isActive = true
            views = [number, name, age]
            if symbols, let s = states.first(where: { $0.id == r.group }),
               let image = NSImage(systemSymbolName: s.symbol, accessibilityDescription: s.title) {
                let icon = NSImageView(image: image)
                icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
                views.insert(icon, at: 1)
            }
        }
        let cell = NSTableCellView(), stack = NSStackView(views: views)
        stack.spacing = 8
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

    func applicationDidFinishLaunching(_: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "session-viewer"
        item.button?.imagePosition = .imageOnly
        showBar([("ellipsis", nil)], label: "Loading sessions")
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        registerHotKey()
        watchSessions()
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
        if failed { return showBar([("exclamationmark.triangle", nil)], label: "Couldn't read the sessions") }
        let shown = [("needs", "questionmark.circle", "need you"), ("working", "hourglass", "working"),
                     ("finished", "checkmark.circle", "just finished"),
                     ("clear", "archivebox", "ready to clear")].filter { !group($0.0).isEmpty }
        if shown.isEmpty { return showBar([("moon.zzz", nil)], label: "Nothing going on") }
        showBar(shown.map { ($0.1, group($0.0).count) },
                label: shown.map { "\(group($0.0).count) \($0.2)" }.joined(separator: ", "))
    }

    /// `label` is the tooltip and what VoiceOver reads; it also says whether anything changed.
    func showBar(_ parts: [(symbol: String, count: Int?)], label: String) {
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
        return i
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
    }

    func fill() {
        menu.removeAllItems()
        if failed {
            menu.addItem(withTitle: "Couldn't read the sessions", action: nil, keyEquivalent: "").isEnabled = false
        }
        var n = 0
        let byStatus = setting("sortBy", sortChoices) == "status"
        for (title, rows) in sections() {
            menu.addItem(.sectionHeader(title: "\(title) (\(rows.count))"))
            for r in rows {
                n += 1
                let i = rowItem(r, key: n <= jumpKeys.count ? jumpKeys[n - 1] : "")
                if !byStatus, let s = states.first(where: { $0.id == r.group }) { // the heading no longer says it
                    i.image = NSImage(systemSymbolName: s.symbol, accessibilityDescription: s.title)
                }
                menu.addItem(i)
            }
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
        menu.addItem(.separator())
        addSettingMenus()
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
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
        search.load(sections(), idle: group("idle"), scannedAt: scannedAt,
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

    /// Choosing closes the menu; the next opening uses the new setting.
    @objc func changeSetting(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? [String], choice.count == 2 else { return }
        UserDefaults.standard.set(choice[1], forKey: choice[0])
        log("[APP] setting \(choice[0])=\(choice[1])")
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
// Prints the menu, or with --search the search window's list ("--search ga"), without showing anything. To try an order without saving it: -sortBy type -sortWithin name --dump
if CommandLine.arguments.contains("--dump") {
    app.rows = scan() ?? []
    if let i = CommandLine.arguments.firstIndex(of: "--search") {
        let query = CommandLine.arguments.dropFirst(i + 1).first ?? ""
        for line in searchLines(app.sections(), idle: app.group("idle"), query: query) {
            switch line {
            case .heading(let title): print("-", title)
            case .session(let r, let key): print(key.isEmpty ? "-" : key, r.name)
            }
        }
        exit(0)
    }
    app.fill()
    for i in app.menu.items {
        let state = i.image?.accessibilityDescription.map { "[\($0)] " } ?? ""
        print(i.keyEquivalent.isEmpty ? "-" : i.keyEquivalent, state + i.title)
    }
    exit(0)
}
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = app
NSApplication.shared.run()
