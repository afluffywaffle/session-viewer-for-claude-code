// Run: tests/test_autorules.sh  (decides only: nothing is typed or cleared)
import Foundation

var failures = 0
func check(_ got: AutoStep, _ want: AutoStep, _ what: String) {
    if got == want { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): got \(got), want \(want)") }
}
func count(_ st: AutoState, _ want: Int, _ what: String) {
    if st.count == want { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): count \(st.count), want \(want)") }
}
let t0 = Date(timeIntervalSince1970: 1_000_000)
func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
func session(_ sid: String = "a", mark: String = "m", ready: Bool = true, needs: Bool = false, asked: Bool = false,
             passed: Bool = false, readyAt: Double = 0) -> AutoSession {
    AutoSession(sid: sid, mark: mark, ready: ready, needs: needs, asked: asked, passed: passed, readyAt: at(readyAt))
}
func go(_ st: inout AutoState, _ s: AutoSession, _ now: Double, limit: Int = 5, front: Bool = false) -> AutoStep {
    st.step(s, limit: limit, wait: 30, now: at(now), inFront: { front })
}
/// Auto-clears `n` times, 20 minutes apart, each with its own last line. Returns the time of the last clear.
func clears(_ st: inout AutoState, _ n: Int, limit: Int = 5) -> Double {
    var t = 0.0
    for i in 0..<n {
        t = Double(i) * 1200
        let s = session("s\(i)", mark: "m\(i)", readyAt: t)
        _ = go(&st, s, t, limit: limit)
        t += 30
        check(go(&st, s, t, limit: limit), .clear, "clear \(i + 1) of \(n)")
        st.willClear()
        st.didClear("m\(i)", at: at(t))
    }
    return t
}

do {
    var st = AutoState(sid: "a")
    check(go(&st, session(), 0), .wait(until: at(30)), "waits first")
    check(go(&st, session(), 29), .wait(until: at(30)), "still waiting")
    check(go(&st, session(), 30), .clear, "then clears")
}
do {
    var st = AutoState(sid: "a")
    check(go(&st, session(readyAt: -3600), 0), .wait(until: at(30)), "switched on late: still the full wait")
    check(go(&st, session(readyAt: 20), 31), .wait(until: at(50)), "a later reply starts the wait again")
}
do {
    var st = AutoState(sid: "a")
    _ = go(&st, session(), 0)
    check(go(&st, session(), 30, front: true), .wait(until: at(60)), "the tab in front is left alone")
    check(go(&st, session(), 60), .clear, "and cleared after they leave it")
}
do {
    var st = AutoState(sid: "a")
    check(go(&st, session(ready: false, needs: true), 0), .nothing, "a question is left alone")
    check(go(&st, session(asked: true), 100), .nothing, "a buried question too")
    check(go(&st, session(asked: true), 900), .nothing, "for as long as it is open")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 5)
    let s = session("s5", mark: "m5", readyAt: t + 1200)
    _ = go(&st, s, t + 1200)
    check(go(&st, s, t + 1230), .check("after 5 clears"), "the limit asks the Reviewer")
    st.didAsk()
    check(go(&st, session("s5", mark: "x", readyAt: t + 1240), t + 1400), .nothing, "ready without the pass is not an answer")
    check(go(&st, session("s5", ready: false, needs: true), t + 1500), .nothing, "a picker meanwhile")
    check(go(&st, session("s5", mark: "x", readyAt: t + 1240), t + 1600), .nothing, "does not end the check")
    let ok = session("s5", mark: "m5", passed: true, readyAt: t + 1700)
    check(go(&st, ok, t + 1700), .wait(until: at(t + 1730)), "carry on: waits")
    check(go(&st, ok, t + 1730), .clear, "carry on: clears, whatever the last line")
    st.willClear()
    st.didClear("m5", at: at(t + 1730))
    count(st, 1, "fresh count after carry on")
}
// A scan can see the new sid before the clear is reported as done, or only afterwards.
for early in [[false, true, true], [true, false, true], [true, true, true], [false, false, false]] {
    var st = AutoState(sid: "s0")
    for (i, seen) in early.enumerated() {
        let t = Double(i) * 1200, s = session("s\(i)", mark: "m\(i)", readyAt: t)
        _ = go(&st, s, t, limit: 3)
        check(go(&st, s, t + 30, limit: 3), .clear, "early=\(early): clear \(i + 1)")
        st.willClear()
        if seen { _ = go(&st, session("s\(i + 1)", ready: false), t + 30.5, limit: 3) }
        st.didClear("m\(i)", at: at(t + 31))
        count(st, i + 1, "early=\(early): counted \(i + 1)")
    }
    let s = session("s3", mark: "m3", readyAt: 3600)
    _ = go(&st, s, 3600, limit: 3)
    check(go(&st, s, 3630, limit: 3), .check("after 3 clears"), "early=\(early): the limit holds")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 2)
    st.willClear() // the new sid is seen during this clear
    _ = go(&st, session("s2", ready: false), t + 1)
    st.didClear("m2", at: at(t + 1))
    _ = go(&st, session("byhand", ready: false), t + 60)
    count(st, 0, "a hand clear after an early one starts afresh")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 2)
    let s = session("s2", mark: "m2", readyAt: t + 1200)
    _ = go(&st, s, t + 1200)
    st.willClear()
    st.didNotClear()
    count(st, 2, "a skipped clear keeps the count")
    check(go(&st, s, t + 1231), .wait(until: at(t + 1261)), "and waits again")
    _ = go(&st, session("byhand", ready: false), t + 1240)
    count(st, 0, "then a hand clear starts afresh")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 2)
    _ = go(&st, session("s2", ready: false), t + 10)
    st.willClear() // but the user was first, and a scan saw that before the skip was reported
    _ = go(&st, session("byhand", ready: false), t + 20)
    st.didNotClear()
    count(st, 0, "cleared by hand during a skipped clear: starts afresh")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 2)
    _ = go(&st, session("s2", ready: false), t + 10)
    st.willClear()
    _ = go(&st, session("s3", ready: false, needs: true, asked: true), t + 20)
    st.didClear("m2", at: at(t + 21))
    count(st, 0, "a question before the clear is reported starts afresh")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 5)
    st.didAsk()
    check(go(&st, session("s5", ready: false, needs: true, asked: true), t + 100), .nothing, "stop: it asks the user")
    let s = session("s5", mark: "n", readyAt: t + 2000)
    check(go(&st, s, t + 2000), .wait(until: at(t + 2030)), "answered: auto-clear goes on")
    check(go(&st, s, t + 2030), .clear, "with a fresh count")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 1)
    let same = session("s1", mark: "m0", readyAt: t + 1200)
    _ = go(&st, same, t + 1200)
    check(go(&st, same, t + 1230), .check("same last line twice"), "the same last line asks")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 1)
    let quick = session("s1", mark: "other", readyAt: t + 299)
    _ = go(&st, quick, t + 299)
    check(go(&st, quick, t + 329), .check("ready again within 5 minutes"), "coming back too soon asks")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 1)
    let slow = session("s1", mark: "other", readyAt: t + 301)
    _ = go(&st, slow, t + 301)
    check(go(&st, slow, t + 331), .clear, "after 5 minutes it does not")
}
do {
    var st = AutoState(sid: "s0")
    let t = clears(&st, 5)
    _ = go(&st, session("s5", ready: false), t + 10) // the app's own clear
    let s = session("byhand", mark: "m4", readyAt: t + 60)
    check(go(&st, s, t + 60), .wait(until: at(t + 90)), "cleared by hand: waits")
    check(go(&st, s, t + 90), .clear, "and has a fresh count")
}
do {
    var st = AutoState(sid: "a")
    _ = go(&st, session(), 0)
    st.held = true
    check(go(&st, session(), 500), .nothing, "after a problem it is left alone")
    check(go(&st, session(ready: false), 600), .nothing, "until it works again")
    _ = go(&st, session(readyAt: 700), 700)
    check(go(&st, session(readyAt: 700), 730), .clear, "then goes on")
}
print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
