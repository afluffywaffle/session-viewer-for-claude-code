"""Run: /usr/bin/python3 tests/test_plugin.py  (never opens or focuses a window)"""
import importlib.util, json, os, subprocess, sys, tempfile, threading, time, unittest

PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "plugin", "sessions.10s.py")
spec = importlib.util.spec_from_file_location("sessions", PATH)
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
spec = importlib.util.spec_from_file_location("phone", os.path.join(os.path.dirname(PATH), "phone.py"))
phone = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phone)


def session(name, sid, tty="ttys001", group="clear", project="shop"):
    return {"name": name, "sid": sid, "tty": tty, "group": group, "project": project}


def msg(kind, *blocks, **extra):
    return json.dumps(dict({"type": kind, "message": {"content": list(blocks)}}, **extra))


def text(s):
    return {"type": "text", "text": s}


ASK = {"type": "tool_use", "id": "a1", "name": "AskUserQuestion", "input": {"questions": [{"question": "Red or blue?"}]}}
ANSWER = {"type": "tool_result", "tool_use_id": "a1", "content": "blue"}


class Tests(unittest.TestCase):
    def group(self, status, lines, age=60):
        picker, last, _ = p.scan(lines)
        return p.classify(status, age, picker, last)

    def test_open_picker_needs_you_even_when_busy(self):
        self.assertEqual(self.group("busy", [msg("assistant", ASK)]), ("needs", "Red or blue?"))

    def test_answered_picker_is_working(self):
        self.assertEqual(self.group("busy", [msg("assistant", ASK), msg("user", ANSWER)])[0], "working")

    def test_tag_without_question_mark(self):
        for line in ("❓ Waiting on you: the page colour", "**❓ Waiting on you:** the page colour"):
            self.assertEqual(self.group("idle", [msg("assistant", text("Done.\n\n" + line))]),
                             ("needs", "the page colour"))

    def test_final_question_mark_in_bold(self):
        self.assertEqual(self.group("idle", [msg("assistant", text("Hi.\n**Same as before?**"))])[1], "Same as before?")

    def test_earlier_question_mark_is_not_a_question(self):
        self.assertEqual(self.group("idle", [msg("assistant", text("Why? Because.\nNothing needed."))])[0], "finished")

    def test_untagged_wording_is_never_ready_to_clear(self):
        big = "**📏 150k. A good time to clear.**"
        for line, want in (
                (big, ("finished", "")),
                ("Next: the shop page · 📏 154k · safe to clear", ("finished", "")),
                ("**Yes, it's safe to clear.** All committed.", ("finished", "")),
                ("You should clear: it is big", ("finished", "")),
                ("Same colour?\n\n" + big, ("needs", "Same colour?"))):
            with self.subTest(line):
                self.assertEqual(self.group("idle", [msg("assistant", text("Done.\n" + line))]), want)

    def test_tagged_last_line(self):
        for line, want in (
                ("🧹 Should clear: job limit reached · built it", ("clear", "should clear")),
                ("**🧹 Should clear:** built it", ("clear", "should clear")),
                ("> _🧹 Should clear: built it_", ("clear", "should clear")),
                ("🧹 Should clear: size · built the page · tests next · 📏 154k", ("clear", "should clear (154k)")),
                ("🧹 Should clear: size · who is next?\n", ("clear", "should clear")),
                ("🧹 Should clear: size\nOne more thing.", ("finished", "")),
                ("- 🧹 Should clear: Shop Gate", ("finished", "")),
                ("❓ Waiting on you: which colour\n🧹 Should clear: size", ("needs", "which colour")),
                ("✅ Safe to clear: built it · you are next", ("finished", "")),
                ("**✅ Safe to clear:** built it", ("finished", "")),
                ("✅ Safe to clear: built it · 📏 154k", ("finished", "")),
                ("✅ Safe to clear: fixed the bug · who is next?", ("finished", "")),
                ("⏳ Not safe to clear: page not saved", ("finished", "")),
                ("⏳ Not safe to clear: page not saved · 📏 154k", ("finished", "")),
                ("Safe to clear once saved.\n⏳ Not safe to clear: page not saved", ("finished", "")),
                ("✅ Safe to clear: built it\nOne more thing.", ("finished", "")),
                ("- ✅ Safe to clear: Shop Gate", ("finished", "")),
                ("📏 154k\n❓ Waiting on you: which colour", ("needs", "which colour")),
                ("❓ Waiting on you: which colour\n✅ Safe to clear: built it", ("needs", "which colour"))):
            with self.subTest(line):
                self.assertEqual(self.group("idle", [msg("assistant", text("Done.\n" + line))]), want)
        self.assertEqual(self.group("shell", [msg("assistant", text("🧹 Should clear: size"))])[0], "working")

    def test_old_idle(self):
        self.assertEqual(self.group("idle", [msg("assistant", text("Done."))], age=99999)[0], "idle")

    def test_user_reply_clears_question_but_command_echo_does_not(self):
        q = msg("assistant", text("Ready?"))
        self.assertEqual(self.group("idle", [q, msg("user", text("yes"))])[0], "finished")
        self.assertEqual(self.group("idle", [q, msg("user", text("<command-name>/model"))])[0], "needs")
        self.assertEqual(self.group("idle", [q, msg("user", text("<task-notification>\n<task-id>a1"))])[0], "needs")

    def test_question_stays_open_when_another_session_writes(self):
        q = msg("assistant", text("Done.\n❓ Waiting on you: install it?"))
        peer = msg("user", text("Another Claude session sent a message: hello"), isMeta=True, origin={"kind": "peer"})
        done = msg("assistant", text("Told the Gate.\n🧹 Should clear: size · all filed"))
        echo = msg("user", text("<command-name>/model</command-name>"))
        typed = msg("user", text("<command-message>go</command-message>"), origin={"kind": "human"})
        yes = msg("user", text("yes"), origin={"kind": "human"})
        for lines, want in (([done], False), ([q], True), ([q, peer, done], True), ([q, echo, done], True),
                            ([q, typed, done], False), ([q, yes, done], False), ([q, yes, done, peer, done], False)):
            with self.subTest(lines):
                self.assertEqual(p.unanswered(lines), want)
        self.assertEqual(self.group("idle", [q, peer, done])[0], "clear")  # why the app needs to be told

    def test_only_a_question_counts_as_asking(self):
        self.assertTrue(p.is_asking("needs", "idle", None, None))  # also how a failed loop check ends
        self.assertFalse(p.is_asking("needs", "busy", "Red or blue?", None))
        self.assertFalse(p.is_asking("needs", "waiting", None, None))
        self.assertFalse(p.is_asking("finished", "idle", None, None))

    def test_last_line_code(self):
        code = lambda s: p.last_line("Hi.\n" + s)[0]
        a = "🧹 Should clear: size · built page 4 · 📏 154k"
        self.assertEqual(code(a), code("🧹 Should clear: size · built page 4 · 📏 203k"))
        self.assertNotEqual(code(a), code(a.replace("page 4", "page 5")))
        self.assertFalse(p.last_line(a)[1])
        self.assertTrue(p.last_line("Hi.\n🧹 Should clear: Loop check passed · graded")[1])
        self.assertFalse(p.last_line("loop check passed\n" + a)[1])

    def test_sidechain_ignored(self):
        self.assertEqual(self.group("idle", [msg("assistant", text("Ready?"), isSidechain=True)])[0], "finished")

    def test_row_cannot_be_injected(self):
        r = {"name": 'x | bash=/bin/evil "', "detail": "a\n--b | href=http://z", "cwd": "", "age": 5, "tty": "ttys001; rm"}
        out = p.row(r)
        self.assertEqual(out.count("|"), 1)
        self.assertNotIn("\n", out)
        self.assertNotIn("param2", out)

    def test_numbers_stop_at_nine_and_no_shortcut_competes_with_the_app(self):
        rows = [{"name": "s%d" % i, "detail": "", "cwd": "", "age": i, "tty": "ttys001", "group": "working"}
                for i in range(11)]
        lines = p.render(rows).splitlines()
        self.assertTrue(any(l.startswith("9  s8") for l in lines))
        self.assertTrue(any(l.startswith("s9") for l in lines))
        self.assertFalse(any("shortcut=" in l for l in lines))

    def test_claude_folders(self):
        default = [os.path.join(p.HOME, ".claude")]
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "config.json")
            self.assertEqual(p.claude_folders(path), default)
            for body, want in (('{"claude_folders": ["~/.claude-work/", "/x/y"]}', [p.HOME + "/.claude-work", "/x/y"]),
                               ('{"claude_folders": []}', default), ('{"claude_folders": ["relative", 3]}', default),
                               ('[]', default), ('{broken', default)):
                with open(path, "w") as f:
                    f.write(body)
                self.assertEqual(p.claude_folders(path), want)

    def test_nothing_is_logged_unless_turned_on(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "config.json")
            self.assertFalse(p.logging_on(path))
            for body, want in (('{"log": true}', True), ('{"log": false}', False), ('{"log": "yes"}', False),
                               ('{"types": []}', False), ('[]', False), ('{broken', False)):
                with self.subTest(body):
                    with open(path, "w") as f:
                        f.write(body)
                    self.assertEqual(p.logging_on(path), want)

    def test_session_types(self):
        default = [(t[0], t) for t in p.TYPES]
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "config.json")
            self.assertEqual(p.session_types(path), default)
            for body, want in (('{"types": ["Frontend", ["Docs", "Writer"]]}', [("Frontend", ["Frontend"]), ("Docs", ["Docs", "Writer"])]),
                               ('{"types": ["Docs", 3, [], "", [4]]}', [("Docs", ["Docs"])]),
                               ('{"types": []}', default), ('{"types": "Docs"}', default),
                               ('{"claude_folders": ["/x"]}', default), ('{broken', default)):
                with self.subTest(body):
                    with open(path, "w") as f:
                        f.write(body)
                    self.assertEqual(p.session_types(path), want)

    def test_type_is_the_end_of_the_name(self):
        types = [("Review", ["Review"]), ("Code Review", ["Code Review"]), ("Design", ["Design", "Designer"])]
        for name, want in (("Shop Designer", ("Design", "Shop")), ("shop design", ("Design", "shop")),
                           ("Shop - Review", ("Review", "Shop")), ("Shop Code Review", ("Code Review", "Shop")),
                           ("Design", ("Design", "")), ("Design the shop", ("Other", "")),
                           ("Shop Redesign", ("Other", "")), ("", ("Other", ""))):
            with self.subTest(name):
                self.assertEqual(p.split_name(name, types), want)

    def test_project_heading(self):
        rows = [{"name": n, "cwd": c} for n, c in (
            ("Shop Gate", "/w/shop-app"), ("Shop Design", "/w/shop-app"), ("Shöp Reviewer", "/w/shop-app"),
            ("Fix the login", "/w/shop-app"), ("Blog Gate", "/w/my-blog"), ("Odd one", ""))]
        p.add_type_and_project(rows, p.session_types("/nonexistent"))
        self.assertEqual([r["project"] for r in rows], ["Shop"] * 4 + ["my-blog", "Other"])
        self.assertEqual([r["typeOrder"] for r in rows], [0, 3, 2, 6, 0, 6])

    def test_resume_command(self):
        with tempfile.TemporaryDirectory() as d:
            project, folder = os.path.join(d, "shop"), os.path.join(d, "claude")
            os.makedirs(os.path.join(project, "scripts"))
            os.makedirs(os.path.join(folder, "commands"))
            self.assertEqual(p.resume_command("Shop Gate", project, folder), "")  # no script, no /resumeproject
            with open(os.path.join(project, "scripts", "open-sessions.sh"), "w", encoding="utf-8") as f:
                f.write('# "1|old|Shop Gate|/old|opus"\n'
                        'THREADS=(\n  "1|gate|Shop Gate|/gate|opus|high|Shop"\n'
                        '  "1|help|Shop Research|NOTES.md|/resume research|sonnet||Shop"  # a file before the command\n'
                        '  "1|a|Shop A|/a|x" "1|b|Shop B|/b|x"\n'
                        '  "1|bad|Shop Bad|/gate; $(rm)|opus"\n  "1|none|Shop None|-|-"\n'
                        '  "docs|Shop Writer|NOTES.md|opus|"  # another layout, no command\n)\n')
            for name, want in (("Shop Gate", "/gate"), ("shöp gate", "/gate"), ("Sho\u0308p Gate", "/gate"),
                               ("Shop Research", "/resume research"), ("Shop B", "/b"),
                               ("Shop Bad", ""), ("Shop None", ""), ("Shop", ""), ("", "")):
                with self.subTest(name):
                    self.assertEqual(p.resume_command(name, project, folder), want)
            with open(os.path.join(folder, "commands", "resumeproject.md"), "w") as f:
                f.write("x")
            self.assertEqual(p.resume_command("Fix the login", project, folder), "/resumeproject")
            for name, want in (("Shop Gate", "/gate"), ("Shop Bad", ""), ("Shop None", ""), ("Shop Writer", ""),
                               ("", "/resumeproject")):  # listed: never the general one
                self.assertEqual(p.resume_command(name, project, folder), want)
            os.chmod(os.path.join(project, "scripts", "open-sessions.sh"), 0)
            self.assertEqual(p.resume_command("Shop Gate", project, folder), "")  # unreadable: no error, no guess

    def test_phone_list_and_choosing(self):
        ready = phone.labelled([session("Shop Gate", "a"), session("Busy", "b", group="working"),
                                session("No window", "c", tty="??"), session("Blog Design", "d", "ttys002")])
        self.assertEqual(ready, [("Shop Gate", "a"), ("Blog Design", "d")])
        for command in ("", "list", " list\n"):
            self.assertEqual(phone.choose(command, ready), (None, "Clear all (2)\nShop Gate\nBlog Design"))
        self.assertEqual(phone.choose("list", []), (None, "Nothing is ready to clear"))
        for command in ("clear all", "Clear All", "Clear all (2)", "clear all (7)\n"):
            self.assertEqual(phone.choose(command, ready)[0], "all")
        self.assertEqual(phone.choose("Blog Design", ready)[0], "d")
        self.assertEqual(phone.choose("Nothing is ready to clear", ready), (None, "Nothing is ready to clear"))

    def test_phone_duplicate_names(self):
        ready = phone.labelled([session("Gate", "a", "ttys001", project="shop"),
                                session("Gate", "b", "ttys002", project="blog"),
                                session("Fix", "c", "ttys004"), session("Fix", "d", "ttys003")])
        self.assertEqual(ready, [("Gate (shop)", "a"), ("Gate (blog)", "b"), ("Fix (shop) 4", "c"), ("Fix (shop) 3", "d")])

    def test_phone_suffix_stays_with_the_tab(self):
        rows = [session("Fix", "a", "ttys002"), session("Fix", "b", "ttys005"), session("Fix", "c", "ttys012")]
        before = phone.labelled(rows)
        self.assertEqual(before, [("Fix (shop) 2", "a"), ("Fix (shop) 5", "b"), ("Fix (shop) 12", "c")])
        self.assertEqual(phone.labelled(rows[1:]), before[1:])  # one gone: the others keep their names
        self.assertEqual(phone.choose("Fix (shop) 2", phone.labelled(rows[1:])), (None, phone.UNKNOWN))

    def test_phone_names_that_read_as_commands(self):
        names = ["list", "Clear All", "Clear all (3)", "Nothing is ready to CLEAR", "listing"]
        ready = phone.labelled([session(n, str(i), "ttys00%d" % i) for i, n in enumerate(names, 1)])
        self.assertEqual([label for label, _ in ready],
                         ["list 1", "Clear All 2", "Clear all (3) 3", "Nothing is ready to CLEAR 4", "listing"])
        for label, sid in ready:
            self.assertEqual(phone.choose(label, ready)[0], sid)
        self.assertEqual(phone.choose("clear all", ready)[0], "all")
        self.assertIsNone(phone.choose("list", ready)[0])

    def test_phone_labels_are_all_different(self):
        rows = [session("Gate", "a", "ttys001"), session("Gate", "b", "ttys002", project="blog"),
                session("Gate (shop)", "c", "ttys003")]
        self.assertEqual(phone.labelled(rows),
                         [("Gate (shop) 1", "a"), ("Gate (blog)", "b"), ("Gate (shop) 3", "c")])
        rows.append(session("Gate (shop) 3", "d", "ttys004"))  # a name that is also a suffixed label
        labels = [label for label, _ in phone.labelled(rows)]
        self.assertEqual(len(set(labels)), 4, labels)
        shared = phone.labelled([session("Fix", "a" * 36, "ttys001"), session("Fix", "b" * 36, "ttys001")])
        self.assertEqual(shared, [("Fix (shop) 1 aaaaaaaa", "a" * 36), ("Fix (shop) 1 bbbbbbbb", "b" * 36)])

    def test_phone_waiting_request_is_not_overwritten(self):
        with tempfile.TemporaryDirectory() as d:
            request = os.path.join(d, "phone.request")
            with open(request, "w", encoding="utf-8") as f:
                f.write("first")
            self.assertEqual(phone.ask("all", d, 0.1, 0.1), "Another request is waiting. Try again in a moment.")
            with open(request, encoding="utf-8") as f:
                self.assertEqual(f.read(), "first")
            self.assertEqual(os.listdir(d), ["phone.request"])
            os.utime(request, (time.time() - 20,) * 2)  # left behind: replaced, and not taken here either
            self.assertEqual(phone.ask("all", d, 0.1, 0.1), phone.NOT_RUNNING)
            self.assertEqual(os.listdir(d), [])

    def test_phone_unknown_text_requests_nothing(self):
        rows = [session("Shop Gate", "a")]
        with tempfile.TemporaryDirectory() as d:
            state = os.path.join(d, "state")
            for command in ("shop gate", "Shop Gate; rm -rf ~", "clear all && ls", "clear all\nls", "$(reboot)",
                            "`id`", "Shop Gate | sh", "../../etc/passwd", "a", "Clear all (x)"):
                with self.subTest(command):
                    self.assertEqual(phone.answer(command, rows, state, 0, 0),
                                     "No ready session has that name. Nothing was cleared.")
                    self.assertFalse(os.path.exists(state))

    def test_phone_request_is_answered_by_the_app(self):
        with tempfile.TemporaryDirectory() as d:
            request, taken = os.path.join(d, "phone.request"), []

            def app():
                end = time.monotonic() + 5
                while not os.path.exists(request) and time.monotonic() < end:
                    time.sleep(0.01)
                with open(request, encoding="utf-8") as f:
                    taken.append(json.load(f))
                os.remove(request)
                with open(os.path.join(d, "result.tmp"), "w", encoding="utf-8") as f:
                    json.dump({"id": taken[0]["id"], "text": "Cleared 1 session"}, f)
                os.replace(os.path.join(d, "result.tmp"), os.path.join(d, "phone.result"))

            thread = threading.Thread(target=app)
            thread.start()
            self.assertEqual(phone.answer("Shop Gate", [session("Shop Gate", "a")], d, 5, 5), "Cleared 1 session")
            thread.join()
            self.assertEqual(taken[0]["what"], "a")
            self.assertEqual(os.listdir(d), ["phone.result"])

    def test_phone_request_not_taken_is_removed(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(phone.ask("all", d, 0.1, 0.1),
                             "Session Viewer isn't running on the Mac. Nothing was cleared.")
            self.assertEqual(os.listdir(d), [])

    def save_usage(self, folder, rate_limits, active=1000, args=()):
        """Runs plugin/save_usage.py as a status line would. Returns what it printed and what is saved."""
        session = os.path.join(folder, "projects", "shop", "a.jsonl")
        os.makedirs(os.path.dirname(session), exist_ok=True)
        open(session, "a").close()
        os.utime(session, (active, active))
        out = subprocess.run([sys.executable, "-I", os.path.join(os.path.dirname(PATH), "save_usage.py"), *args], text=True,
                             input=json.dumps({"transcript_path": session, "rate_limits": rate_limits}), capture_output=True)
        self.assertEqual(out.stderr, "")
        try:
            with open(os.path.join(folder, "usage-limits.json")) as f:
                return out.stdout.strip(), json.load(f)
        except FileNotFoundError:
            return out.stdout.strip(), None

    def test_usage_is_saved_beside_the_sessions(self):
        week, five = {"used_percentage": 61.6, "resets_at": 5000}, {"used_percentage": 29, "resets_at": 4000}
        with tempfile.TemporaryDirectory() as d:
            said, saved = self.save_usage(d, {"seven_day": dict(week, extra="x"), "five_hour": five, "other": 1})
            self.assertEqual(said, "Week 62% used · 5 hours 29% used")
            self.assertEqual(saved, {"five_hour": five, "seven_day": week, "at": 1000})
            self.assertEqual(sorted(os.listdir(d)), ["projects", "usage-limits.json"])
            self.assertEqual(self.save_usage(d, {"seven_day": week}, args=["--quiet"])[0], "")

    def test_an_idle_session_does_not_replace_newer_usage(self):
        with tempfile.TemporaryDirectory() as d:
            self.save_usage(d, {"seven_day": {"used_percentage": 80}}, active=2000)
            _, saved = self.save_usage(d, {"seven_day": {"used_percentage": 5}}, active=1000)
            self.assertEqual(saved["seven_day"]["used_percentage"], 80)

    def test_no_usage_given_saves_nothing(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(self.save_usage(d, None), ("", None))


if __name__ == "__main__":
    unittest.main()
