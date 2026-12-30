// When a session may be cleared without anyone pressing a key. Only the decision is made here: nothing in this file
// types, reads a file or shows anything, so tests/test_autorules.swift can try every case. app/autoclear.swift acts on it.
import Foundation

/// The kinds of session that can be ticked. A Reviewer never is: it talks with the user and judges the loop checks.
let autoRoles = ["Gate", "Implementer", "Cosigner"]
/// Ready again this soon after an auto-clear looks like going in circles.
let quickReturnSeconds = 300.0

/// What the rules need to know about a session, from one scan.
struct AutoSession {
    let sid: String // changes when the session is cleared
    let mark: String // stands for its last line, without the size
    let ready: Bool // ready to clear, with a command to resume it
    let needs: Bool // waiting for the user, or a picker is open
    let asked: Bool // it asked the user something they haven't answered, even if it has replied to another session since
    let passed: Bool // its last line says the loop check passed
    let readyAt: Date // when it stopped working
}

enum AutoStep: Equatable {
    case nothing
    case wait(until: Date)
    case clear
    case check(String) // ask the Reviewer whether this is a loop; the text is why
}

/// What is remembered about one session while its auto-clear is on.
struct AutoState {
    var sid: String
    var count = 0 // auto-clears since the last fresh start
    var checking = false // the Reviewer has been asked
    var held = false // something went wrong: left alone until it has worked again
    private var lastMark: String?, lastClear: Date?
    private var since: Date? // the wait counts from here
    private var own: String? // the sid this app cleared, or is clearing: a change from any other is the user's doing

    init(sid: String) { self.sid = sid }

    mutating func step(_ s: AutoSession, limit: Int, wait: Double, now: Date, inFront: () -> Bool) -> AutoStep {
        if s.sid != sid {
            if own == sid { sid = s.sid; since = nil } else { self = AutoState(sid: s.sid) } // cleared by hand
        }
        // The user is involved, so the count starts again. A picker during a check is not an answer to it.
        if s.asked || (s.needs && !checking) { self = AutoState(sid: sid) }
        guard s.ready, !s.asked else { since = nil; held = false; return .nothing }
        if held { return .nothing }
        if checking {
            guard s.passed else { since = nil; return .nothing } // "ready" alone doesn't say the Reviewer answered
            self = AutoState(sid: sid)
        }
        let from = max(since ?? now, s.readyAt) // a later reply starts the wait again
        since = from
        if now < from.addingTimeInterval(wait) { return .wait(until: from.addingTimeInterval(wait)) }
        if inFront() { since = now; return .wait(until: now.addingTimeInterval(wait)) } // the full wait once they leave it
        if count >= limit { return .check("after \(count) clears") }
        if let lastMark, lastMark == s.mark { return .check("same last line twice") }
        if let lastClear, s.readyAt.timeIntervalSince(lastClear) < quickReturnSeconds { return .check("ready again within 5 minutes") }
        return .clear
    }

    /// Said before typing /clear, because a scan may see the new sid before the clear is reported as done.
    mutating func willClear() { own = sid }
    mutating func didClear(_ mark: String, at now: Date) {
        guard own != nil else { return } // a question came up meanwhile, and that started the count again
        count += 1
        lastMark = mark
        lastClear = now
        since = nil
    }
    /// Nothing was cleared, or not by this app. If the sid has changed meanwhile, the user did it.
    mutating func didNotClear() {
        if own == sid { own = nil; since = nil } else { self = AutoState(sid: sid) }
    }
    mutating func didAsk() { checking = true; since = nil }
    mutating func startWaitAgain() { since = nil }
}
