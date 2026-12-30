#!/usr/bin/python3 -I
"""Answers a phone that signs in by SSH: lists the sessions ready to clear, or asks the running app to clear them.

The command (SSH_ORIGINAL_COMMAND, else the arguments) is untrusted text: it is only ever compared. This script
never types into Terminal. It leaves a request in .state/ for the app, then waits for the app's answer.
"""
import importlib.util, json, os, re, sys, time, uuid

HERE = os.path.dirname(os.path.realpath(__file__))
STATE = os.path.join(HERE, "..", ".state")
TAKE_S = 5  # the app takes a request at once, if it is running
DONE_S = 90
STALE_S = 10  # the app ignores a request older than this

NOTHING = "Nothing is ready to clear"
UNKNOWN = "No ready session has that name. Nothing was cleared."
NOT_RUNNING = "Session Viewer isn't running on the Mac. Nothing was cleared."
STILL_WORKING = "Still working. If anything fails, a message will be waiting on the Mac."
BUSY = "Another request is waiting. Try again in a moment."
RESERVED = r"(list|clear all|clear all \([0-9]+\)|%s)\Z" % NOTHING  # labels that would read as a command or a reply


def ready_rows():
    spec = importlib.util.spec_from_file_location("sessions", os.path.join(HERE, "sessions.10s.py"))
    s = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(s)
    rows = s.collect()
    s.add_type_and_project(rows, s.session_types())
    return rows


def labelled(rows):
    """[(label, sid)] of the sessions ready to clear. No two labels are the same, and none reads as a command."""
    ready = [r for r in rows if r["group"] == "clear" and r["tty"].startswith("ttys")]
    names = [" ".join(r["name"].split()) for r in ready]
    labels = [n if names.count(n) == 1 else "%s (%s)" % (n, " ".join(r["project"].split()))
              for n, r in zip(names, ready)]
    # The suffix is the Terminal tab's own number, so it can't pass to another session between list and pick.
    # Two sessions on one tab also need their ids to be told apart.
    ttys = [r["tty"] for r in ready]
    marks = [str(int(t[4:])) if ttys.count(t) == 1 else "%d %s" % (int(t[4:]), r["sid"][:8])
             for t, r in zip(ttys, ready)]
    while True:  # again, in case a suffixed label is also somebody's name
        clash = [i for i, label in enumerate(labels) if labels.count(label) > 1 or re.match(RESERVED, label, re.I)]
        if not clash:
            return [(label, r["sid"]) for label, r in zip(labels, ready)]
        for i in clash:
            labels[i] = "%s %s" % (labels[i], marks[i])


def choose(command, ready):
    """-> (what to request: "all", a session's sid or None, what to print when nothing is requested)"""
    command = command.strip()
    if command in ("", "list"):
        return None, "\n".join(["Clear all (%d)" % len(ready)] + [label for label, _ in ready]) if ready else NOTHING
    if re.match(r"(clear all|clear all \([0-9]+\))\Z", command, re.I):
        return "all", ""
    for label, sid in ready:
        if command == label:
            return sid, ""
    return None, NOTHING if command == NOTHING else UNKNOWN


def ask(what, state=STATE, take_s=TAKE_S, done_s=DONE_S):
    """Hands the request to the app and returns its answer."""
    os.makedirs(state, exist_ok=True)
    request, result = os.path.join(state, "phone.request"), os.path.join(state, "phone.result")
    ident = uuid.uuid4().hex
    tmp = "%s.%s.tmp" % (request, ident)
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump({"id": ident, "what": what}, f)
    try:
        while True:
            try:
                os.link(tmp, request)  # unlike a rename, never overwrites
                break
            except FileExistsError:
                try:
                    if time.time() - os.path.getmtime(request) < STALE_S:
                        return BUSY
                    os.remove(request)
                except FileNotFoundError:
                    pass  # gone meanwhile
    finally:
        os.remove(tmp)
    end = time.monotonic() + take_s
    while os.path.exists(request) and time.monotonic() < end:
        time.sleep(0.05)
    try:
        os.remove(request)
        return NOT_RUNNING
    except FileNotFoundError:
        pass  # taken
    end = time.monotonic() + done_s
    while time.monotonic() < end:
        try:
            with open(result, encoding="utf-8") as f:
                answer = json.load(f)
            if answer["id"] == ident:
                return answer["text"]
        except (OSError, ValueError):
            pass  # not there yet
        time.sleep(0.1)
    return STILL_WORKING


def answer(command, rows, state=STATE, take_s=TAKE_S, done_s=DONE_S):
    what, reply = choose(command, labelled(rows))
    return reply if what is None else ask(what, state, take_s, done_s)


if __name__ == "__main__":
    try:
        sys.stdout.reconfigure(encoding="utf-8")  # an SSH login may not say which it uses
        command = os.environ.get("SSH_ORIGINAL_COMMAND")
        print(answer(" ".join(sys.argv[1:]) if command is None else command, ready_rows()))
    except Exception:
        print("Something went wrong. Nothing may have been cleared.")
        sys.exit(1)
