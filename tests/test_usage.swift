import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool, _ got: String? = nil) {
    print(ok ? "ok  " : "FAIL", name, ok ? "" : got ?? "nil")
    if !ok { failures += 1 }
}
func usage(_ json: String) -> Usage? { try? JSONDecoder().decode(Usage.self, from: Data(json.utf8)) }
let now = Date(timeIntervalSince1970: 1_000_000)

let both = usageText(usage(#"{"at":999990,"five_hour":{"used_percentage":29,"resets_at":1003600},"seven_day":{"used_percentage":61.6,"resets_at":1200000}}"#)!, left: true, now: now)
check("both limits, as percent left", both?.hasPrefix("Week: 38% left, resets ") == true && both!.contains(" · 5 hours: 71% left, resets "), both)
check("a fresh reading has no age", both?.contains("as of") == false, both)
let old = usageText(usage(#"{"at":992000,"five_hour":null,"seven_day":{"used_percentage":50,"resets_at":1200000}}"#)!, left: true, now: now)
check("an old reading says so", old?.hasSuffix(" · as of 2h ago") == true, old)
check("a missing limit is left out", old?.contains("5 hours") == false, old)
let reset = usageText(usage(#"{"at":999000,"five_hour":{"used_percentage":90,"resets_at":999999},"seven_day":{"used_percentage":50,"resets_at":1200000}}"#)!, left: true, now: now)
check("a limit that has reset is left out", reset?.contains("5 hours") == false, reset)
let none = usageText(usage(#"{"at":1,"five_hour":{"used_percentage":90,"resets_at":2},"seven_day":null}"#)!, left: true, now: now)
check("nothing true to say, no line", none == nil, none)
let over = usageText(usage(#"{"at":999990,"seven_day":{"used_percentage":104}}"#)!, left: true, now: now)
check("never below 0%", over == "Week: 0% left", over)
let used = usageText(usage(#"{"at":999990,"five_hour":{"used_percentage":29,"resets_at":1003600},"seven_day":{"used_percentage":61.6,"resets_at":1200000}}"#)!, left: false, now: now)
check("both limits, as percent used", used?.hasPrefix("Week: 62% used, resets ") == true && used!.contains(" · 5 hours: 29% used, resets "), used)
check("no file, no reading", readUsage("/nonexistent/usage-limits.json") == nil)
exit(failures == 0 ? 0 : 1)
