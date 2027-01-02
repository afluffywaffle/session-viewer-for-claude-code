// Shows plan usage: a line in the menu and the search window, and numbers in the menu bar if chosen.
import AppKit

// The first choice in each is the default. The ids are what gets saved.
let usageShowChoices = [(id: "used", title: "Used"), (id: "left", title: "Left")]
let usageBarChoices = [(id: "none", title: "Nothing"), (id: "week", title: "Week"), (id: "five", title: "5 hours"), (id: "both", title: "Both")]
func showsLeft() -> Bool { setting("usageShow", usageShowChoices) == "left" }
func usageNow() -> Usage? {
    readUsage(URL(fileURLWithPath: sessionsDirs[0]).deletingLastPathComponent().path + "/usage-limits.json")
}

/// What the menu bar shows beside the counts: a calendar for the week, a clock for the 5 hours.
func usageParts() -> [BarPart] {
    let chosen = setting("usageBar", usageBarChoices), left = showsLeft()
    guard chosen != "none", let u = usageNow() else { return [] }
    return [("week", "calendar", u.seven_day, "week"), ("five", "clock", u.five_hour, "5 hours")].compactMap { id, symbol, limit, name in
        guard chosen == id || chosen == "both", let n = Usage.percent(limit, left: left) else { return nil }
        return (symbol, "\(n)%", "\(name) \(n)% \(left ? "left" : "used")")
    }
}

extension App {
    func addUsageMenu() {
        let sub = NSMenu()
        sub.addItem(.sectionHeader(title: "Show how much is"))
        addChoices("usageShow", usageShowChoices, to: sub)
        sub.addItem(.sectionHeader(title: "In the menu bar"))
        addChoices("usageBar", usageBarChoices, to: sub)
        menu.addItem(withTitle: "Plan usage", action: nil, keyEquivalent: "").submenu = sub
    }
}

/// The usage line in the search window, between the search box and the list. Takes no room when there is nothing to say.
final class UsageLabel: NSTextField {
    private(set) var room = 0.0
    private lazy var tall = heightAnchor.constraint(equalToConstant: 0)

    convenience init() {
        self.init(labelWithString: "")
        font = .systemFont(ofSize: 11)
        textColor = .labelColor
        lineBreakMode = .byTruncatingTail
    }

    func show(_ text: String?) {
        stringValue = text ?? ""
        room = text == nil ? 0 : 22
        tall.constant = text == nil ? 0 : 16
        tall.isActive = true
        isHidden = text == nil
    }
}

/// The usage line in the menu. Nothing to click, but coloured like the names: greyed out it was too faint to read.
func usageItem() -> NSMenuItem? {
    guard let s = usageLine() else { return nil }
    let i = NSMenuItem(title: s, action: nil, keyEquivalent: "")
    i.attributedTitle = NSAttributedString(string: s, attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.labelColor])
    i.isEnabled = false
    return i
}

private var lastLogged = ""
/// What to show now, or nil. Logs the numbers as they were given (percent used), once per change.
func usageLine() -> String? {
    guard let u = usageNow() else { return nil }
    func used(_ l: Usage.Limit?) -> String { l?.used_percentage.map { "\($0)" } ?? "none" }
    let line = "[USAGE] week_used=\(used(u.seven_day)) five_hour_used=\(used(u.five_hour))"
    if line != lastLogged, settingsFile()["log"] as? Bool == true {
        lastLogged = line
        log("\(line) age=\(Int(Date().timeIntervalSince1970 - u.at))s")
    }
    return usageText(u, left: showsLeft())
}
