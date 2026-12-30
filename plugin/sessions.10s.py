#!/usr/bin/python3 -I
# <swiftbar.refreshOnOpen>true</swiftbar.refreshOnOpen>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideSwiftBar>true</swiftbar.hideSwiftBar>
"""Lists live Claude Code terminal sessions in the menu bar, grouped by who has the next move.

Read-only on Claude Code's folder (~/.claude, or those listed in config.json). The questions it prints are never saved.
"""
import glob, hashlib, json, os, pwd, re, subprocess, sys, time, unicodedata

T0 = time.time()
HERE = os.path.dirname(os.path.realpath(__file__))
HOME = pwd.getpwuid(os.getuid()).pw_dir
CONFIG = os.path.join(HERE, "..", "config.json")  # optional; app/main.swift reads it too
LOG = os.path.join(HERE, "..", "logs", "sessions.log")
STATE = os.path.join(HERE, "..", ".state", "last.json")
FOCUS = os.path.join(HERE, "..", "focus.applescript")
JUST_FINISHED_S = 30 * 60
HOTKEY = ""  # the menu bar app owns CMD+OPTION+S; put it back here only if the app is retired
TAIL_BYTES = (256 * 1024, 4 * 1024 * 1024)  # second size only when the first finds nothing
TAG = re.compile(r"^[\s>*_#-]*❓[\s*_]*Waiting on you:?[\s*_]*(.*)$", re.I)
# The tagged last line of a finished reply (wording: docs/CLAUDE_CODE_SETUP.md). Only the tag is read, never the words after it.
# Only 🧹 (the one captured) means ready to clear; ✅ says nothing would be lost, not that it should be cleared.
# Not a bullet, which is a reply listing other sessions.
DONE = re.compile(r"^(?!\s*[-*+•]\s)[\s>*_]*(?:(🧹)[\s*_]*Should|✅[\s*_]*Safe to|⏳[\s*_]*Not safe to) clear[\s*_]*:", re.I)
# In that line: the Reviewer has said this is no loop, so auto-clear may go on (~/.claude/commands/loopcheck.md).
PASSED = "loop check passed"
SIZE = re.compile(r"📏[\s*_]*(\d+k)\b", re.I)
# Slash-command echoes and notes from background tasks are stored as user messages but are not the user answering.
ECHO = ("<local-command", "<command-name>", "<command-message>", "<task-notification>")
# A command the app may type into a session: plain characters only.
COMMAND = re.compile(r"/[A-Za-z0-9_:.-]+( [A-Za-z0-9_:./-]+)*\Z")
# What a session is for, read from the end of its name. Used unless config.json has "types".
TYPES = (["Gate"], ["Implementer"], ["Reviewer"], ["Design", "Designer"], ["Research", "Researcher"], ["Cosigner"])
OTHER = "Other"  # app/main.swift lists this group last


def claude_folders(path=CONFIG):
    """Claude Code's folders: config.json's "claude_folders", else ~/.claude."""
    try:
        with open(path, encoding="utf-8") as f:
            found = json.load(f)["claude_folders"]
        found = [HOME + d[1:] if d == "~" or d.startswith("~/") else d for d in found if isinstance(d, str)]
        found = [d.rstrip("/") for d in found if d.startswith("/")]
    except (OSError, ValueError, KeyError, TypeError):
        found = []
    return list(dict.fromkeys(found)) or [os.path.join(HOME, ".claude")]


def session_types(path=CONFIG):
    """[(heading, [spellings])] in menu order: config.json's "types", else TYPES.
    An entry is one name, or a list of spellings with the heading first."""
    try:
        with open(path, encoding="utf-8") as f:
            found = json.load(f)["types"]
        found = [[t] if isinstance(t, str) else t for t in found] if isinstance(found, list) else []
        found = [[s.strip() for s in t if isinstance(s, str) and s.strip()] for t in found if isinstance(t, list)]
    except (OSError, ValueError, KeyError, TypeError):
        found = []
    return [(t[0], t) for t in found if t] or [(t[0], t) for t in TYPES]


def split_name(name, types):
    """-> (type, project part) of a "<project> <type>" name; ("Other", "") when it doesn't end in a type.
    The longest match wins, so "Code Review" beats "Review"."""
    name = " ".join(name.split())
    hits = [(len(s), heading) for heading, spellings in types for s in spellings
            if re.search(r"(?<![^\W_])" + re.escape(" ".join(s.split())) + "$", name, re.I)]
    if not hits:
        return OTHER, ""
    size, heading = max(hits, key=lambda h: h[0])
    return heading, name[:-size].strip(" -–—:·_/")


def add_type_and_project(rows, types):
    """Type comes from the name. Project is the folder, shown under the name its sessions share, if two or more do."""
    shared, order = {}, [heading for heading, _ in types]
    for r in rows:
        r["type"], part = split_name(r["name"], types)
        r["typeOrder"] = order.index(r["type"]) if r["type"] in order else len(order)
        if part:
            names = shared.setdefault(r["cwd"], {})
            names[part] = names.get(part, 0) + 1
    for r in rows:
        best = min(shared.get(r["cwd"], {}).items(), key=lambda kv: (-kv[1], kv[0]), default=("", 0))
        r["project"] = best[0] if best[1] > 1 else os.path.basename(r["cwd"].rstrip("/")) or OTHER


def clean(s, n=None):
    s = " ".join(str(s).replace("|", "¦").replace('"', "'").split())
    return s if n is None or len(s) <= n else s[:n - 1] + "…"


def ago(seconds):
    m = int(max(0, seconds) // 60)
    if m < 1:
        return "now"
    return "%dm" % m if m < 60 else "%dh" % (m // 60) if m < 1440 else "%dd" % (m // 1440)


def plain_question(text):
    """The question a finished reply leaves open, or None."""
    lines = [l.strip() for l in text.splitlines() if l.strip()]
    for line in reversed(lines):
        hit = TAG.match(line)
        if hit:
            return hit.group(1).strip("*_ ") or "waiting for your answer"
    if lines and DONE.match(lines[-1]):
        return None  # tagged as finished, even if its wording ends in "?"
    lines = [l for l in lines if "📏" not in l]  # an older size line sits last, under any question
    last = lines[-1].strip("*_ >") if lines else ""
    return last if last.endswith("?") else None


def clear_note(text):
    """"should clear" and the size, if the last line is tagged 🧹, else None.
    Wording: docs/CLAUDE_CODE_SETUP.md."""
    lines = [l for l in text.splitlines() if l.strip()]
    tag = DONE.match(lines[-1]) if lines else None
    if not tag or not tag.group(1):
        return None
    size = SIZE.search(lines[-1])
    return "should clear" + (" (%s)" % size.group(1) if size else "")


def last_line(text):
    """(a short code for the last line, True if it says the loop check passed). The size is left out, as it always
    differs. A code, so that the words themselves go no further."""
    lines = [l for l in text.splitlines() if l.strip()]
    line = fold(re.sub(r"📏|\b\d+(\.\d+)?k\b", "", lines[-1])) if lines else ""
    return hashlib.sha1(line.encode("utf-8", "replace")).hexdigest()[:12], PASSED in line


def unanswered(lines):
    """True if the last "❓ Waiting on you" has had no reply from the user. A message from another session is not one:
    the reply to it would bury the question."""
    asked = False
    for raw in lines:
        try:
            m = json.loads(raw)
        except ValueError:
            continue
        if not isinstance(m, dict) or m.get("isSidechain") or m.get("type") not in ("user", "assistant"):
            continue
        content = (m.get("message") or {}).get("content", [])
        if isinstance(content, str):
            content = [{"type": "text", "text": content}]
        for b in content:
            if not isinstance(b, dict) or b.get("type") != "text":
                continue
            words = b.get("text", "")
            if m["type"] == "assistant":
                last = [l.strip() for l in words.splitlines() if l.strip()][-1:]
                asked = asked or bool(last and TAG.match(last[0]))
            elif not m.get("isMeta") and (not words.lstrip().startswith(ECHO) or (m.get("origin") or {}).get("kind") == "human"):
                asked = False
    return asked


def scan(lines):
    """(open picker question or None, last assistant text since the user spoke, saw anything)."""
    pickers, text, seen = {}, "", False
    for raw in lines:
        try:
            m = json.loads(raw)
        except ValueError:
            continue
        if not isinstance(m, dict) or m.get("isSidechain") or m.get("type") not in ("user", "assistant"):
            continue
        content = (m.get("message") or {}).get("content", [])
        if isinstance(content, str):
            content = [{"type": "text", "text": content}]
        for b in content:
            if not isinstance(b, dict):
                continue
            kind = b.get("type")
            if m["type"] == "assistant":
                seen = True
                if kind == "text" and b.get("text", "").strip():
                    text = b["text"]
                elif kind == "tool_use" and b.get("name") == "AskUserQuestion":
                    qs = (b.get("input") or {}).get("questions") or [{}]
                    first = qs[0] if isinstance(qs, list) and isinstance(qs[0], dict) else {}
                    pickers[b.get("id")] = first.get("question") or "a picker is open"
            elif kind == "tool_result":
                pickers.pop(b.get("tool_use_id"), None)
            elif kind == "text" and not m.get("isMeta") and not b.get("text", "").lstrip().startswith(ECHO):
                pickers, text, seen = {}, "", True
    return (list(pickers.values()) or [None])[-1], text, seen


def transcript(sid, cwd, folder):
    projects = os.path.join(folder, "projects")
    path = os.path.join(projects, re.sub(r"[^A-Za-z0-9]", "-", cwd), sid + ".jsonl")
    if os.path.exists(path):
        return path
    return next(iter(glob.glob(os.path.join(glob.escape(projects), "*", glob.escape(sid) + ".jsonl"))), None)


def has_open_question(path):
    """Only asked about sessions that are ready to clear, so it can look further back than read_transcript."""
    with open(path, "rb") as f:
        f.seek(max(0, os.path.getsize(path) - TAIL_BYTES[-1]))
        return unanswered(f.read().decode("utf-8", "replace").splitlines())


def is_asking(group, status, picker, path):
    """True if a question to the user is open: the last reply is one (not a picker or a permission prompt, which come
    up in the middle of the work), or an earlier one is buried under a session that says it is ready to clear."""
    if group == "needs":
        return not picker and status != "waiting"
    return group == "clear" and has_open_question(path)


def read_transcript(path):
    if not path:
        return None, ""
    size = os.path.getsize(path)
    picker, text = None, ""
    for n in TAIL_BYTES:
        with open(path, "rb") as f:
            f.seek(max(0, size - n))
            data = f.read()
        if size > n:
            data = data[data.find(b"\n") + 1:]
        picker, text, seen = scan(data.decode("utf-8", "replace").splitlines())
        if seen or size <= n:
            break
    return picker, text


def classify(status, age, picker, text):
    """-> (group, detail)"""
    if picker:
        return "needs", picker
    if status == "waiting":
        return "needs", "waiting for you"
    if status in ("idle", "shell"):
        q = plain_question(text)
        if q:
            return "needs", q
        if status == "shell":
            return "working", "background command"
        note = clear_note(text)
        if note:
            return "clear", note
        return ("finished" if age < JUST_FINISHED_S else "idle"), ""
    return "working", ""


def fold(name):
    """For comparing names: no accents, capitals or extra spaces."""
    s = unicodedata.normalize("NFKD", " ".join(name.split()))
    return "".join(c for c in s if not unicodedata.combining(c)).casefold()


def resume_command(name, cwd, folder):
    """What to type into a session after clearing it, or "" for nothing.
    From the project's own open-sessions script: a quoted row such as "1|gate|Shop Gate|/gate|opus", where one field is
    the session's name and the command is the first one after it that starts with "/". Listed without one: nothing, as
    a general command could resume the wrong work. Not listed: /resumeproject, if there is such a command."""
    script = next((f for f in (os.path.join(cwd, s) for s in ("scripts/open-sessions.sh", "open-sessions.sh"))
                   if os.path.isfile(f)), None)
    try:
        with open(script or os.devnull, encoding="utf-8", errors="replace") as f:
            rows = [r.split("|") for line in f if not line.lstrip().startswith("#")
                    for r in re.findall(r'"([^"]*\|[^"]*)"', line)]
    except OSError:
        return ""  # it may list this session with a command of its own, so don't guess
    for r in rows:
        fields = [fold(c) for c in r]
        if name.strip() and fold(name) in fields:
            command = next((c.strip() for c in r[fields.index(fold(name)) + 1:] if c.strip().startswith("/")), "")
            return command if COMMAND.match(command) else ""
    known = [os.path.join(d, "commands", "resumeproject.md") for d in (os.path.join(cwd, ".claude"), folder)]
    return "/resumeproject" if any(map(os.path.isfile, known)) else ""


def live_ttys():
    out = subprocess.run(["/bin/ps", "-axo", "pid=,tty=,comm="], stdout=subprocess.PIPE, timeout=5).stdout
    live = {}
    for line in out.decode("utf-8", "replace").splitlines():
        p = line.split(None, 2)
        if len(p) == 3 and "claude" in p[2].lower():
            live[int(p[0])] = p[1]
    return live


def collect():
    live, now, rows = live_ttys(), time.time(), []
    for folder, path in [(d, p) for d in claude_folders()
                         for p in glob.glob(os.path.join(glob.escape(d), "sessions", "*.json"))]:
        try:
            with open(path, encoding="utf-8") as f:
                d = json.load(f)
            pid = d["pid"]
            if pid not in live or d.get("kind") != "interactive":
                continue
            age = now - (d.get("statusUpdatedAt") or d.get("updatedAt") or 0) / 1000.0
            cwd = d.get("cwd") or ""
            path = transcript(d["sessionId"], cwd, folder)
            picker, text = read_transcript(path)
            group, detail = classify(d.get("status"), age, picker, text)
            mark, passed = last_line(text) if group == "clear" else ("", False)
            rows.append({"pid": pid, "name": d.get("name") or os.path.basename(cwd) or str(pid),
                         "tty": live[pid], "status": d.get("status"), "age": age, "cwd": cwd,
                         "group": group, "detail": detail, "sid": d["sessionId"],
                         "resume": resume_command(d.get("name") or "", cwd, folder) if group == "clear" else "",
                         "mark": mark, "passed": passed, "asked": is_asking(group, d.get("status"), picker, path)})
        except Exception as e:
            log("[SESSIONS] error file=%s %s" % (os.path.basename(path), type(e).__name__))
    return sorted(rows, key=lambda r: r["age"])


def logging_on(path=CONFIG):
    """Only if config.json says "log": true. app/main.swift and reopen.sh ask the same."""
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)["log"] is True
    except (OSError, ValueError, KeyError, TypeError):
        return False


def log(line):
    if not logging_on():
        return
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        if os.path.exists(LOG) and os.path.getsize(LOG) > 512 * 1024:
            os.replace(LOG, LOG + ".old")
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + line + "\n")
    except OSError:
        pass


def log_changes(rows):
    """One line per session whose group changed. Names only, never message text."""
    try:
        with open(STATE, encoding="utf-8") as f:
            old = json.load(f)
    except (OSError, ValueError):
        old = {}
    new = {str(r["pid"]): r["group"] for r in rows}
    if new == old:
        return
    for r in rows:
        was = old.get(str(r["pid"]), "new")
        if was != r["group"]:
            log("[SESSIONS] name=%s from=%s to=%s status=%s" % (clean(r["name"]), was, r["group"], r["status"]))
    log("[DIAG] name=refresh sessions=%d (%dms)" % (len(rows), (time.time() - T0) * 1000))
    try:
        os.makedirs(os.path.dirname(STATE), exist_ok=True)
        with open(STATE, "w", encoding="utf-8") as f:
            json.dump(new, f)
    except OSError:
        pass


def row(r, prefix=""):
    label = clean(r["name"], 40)
    if r["detail"]:
        label += ": " + clean(r["detail"], 60)
    out = '%s%s  · %s | symbolize=false emojize=false tooltip="%s"' % (
        prefix, label, ago(r["age"]), clean(r["detail"] or r["cwd"], 300))
    if re.match(r"^ttys\d+$", r["tty"]):
        out += ' bash=/usr/bin/osascript param1="%s" param2=/dev/%s terminal=false' % (
            os.path.realpath(FOCUS), r["tty"])
    return out


def render(rows):
    g = {k: [r for r in rows if r["group"] == k] for k in ("needs", "clear", "working", "finished", "idle")}
    # Row numbers feed macOS's own type-to-select in an open menu. Never use shortcut=1 on a
    # row: SwiftBar registers row shortcuts system-wide, which would swallow the 1 key everywhere.
    top = [r for k in ("needs", "clear", "finished", "working") for r in g[k]]
    num = {id(r): "%d  " % (i + 1) for i, r in enumerate(top[:9])}
    bar = [icon + str(len(g[k])) for k, icon in (("needs", "❓"), ("working", "⏳"), ("finished", "✅")) if g[k]]
    out = [("  ".join(bar) or "💤") + " | emojize=false symbolize=false" + (" shortcut=" + HOTKEY if HOTKEY else ""), "---"]
    for k, title in (("needs", "Needs you"), ("clear", "Ready to clear"), ("finished", "Just finished"), ("working", "Working")):
        if g[k]:
            out += ["%s (%d) | size=11 color=gray" % (title, len(g[k]))] + [row(r, num.get(id(r), "")) for r in g[k]] + ["---"]
    if g["idle"]:
        out += ["Idle a while (%d)" % len(g["idle"])] + [row(r, "--") for r in g["idle"]] + ["---"]
    if not rows:
        out += ["No Claude sessions open | color=gray", "---"]
    return "\n".join(out + ["Refresh | refresh=true"])


def check():
    """For setup: what the app can see. Prints no names and no message text, and writes no files."""
    global log
    log = print  # a session file that can't be read is shown instead of logged
    ok = True
    for d in claude_folders():
        there = os.path.isdir(os.path.join(d, "sessions"))
        ok = ok and there
        print("%s %s" % ("found  " if there else "MISSING", os.path.join(d, "sessions")))
    rows, types = collect(), session_types()
    print("open sessions listed: %d" % len(rows))
    print("types: %s" % ", ".join(" = ".join(spellings) for _, spellings in types))
    print("sessions named with a type: %d" % sum(split_name(r["name"], types)[0] != OTHER for r in rows))
    return 0 if ok else 1


if __name__ == "__main__":
    try:
        if "--check" in sys.argv[1:]:
            sys.exit(check())
        if "--json" in sys.argv[1:]:  # for the menu bar app (app/main.swift)
            ROWS = collect()
            add_type_and_project(ROWS, session_types())
            # Only ever add keys: an app that is already open runs this script too.
            print(json.dumps([{k: r[k] for k in ("name", "tty", "cwd", "group", "detail", "age",
                                                 "type", "typeOrder", "project", "sid", "resume",
                                                 "mark", "passed", "asked")} for r in ROWS]))
            log_changes(ROWS)
            sys.exit(0)
        ROWS = collect()
        print(render(ROWS))
        log_changes(ROWS)
    except Exception as e:
        print("⚠️\n---\nSession viewer error: %s | color=red\nRefresh | refresh=true" % clean(e, 120))
        log("[SESSIONS] fatal %s" % type(e).__name__)  # the message itself could carry text from a session
