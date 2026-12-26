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

## From the keyboard

Press Command + Option + S anywhere to open the menu, let go, then press the number beside a session (1 to 9). No Return needed. Press Command + Option + S again, or Escape, to close it. Numbers run from the top of the menu down, so they change as sessions change. The number keys type normally whenever the menu is closed.

If the icon is tucked away by a full menu bar, the list opens near the top of the screen instead.

## Updates

It updates shortly after a session changes, and every 10 seconds as a backup. While the menu is open, nothing in it moves.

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

To see whether the folders were found and how many open sessions are listed:

    /usr/bin/python3 -I plugin/sessions.10s.py --check

## Logs

Names, status changes and key presses of the hotkey only, never message text. From the project folder:

    tail -n 50 logs/app.log
    tail -n 50 logs/sessions.log
