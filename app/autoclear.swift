// Auto-clear: clears and resumes the ticked sessions by itself. The rules are in autorules.swift; here are its settings
// (config.json's "autoclear"), its part of the menu, its window, and the typing of /loopcheck.
import AppKit

// MARK: Settings

/// Read each time they are used, so a change to config.json needs no restart.
struct AutoSettings {
    struct Rule { var roles: Set<String> = [], limit = 5 }
    static let waits = 5...3600, limits = 1...99
    var on = false, wait = 30, rules: [String: Rule] = [:] // by project script, as key(of:) writes it

    static func key(of p: Project) -> String { (p.script as NSString).abbreviatingWithTildeInPath }
    func rule(_ p: Project) -> Rule { rules[AutoSettings.key(of: p)] ?? Rule() }

    static func load() -> AutoSettings {
        var s = AutoSettings()
        guard let saved = settingsFile()["autoclear"] as? [String: Any] else { return s }
        s.on = saved["on"] as? Bool ?? false
        s.wait = clamp(saved["wait"] as? Int ?? s.wait, waits)
        for (script, entry) in saved["projects"] as? [String: [String: Any]] ?? [:] {
            s.rules[script] = Rule(roles: Set(entry["roles"] as? [String] ?? []).intersection(autoRoles),
                                   limit: clamp(entry["limit"] as? Int ?? Rule().limit, limits))
        }
        return s
    }

    func save() throws {
        let projects = rules.mapValues { ["roles": $0.roles.sorted(), "limit": $0.limit] as [String: Any] }
        try changeSettings { $0["autoclear"] = ["on": on, "wait": wait, "projects": projects] as [String: Any] }
    }
}

func clamp(_ n: Int, _ r: ClosedRange<Int>) -> Int { min(max(n, r.lowerBound), r.upperBound) }

/// What the app remembers while it runs. Restarting it gives every session a fresh count.
final class AutoClear {
    var states: [String: AutoState] = [:] // by tty
    var limits: [String: Int] = [:] // the same, kept so that drawing a list reads no files
    var busy = false // one session at a time
    var timer: DispatchWorkItem?
    lazy var window = AutoWindow()
}

extension App {
    // MARK: Clearing

    /// The project on the reopen list that a session belongs to.
    func listed(_ r: Row, in known: [Project]) -> Project? {
        guard !r.cwd.isEmpty, let script = openScript(in: URL(fileURLWithPath: r.cwd)) else { return nil }
        return known.first { sameFile(URL(fileURLWithPath: $0.script), script) }
    }

    /// Looks at every ticked session. Runs after each scan, when a wait is over, and when a setting changes.
    func autoTick() {
        auto.timer?.cancel()
        auto.timer = nil
        if failed { return } // the rows are old
        let settings = AutoSettings.load(), now = Date()
        var next: Date?, seen = Set<String>()
        if settings.on {
            let known = projects().filter(\.all.isEmpty)
            for r in rows where autoRoles.contains(r.type) && r.tty.hasPrefix("ttys") {
                guard let p = listed(r, in: known), settings.rule(p).roles.contains(r.type) else { continue }
                seen.insert(r.tty)
                let limit = settings.rule(p).limit
                var state = auto.states[r.tty] ?? AutoState(sid: r.sid)
                let step = state.step(AutoSession(r, scannedAt: scannedAt), limit: limit, wait: Double(settings.wait), now: now,
                                      inFront: { self.isInFront(r.tty) })
                auto.states[r.tty] = state
                auto.limits[r.tty] = limit
                switch step {
                case .nothing: break
                case .wait(let until): next = min(next ?? until, until)
                case .clear, .check:
                    // Typing while a project is being reopened, or during "clear all", would mix the two up.
                    if auto.busy || clearingAll || reopening != nil || !waiting.isEmpty {
                        next = min(next ?? .distantFuture, now.addingTimeInterval(2))
                    } else if case .check(let why) = step {
                        autoCheck(r, why: why, project: p.name)
                    } else {
                        autoClear(r, project: p.name, limit: limit)
                    }
                }
            }
        }
        auto.states = auto.states.filter { seen.contains($0.key) } // switched off or closed: a fresh start next time
        guard let next else { return }
        let work = DispatchWorkItem { [weak self] in self?.autoTick() }
        auto.timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, next.timeIntervalSinceNow + 0.05), execute: work)
    }

    /// True if the user is in this tab. Also when Terminal can't say, so that a doubt never clears anything.
    func isInFront(_ tty: String) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Terminal" else { return false }
        var err: NSDictionary?
        let source = "tell application \"Terminal\" to return tty of selected tab of front window"
        guard let front = NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue else { return true }
        return front == "/dev/\(tty)"
    }

    /// The same reply as when it was decided, and still nothing in the way.
    private func unchanged(_ was: Row) -> (Row) -> Bool {
        { $0.sid == was.sid && $0.canClear && $0.mark == was.mark && $0.passed == was.passed && !$0.asked }
    }

    private func autoClear(_ r: Row, project: String, limit: Int) {
        auto.busy = true
        auto.states[r.tty]?.willClear()
        clearAndResume(r, still: unchanged(r)) { outcome in
            let result: String
            switch outcome {
            case .resumed, .cleared:
                self.auto.states[r.tty]?.didClear(r.mark, at: Date())
                result = "cleared"
            case .inProgress, .alreadyCleared, .notReady: // it, or the user, went on meanwhile
                self.auto.states[r.tty]?.didNotClear()
                result = "skipped"
            case .problem(let title, let text):
                self.auto.states[r.tty]?.didNotClear()
                self.auto.states[r.tty]?.held = true
                result = "problem"
                self.tellLater(title, text)
            }
            log("[AUTO] clear tty=\(r.tty) project=\(project) role=\(r.type) count=\(self.auto.states[r.tty]?.count ?? 0)/\(limit) result=\(result)")
            self.autoDone()
        }
    }

    /// Has the session ask its Reviewer whether it is going in circles, instead of clearing it.
    private func autoCheck(_ r: Row, why: String, project: String) {
        guard clearing.insert(r.tty).inserted else { return }
        auto.busy = true
        let start = Date(), still = unchanged(r)
        DispatchQueue.global(qos: .userInitiated).async {
            func now() -> Row? {
                let here = scan()?.filter { $0.tty == r.tty } ?? []
                return here.count == 1 ? here[0] : nil
            }
            var result = "skipped"
            if let before = now(), still(before) {
                // Control + C first, as for /clear: it empties the box whatever is in it.
                if DispatchQueue.main.sync(execute: { self.type(3, "/loopcheck \(why)", into: r.tty) }) {
                    let end = Date().addingTimeInterval(6)
                    result = "not-started"
                    while result != "asked", Date() < end {
                        if let row = now(), row.group != "clear" { result = "asked" } else { Thread.sleep(forTimeInterval: 0.1) }
                    }
                } else { result = "no-tab" }
            }
            DispatchQueue.main.async {
                self.clearing.remove(r.tty)
                log("[AUTO] check tty=\(r.tty) project=\(project) role=\(r.type) why=\(why.replacingOccurrences(of: " ", with: "-")) result=\(result) (\(ms(since: start))ms)")
                switch result {
                case "asked": self.auto.states[r.tty]?.didAsk()
                case "skipped": self.auto.states[r.tty]?.startWaitAgain()
                default:
                    self.auto.states[r.tty]?.held = true
                    self.tellLater("\(r.name) couldn't ask the Reviewer",
                                   "It may be going in circles (\(why)), so it wasn't cleared, but /loopcheck didn't start. Have a look at its window.")
                }
                self.autoDone()
            }
        }
    }

    private func autoDone() {
        auto.busy = false
        refresh() // which looks at the others again
    }

    // MARK: Showing it

    /// The small grey note on a session whose auto-clear is on, and what it means; nil on any other.
    func autoNote(_ r: Row) -> (text: String, tip: String)? {
        guard let state = auto.states[r.tty], let limit = auto.limits[r.tty] else { return nil } // only ticked ones have them
        if state.held { return ("↻ stopped", "Auto-clear had a problem with it, and leaves it alone until it has worked again") }
        if state.checking { return ("↻ asking the Reviewer", "It may be going in circles. It isn't cleared until its Reviewer says carry on") }
        if r.canClear, r.asked { return ("↻ asked you something", "It asked you something earlier. It isn't auto-cleared until you reply or clear it") }
        if r.canClear, r.resume.isEmpty { return ("↻ no resume command", "Auto-clear leaves it alone: it wouldn't know how to go on") }
        return ("↻ \(state.count)/\(limit)", "Auto-clear is on: \(state.count) of \(limit) clears before it checks with its Reviewer")
    }

    func autoMenuItem() -> NSMenuItem {
        let i = NSMenuItem(title: "Auto-clear: \(AutoSettings.load().on ? "On" : "Off")", action: #selector(showAutoWindow), keyEquivalent: "")
        i.target = self
        i.toolTip = "Opens a window to switch it on or off and choose the sessions"
        return i
    }

    /// The roles that can be ticked and have a session open in this project.
    func openRoles(_ p: Project) -> Set<String> {
        Set(rows.filter { listed($0, in: [p]) != nil }.map(\.type)).intersection(autoRoles)
    }

    /// Changes the settings and puts the change to work at once.
    func changeAuto(_ what: String, _ change: (inout AutoSettings) -> Void) {
        var s = AutoSettings.load()
        change(&s)
        do {
            try s.save()
            log("[AUTO] set \(what)")
        } catch {
            inFront { listFailed("auto-set", error) }
            auto.window.reload() // it shows what wasn't saved
        }
        autoTick()
    }

    func setAutoRoles(_ places: [(key: String, role: String)], _ on: Bool) {
        changeAuto("on=\(on) " + places.map { "role=\($0.role) project=\($0.key)" }.joined(separator: " ")) {
            for (key, role) in places {
                var rule = $0.rules[key] ?? .init()
                if on { rule.roles.insert(role) } else { rule.roles.remove(role) }
                $0.rules[key] = rule
            }
        }
    }

    @objc func showAutoWindow() {
        if dialogIsUp() { return }
        auto.window.show()
    }
}

extension AutoSession {
    init(_ r: Row, scannedAt: Date) {
        self.init(sid: r.sid, mark: r.mark, ready: r.canClear && !r.resume.isEmpty, needs: r.group == "needs", asked: r.asked,
                  passed: r.passed, readyAt: scannedAt.addingTimeInterval(-r.age))
    }
}

// MARK: The window

/// A number with a stepper. What is typed counts on Return or on leaving the field, so the 3 of "30" is never used.
final class NumberField: NSStackView {
    let field = NSTextField()
    private let stepper = NSStepper()
    private let range: ClosedRange<Int>, changed: (Int) -> Void
    private var value: Int

    init(_ value: Int, _ range: ClosedRange<Int>, label: String, changed: @escaping (Int) -> Void) {
        (self.value, self.range, self.changed) = (value, range, changed)
        super.init(frame: .zero)
        field.integerValue = value
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        field.target = self
        field.action = #selector(typed)
        field.cell?.sendsActionOnEndEditing = true
        field.setAccessibilityLabel(label)
        stepper.minValue = Double(range.lowerBound)
        stepper.maxValue = Double(range.upperBound)
        stepper.valueWraps = false
        stepper.integerValue = value
        stepper.target = self
        stepper.action = #selector(stepped)
        stepper.setAccessibilityLabel(label)
        spacing = 3
        addArrangedSubview(field)
        addArrangedSubview(stepper)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func typed() { use(Int(field.stringValue.trimmingCharacters(in: .whitespaces)) ?? value) }
    @objc private func stepped() { use(stepper.integerValue) }
    private func use(_ n: Int) {
        let n = clamp(n, range)
        field.integerValue = n
        stepper.integerValue = n
        if n == value { return }
        value = n
        changed(n)
    }
}

/// A tick box in the table. One without a role stands for its whole row, and one without a project for its whole column.
final class Tick: NSButton {
    var role: String?, key: String?
    var isGroup: Bool { role == nil || key == nil }
}

final class AutoWindow: NSWindow, NSWindowDelegate {
    private var before: NSRunningApplication? // gets the keyboard back when this closes
    private var loading = false
    private var ticks: [Tick] = []

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        title = "Auto-clear"
        isReleasedWhenClosed = false
        delegate = self
    }

    func show() {
        if !isVisible {
            before = NSWorkspace.shared.frontmostApplication
            fill()
            center()
        }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(nil) // no field is being edited until one is clicked
    }

    /// After a change that couldn't be saved. One that was saved already shows, and redrawing would take the keyboard from
    /// the next field. Later, as a control in here may be in the middle of telling us.
    func reload() {
        if !isVisible || loading { return }
        loading = true
        DispatchQueue.main.async { self.loading = false; self.fill() }
    }

    func windowWillClose(_: Notification) {
        makeFirstResponder(nil) // a number still being typed counts
        if NSApp.isActive { before?.activate() }
        before = nil
    }
    override func cancelOperation(_: Any?) { close() }
    override func keyDown(with e: NSEvent) { // only gets here when no field is being edited
        if e.keyCode == 48 { makeFirstResponder(initialFirstResponder) } else { super.keyDown(with: e) } // Tab
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { // there is no menu bar to do it
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "w" { close(); return true }
        return super.performKeyEquivalent(with: e)
    }

    @objc private func switched(_ sender: NSSwitch) {
        let on = sender.state == .on
        app.changeAuto("on=\(on)") { $0.on = on }
    }
    /// A row or column box ticks all of its boxes, or unticks them if all were ticked.
    @objc private func ticked(_ sender: Tick) {
        let boxes = sender.isGroup ? members(of: sender) : [sender]
        let on = sender.isGroup ? boxes.contains { $0.state != .on } : sender.state == .on
        let changed = sender.isGroup ? boxes.filter { ($0.state == .on) != on } : boxes
        for box in changed { box.state = on ? .on : .off }
        showGroups()
        app.setAutoRoles(changed.compactMap { box in box.key.flatMap { key in box.role.map { (key, $0) } } }, on)
    }

    private func members(of group: Tick) -> [Tick] {
        ticks.filter { !$0.isGroup && (group.role == nil || $0.role == group.role) && (group.key == nil || $0.key == group.key) }
    }

    /// On or off when all of a row or column is, a dash when only some are ticked.
    private func showGroups() {
        for group in ticks where group.isGroup {
            let on = members(of: group).map { $0.state == .on }
            group.allowsMixedState = on.contains(true) && on.contains(false)
            group.state = group.allowsMixedState ? .mixed : on.contains(true) ? .on : .off
            group.isEnabled = !on.isEmpty
        }
    }

    func fill() {
        let settings = AutoSettings.load(), known = projects().filter(\.all.isEmpty)
        func text(_ s: String, small: Bool = false, bold: Bool = false) -> NSTextField {
            let t = NSTextField(labelWithString: s)
            t.font = .systemFont(ofSize: small ? 11 : 13, weight: bold ? .semibold : .regular)
            t.textColor = small ? .secondaryLabelColor : .labelColor
            return t
        }
        func note(_ s: String) -> NSTextField {
            let t = NSTextField(wrappingLabelWithString: s)
            t.font = .systemFont(ofSize: 11)
            t.textColor = .secondaryLabelColor
            t.preferredMaxLayoutWidth = 440
            return t
        }
        let main = NSSwitch()
        main.state = settings.on ? .on : .off
        main.target = self
        main.action = #selector(switched(_:))
        main.setAccessibilityLabel("Clear and resume by itself")
        func gap() -> NSView { // takes the spare room, so that what is beside it isn't pulled apart
            let v = NSView()
            v.setContentHuggingPriority(.init(1), for: .horizontal)
            return v
        }
        let top = NSStackView(views: [text("Clear and resume by itself", bold: true), gap(), main])
        let seconds = NumberField(settings.wait, AutoSettings.waits, label: "Seconds to wait") { n in
            app.changeAuto("wait=\(n)") { $0.wait = n }
        }
        let wait = NSStackView(views: [text("Wait"), seconds, text("seconds after a session is ready"), gap()])
        var fields = [seconds.field]

        ticks = []
        func box(_ title: String, role: String?, key: String?, label: String) -> Tick {
            let t = Tick(checkboxWithTitle: title, target: self, action: #selector(ticked(_:)))
            (t.role, t.key) = (role, key)
            t.setAccessibilityLabel(label)
            ticks.append(t)
            return t
        }
        let heads = autoRoles.map { role in
            let t = box(role, role: role, key: nil, label: "\(role) in every project")
            t.font = .systemFont(ofSize: 11)
            t.toolTip = "Every \(role) in this list"
            return t
        }
        var table: [[NSView]] = [[text("Project", small: true)] + heads + [text("Check after", small: true)]]
        for p in known {
            let key = AutoSettings.key(of: p), rule = settings.rule(p), open = app.openRoles(p)
            let all = box(p.name, role: nil, key: key, label: "\(p.name), every session in this row")
            all.toolTip = "Every session in this row"
            var cells: [NSView] = [all]
            for role in autoRoles {
                if !open.contains(role), !rule.roles.contains(role) {
                    let none = text("–", small: true)
                    none.toolTip = "No \(role) is open in \(p.name)"
                    cells.append(none)
                    continue
                }
                let tick = box("", role: role, key: key, label: "\(p.name) \(role)")
                tick.state = rule.roles.contains(role) ? .on : .off
                cells.append(tick)
            }
            let limit = NumberField(rule.limit, AutoSettings.limits, label: "\(p.name): check after") { n in
                app.changeAuto("limit=\(n) project=\(key)") {
                    var rule = $0.rules[key] ?? .init()
                    rule.limit = n
                    $0.rules[key] = rule
                }
            }
            fields.append(limit.field)
            let cell = NSStackView(views: [limit, text("clears")])
            cell.spacing = 5
            table.append(cells + [cell])
        }
        showGroups()
        let grid = NSGridView(views: table)
        grid.rowSpacing = 9
        grid.columnSpacing = 22
        grid.rowAlignment = .none
        for n in 0..<grid.numberOfRows { grid.row(at: n).yPlacement = .center }
        for n in 1...autoRoles.count { grid.column(at: n).xPlacement = .center }

        let line = NSBox()
        line.boxType = .separator
        let stack = NSStackView(views: [
            top, wait, line,
            known.isEmpty ? note("No projects yet. Add one in the menu, under Reopen a project.") : grid,
            note("After that many clears in a row, or sooner if a session seems to be going in circles, it asks its Reviewer before going on. "
                + "Answering its question, or clearing it yourself, starts its count again."),
            note("Never cleared by itself: a session that has asked you something, the tab you are in, and any other kind of session."),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        for v in [top, line] { v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true }
        stack.widthAnchor.constraint(greaterThanOrEqualTo: grid.widthAnchor, constant: 40).isActive = !known.isEmpty
        contentView = stack
        setContentSize(stack.fittingSize)
        // Tab goes from number to number, also when macOS is set to stop at every control.
        autorecalculatesKeyViewLoop = false
        for (n, field) in fields.enumerated() { field.nextKeyView = fields[(n + 1) % fields.count] }
        initialFirstResponder = fields[0]
    }

    /// Draws the window into a picture file without showing it. For checks.
    func picture(to file: URL) throws {
        fill()
        guard let v = contentView, let frame = v.superview else { return }
        frame.layoutSubtreeIfNeeded()
        guard let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
        frame.cacheDisplay(in: frame.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: file)
    }
}
