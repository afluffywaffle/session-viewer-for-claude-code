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
/// Keys for the listed sessions, top to bottom. No S: Command + Option + S closes the menu.
let jumpKeys = "123456789abcdefghijklmnopqrtuvwxyz".map(String.init)
// The first choice in each is the default. The ids are what gets saved.
let sortChoices = [(id: "status", title: "Status"), (id: "type", title: "Type"), (id: "project", title: "Project")]
let withinChoices = [(id: "needs", title: "Needs you first"), (id: "name", title: "By name")]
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

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem!
    var barLabel = ""
    let menu = NSMenu()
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

    func addSortMenu() {
        let sub = NSMenu()
        sub.autoenablesItems = false
        func add(_ key: String, _ choices: [(id: String, title: String)]) {
            let now = setting(key, choices)
            for c in choices {
                let i = sub.addItem(withTitle: c.title, action: #selector(changeSort), keyEquivalent: "")
                i.target = self
                i.representedObject = [key, c.id]
                i.state = c.id == now ? .on : .off
            }
        }
        add("sortBy", sortChoices)
        let sortBy = setting("sortBy", sortChoices)
        if sortBy != "status" { // status groups are already in order: newest first
            sub.addItem(.sectionHeader(title: "Within each \(sortBy)"))
            add("sortWithin", withinChoices)
        }
        let title = sortChoices.first { $0.id == sortBy }!.title
        menu.addItem(withTitle: "Sort by: \(title)", action: nil, keyEquivalent: "").submenu = sub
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
        addSortMenu()
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Quit Session Viewer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApp
    }

    func menuNeedsUpdate(_: NSMenu) { if !isOpen { fill() } }
    func menuWillOpen(_: NSMenu) {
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
        // Tucked away by a crowded menu bar: open the list on screen instead.
        let visible = item.button?.window?.occlusionState.contains(.visible) ?? false
        log("[APP] hotkey=pressed open=\(isOpen) icon_visible=\(visible)")
        if isOpen { menu.cancelTracking(); return }
        if visible {
            item.button?.performClick(nil)
        } else {
            let f = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            fill()
            menu.popUp(positioning: nil, at: NSPoint(x: f.midX - menu.size.width / 2, y: f.maxY - 40), in: nil)
        }
    }

    @objc func jump(_ sender: NSMenuItem) {
        guard let tty = sender.representedObject as? String,
              tty.range(of: "^ttys[0-9]+$", options: .regularExpression) != nil else { return }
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

    /// Choosing closes the menu; the next opening shows the new order.
    @objc func changeSort(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? [String], choice.count == 2 else { return }
        UserDefaults.standard.set(choice[1], forKey: choice[0])
        log("[APP] sort \(choice[0])=\(choice[1])")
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
// Prints the menu without showing anything. To try an order without saving it: -sortBy type -sortWithin name --dump
if CommandLine.arguments.contains("--dump") {
    app.rows = scan() ?? []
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
