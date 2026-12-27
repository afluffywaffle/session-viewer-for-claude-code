# Session Viewer

Shows every open Claude Code terminal session in the menu bar.

## What you see

In the menu bar, each symbol has a count beside it: a question mark in a circle for sessions that need you, an hourglass for working, a tick in a circle for just finished, an archive box for ready to clear. Groups with nothing in them are left out. A moon means nothing is going on; a warning triangle means the sessions couldn't be read. The symbols match the colour of your other menu bar icons. Hover for the same thing in words.

Click it for the names:

- **Needs you**: a picker is open, or the last reply ended with a question. The question is shown beside the name; hover for more of it.
- **Ready to clear**: the last reply ended with `🧹 Should clear: …`: the session has grown big or reached its job limit, and everything is saved. If the line gives the session's size, it is shown too, such as "(154k)". A session with a question stays under Needs you.
- **Just finished**: stopped within the last 30 minutes, with no question. This includes sessions ending with `✅ Safe to clear: …` (nothing would be lost, but no need to clear) or `⏳ Not safe to clear: …`.
- **Working**: busy now, or a background command is still running.
- **Idle a while**: everything else, in a submenu.

The time beside each name is how long it has been in that state. Click a name to bring its Terminal window to the front. macOS asks once to let Session Viewer control Terminal.

## Sorting

Choose **Sort by** near the bottom of the menu. The menu closes, and the new order is there the next time you open it. Your choice is remembered.

- **Status**: the groups above, newest first in each.
- **Type**: what the session is for, read from the end of its name. "Shop Design" is a Design session. Names that don't end in a type go under "Other", at the bottom.
- **Project**: sessions in the same folder, in alphabetical order. The heading is the name they share ("Shop" for "Shop Design" and "Shop Reviewer") if at least two do, otherwise the folder's name.

With Type or Project, each session has its status symbol beside it, and you can choose the order inside each group:

- **Needs you first**: then ready to clear, just finished and working.
- **By name**: alphabetical. As names start with the project, this sorts a type by project.

Idle sessions stay in their submenu whichever you choose.

### Your own types

The built-in types are Gate, Implementer, Reviewer, Design (or Designer), Research (or Researcher) and Cosigner. To use others, add `types` to `config.json` in the project folder, creating the file if it isn't there:

    { "types": ["Frontend", "Backend", ["Docs", "Writer"]] }

Your list replaces the built-in one, and sets the order of the groups. Entries in inner brackets count as one type, shown under the first name. Capitals don't matter, and a type can be more than one word. It takes effect within about 10 seconds, with no need to reopen the app.

## From the keyboard

Press Command + Option + S anywhere to open the list in a small window with a search box, then let go.

- **Jump:** press the number beside a session, 1 to 9. No Return needed.
- **Search:** type the start of any word in a session's name. `ga` lists every Gate, and `shop ga` just the Shop one. The list is numbered again from 1 as you type, and includes idle sessions. Capitals and accents don't matter.
- **Return** goes to the highlighted session, which is the first one unless you move with the up and down arrows. Clicking a session works too.
- **Escape** clears the search. With nothing typed, it closes the window. Command + Option + S again, or clicking somewhere else, also closes it.

Numbers always jump, so you can't search for a digit. The window uses the order chosen in **Sort by**.

To choose where the window appears, click the menu bar icon and choose **Search opens**: in the middle of the screen, or under the menu bar icon. If a full menu bar hides the icon, it opens at the top centre instead. Your choice is remembered.

Clicking the menu bar icon opens the menu, where 1 to 9 work as well. Sort by, Search opens, Open at Login and Quit are only there.

## Updates

It updates shortly after a session changes, and every 10 seconds as a backup. While the menu or the search window is open, nothing in it moves unless you type.

## How replies are read

Checked in this order:

1. A line starting `❓ Waiting on you:` means it needs you.
2. A last line starting `🧹 Should clear:` means ready to clear. One starting `✅ Safe to clear:` or `⏳ Not safe to clear:` shows as just finished. Only the start of the line counts, so the rest can say anything.
3. With none of these, a last line ending with a question mark means it needs you.
4. Anything else shows as just finished.

## Not shown

Terminal windows that aren't running Claude Code. Sessions in other terminal apps are listed, but can't be jumped to.

## Install

Run `./build.sh`, then open `build/Session Viewer.app`. Choose **Open at Login** in its menu to start it with the Mac. After a rebuild, quit and reopen it; macOS may ask about Terminal again.

## If Claude Code's folder isn't the usual one

The app looks in `~/.claude`. To use another folder, or several, create `config.json` in the project folder, then quit and reopen the app:

    { "claude_folders": ["~/.claude", "~/.claude-work"] }

To see whether the folders were found, how many open sessions are listed, and which types are in use:

    /usr/bin/python3 -I plugin/sessions.10s.py --check

## Logs

The [README](../README.md#this-app-keeps-a-log) lists everything they save and how to turn them off. Never message text, and never which letters you type. From the project folder:

    tail -n 50 logs/app.log
    tail -n 50 logs/sessions.log
