"""Run: /usr/bin/python3 tests/test_plugin.py  (never opens or focuses a window)"""
import importlib.util, json, os, tempfile, unittest

PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "plugin", "sessions.10s.py")
spec = importlib.util.spec_from_file_location("sessions", PATH)
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)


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
        for line in ("❓ Waiting on you: the Exit buttons", "**❓ Waiting on you:** the Exit buttons"):
            self.assertEqual(self.group("idle", [msg("assistant", text("Done.\n\n" + line))]),
                             ("needs", "the Exit buttons"))

    def test_final_question_mark_in_bold(self):
        self.assertEqual(self.group("idle", [msg("assistant", text("Hi.\n**Same as before?**"))])[1], "Same as before?")

    def test_earlier_question_mark_is_not_a_question(self):
        self.assertEqual(self.group("idle", [msg("assistant", text("Why? Because.\nNothing needed."))])[0], "finished")

    def test_untagged_wording_is_never_ready_to_clear(self):
        big = "**📏 This session is at 201k. Good moment to hand off and clear.**"
        for line, want in (
                (big, ("finished", "")),
                ("Next: Gate · 📏 154k · all filed, safe to clear", ("finished", "")),
                ("**Yes, it's safe to clear.** All committed.", ("finished", "")),
                ("You should clear: it is big", ("finished", "")),
                ("Same mat?\n\n" + big, ("needs", "Same mat?"))):
            with self.subTest(line):
                self.assertEqual(self.group("idle", [msg("assistant", text("Done.\n" + line))]), want)

    def test_tagged_last_line(self):
        for line, want in (
                ("🧹 Should clear: job limit reached · built it", ("clear", "should clear")),
                ("**🧹 Should clear:** built it", ("clear", "should clear")),
                ("> _🧹 Should clear: built it_", ("clear", "should clear")),
                ("🧹 Should clear: size · cut a 90k file · Gate next · 📏 154k", ("clear", "should clear (154k)")),
                ("🧹 Should clear: size · who is next?\n", ("clear", "should clear")),
                ("🧹 Should clear: size\nOne more thing.", ("finished", "")),
                ("- 🧹 Should clear: Shop Gate", ("finished", "")),
                ("❓ Waiting on you: which mat\n🧹 Should clear: size", ("needs", "which mat")),
                ("✅ Safe to clear: built it · you are next", ("finished", "")),
                ("**✅ Safe to clear:** built it", ("finished", "")),
                ("✅ Safe to clear: built it · 📏 154k", ("finished", "")),
                ("✅ Safe to clear: fixed the bug · who is next?", ("finished", "")),
                ("⏳ Not safe to clear: recipe unfiled", ("finished", "")),
                ("⏳ Not safe to clear: recipe unfiled · 📏 154k", ("finished", "")),
                ("Safe to clear once saved.\n⏳ Not safe to clear: recipe unfiled", ("finished", "")),
                ("✅ Safe to clear: built it\nOne more thing.", ("finished", "")),
                ("- ✅ Safe to clear: Shop Gate", ("finished", "")),
                ("📏 154k\n❓ Waiting on you: which mat", ("needs", "which mat")),
                ("❓ Waiting on you: which mat\n✅ Safe to clear: built it", ("needs", "which mat"))):
            with self.subTest(line):
                self.assertEqual(self.group("idle", [msg("assistant", text("Done.\n" + line))]), want)
        self.assertEqual(self.group("shell", [msg("assistant", text("🧹 Should clear: size"))])[0], "working")

    def test_list_holds_still_after_opening(self):
        with tempfile.TemporaryDirectory() as d:
            f = os.path.join(d, "hold.json")
            self.assertIsNone(p.load(f, 30, 1000))
            p.save(f, "LIST", 1000)
            self.assertEqual(p.load(f, 30, 1029), "LIST")
            self.assertIsNone(p.load(f, 30, 1031))
            self.assertEqual(os.listdir(d), ["hold.json"])

    def test_old_idle(self):
        self.assertEqual(self.group("idle", [msg("assistant", text("Done."))], age=99999)[0], "idle")

    def test_user_reply_clears_question_but_command_echo_does_not(self):
        q = msg("assistant", text("Ready?"))
        self.assertEqual(self.group("idle", [q, msg("user", text("yes"))])[0], "finished")
        self.assertEqual(self.group("idle", [q, msg("user", text("<command-name>/model"))])[0], "needs")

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


if __name__ == "__main__":
    unittest.main()
