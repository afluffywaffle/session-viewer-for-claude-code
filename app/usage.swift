// How much of the Claude plan is used or left: the numbers and the words (usageview.swift shows them). Claude Code gives the numbers only to a status line script, so that script
// saves them to usage-limits.json in Claude Code's folder, and this file reads them. No file, no usage line.
import Foundation

struct Usage: Decodable {
    struct Limit: Decodable {
        let used_percentage: Double?, resets_at: Double? // 0 to 100; seconds since 1970
    }
    /// A whole percent, used or left, or nil if the limit isn't known or has reset since the reading.
    static func percent(_ l: Limit?, left: Bool, now: Date = Date()) -> Int? {
        guard let l, let used = l.used_percentage?.rounded() else { return nil }
        if let r = l.resets_at, r <= now.timeIntervalSince1970 { return nil }
        return Int(left ? max(0, 100 - used) : used)
    }
    let at: Double // when the session that reported this was last active
    let five_hour: Limit?, seven_day: Limit?
}

func readUsage(_ file: String) -> Usage? {
    FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(Usage.self, from: $0) }
}

/// "Week: 62% used, resets Sun 9:00 · 5 hours: 29% used, resets 14:20", or nil if there is nothing true to say.
/// A limit that has reset since the reading is left out: its number is no longer right.
func usageText(_ u: Usage, left: Bool, now: Date = Date()) -> String? {
    func part(_ name: String, _ l: Usage.Limit?, day: Bool) -> String? {
        guard let n = Usage.percent(l, left: left, now: now) else { return nil }
        var s = "\(name): \(n)% \(left ? "left" : "used")"
        if let r = l?.resets_at {
            let when = Date(timeIntervalSince1970: r)
            let time = when.formatted(date: .omitted, time: .shortened)
            s += ", resets " + (day ? when.formatted(.dateTime.weekday(.abbreviated)) + " " : "") + time
        }
        return s
    }
    let parts = [part("Week", u.seven_day, day: true), part("5 hours", u.five_hour, day: false)].compactMap { $0 }
    if parts.isEmpty { return nil }
    let minutes = Int(now.timeIntervalSince1970 - u.at) / 60
    let old = minutes < 15 ? "" : " · as of \(minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d") ago"
    return parts.joined(separator: " · ") + old
}
