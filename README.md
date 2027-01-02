# Session Viewer for Claude Code

A small Mac menu bar app that shows which of your Claude Code sessions needs you.

**It works with Claude Code only.** Sessions in other AI tools, such as Codex or Gemini CLI, won't show up. This is an independent project, not made by or connected with Anthropic.

**It's made for Apple's Terminal app.** Sessions in other terminal apps are listed too, but picking one can't bring its window forward.

If you keep several Claude Code sessions open in Terminal, it's easy to miss the one that stopped to ask you something. Session Viewer lists them all in one menu, sorted by who has the next move.

- **Needs you**: it asked you a question, and the question is shown
- **Ready to clear**: it's done, everything is saved, and it's time to start fresh
- **Just finished**: it stopped in the last 30 minutes
- **Working**: it's still busy
- **Idle a while**: everything else

Press **Command + Option + S** anywhere, then the number shown beside a session, and its window comes to the front. Or type the start of any word in its name first: `ga` lists everything called Gate, numbered from 1.

## It can also clear and resume sessions

Nothing here happens until you press the keys for it or set it up. Clearing types into your Terminal: `/clear`, then the command that picks the work up again. [How it all works](docs/USAGE.md#clearing-a-session).

- **One session, or all of them:** hold Option and press the number of a session that's **Ready to clear**, or 0 for all of them.
- **By itself (auto-clear):** off until you turn it on. You choose which sessions, and how many times each may be cleared before it has to stop and check that it isn't going in circles. A session that has asked you something is left alone. **Resumed sessions go on working, and using your Claude plan, while you're away,** so start with a low number.
- **From your iPhone:** a button you make in Apple's Shortcuts app, over SSH.
- **Reopen a project:** runs a script of yours that opens all of a project's sessions.

Auto-clear and reopening need a script you write for each project: [what it has to do](docs/USAGE.md#reopening-a-project), and [how it lists its sessions](docs/USAGE.md#clearing-a-session), under "Which resume command".

## It can show how much of your plan is used

On a Claude Pro, Max or Ultra plan, the menu can say how much of your week and your current 5 hours is used, and when each resets. You can switch it to show what's left, and put the percentage in the menu bar. It needs a small script added to Claude Code's status line (the line at the bottom of each session): [how to set it up](docs/USAGE.md#setting-it-up).

**The percentages come from Claude Code itself, but they can be out of date or slightly off.** They only update when Claude replies on this Mac, so what you use on the web, your phone or another computer is missing until then. If they disagree with `/usage`, trust `/usage`. [Where it can be wrong](docs/USAGE.md#when-the-number-can-be-wrong).

## This app can keep a log

The code includes logging. **It's off unless you turn it on.** It's there to find out what went wrong when something doesn't work. **It is not a key logger**: even when it's on, it never records which letters you type, or any key you press in another app, apart from its own shortcut. The logs are plain text files in the app's `logs` folder on your Mac, and nothing is sent anywhere.

**To turn it on,** add `"log": true` to `config.json` in this folder, creating the file if it isn't there:

    { "log": true }

It counts straight away, with no need to restart. **To turn it off again,** take that out or change it to `false`. You can delete the files in `logs` at any time.

**What is saved while it's on, each with the date and time:**

- `logs/sessions.log`
  - the name of each session, and when its status changes, such as from Working to Needs you
  - how many sessions there are, and how long reading them took
  - errors, such as a session file that couldn't be read
- `logs/app.log`
  - when the app starts or is restarted, and whether its shortcut could be set up
  - when you press Command + Option + S
  - when the menu or the search window opens or closes, how many rows it had, and where the search window was on the screen
  - in the search window: each press of the up or down arrow and the row it landed on, how you closed it, and **how many** letters were in the search box, never which ones. Also when the Option key is held or let go there, and Option + a number that did nothing
  - which Terminal window you went to (its number, such as `ttys003`), and whether that worked
  - each session it cleared: its Terminal number, the commands the app typed into it (such as `/clear`), and how it went
  - each project you reopened, added to the list or took off it: its name and how it went. After reopening, also **which app** you came from, as it takes you back there, and which one was in front by then
  - changes to its settings: sorting, where the search window opens, what plan usage shows, and Open at Login
  - how many sessions it found, how long that took, and errors
  - how much of your Claude plan is used, as percentages, and how old that reading was (lines marked `[USAGE]`)
  - requests to clear that came from a phone (lines marked `[PHONE]`): whether it was for one session or all, how it went, and how long it took
  - auto-clear (lines marked `[AUTO]`): changes to its settings with the path of the project's script, each session it cleared or had check with its Reviewer, its project and type, why, and how it went
- `logs/reopen.log`
  - the path of each project script it ran, how that ended, and **everything the script printed**

**What is never saved:** what you type in the search box, your messages, Claude's replies, or the question shown in the list.

**Which versions:** it's off by default from the version of December 30, 2026. **In the versions before that, starting with the first on December 26, 2026, it was always on.** If you used one of those, their logs are still in `logs`; delete them if you like.

**To see it,** open the files in `logs`. `sessions.log` and `app.log` start again at about 500 KB, keeping one older copy; `reopen.log` grows until you delete it.

## Sort by status, type or project

**Sort by** in the menu changes how sessions are grouped:

- **Status**: the groups above
- **Type**: what each session is for, such as Design or Reviewer
- **Project**: the folder each session is in

Type is read from the end of the session's name, so name your sessions **project first, then type** (`/rename Shop Design` in Claude Code). With "Shop Design", "Blog Design" and "Shop Reviewer" open, sorting by type shows:

    Design (2)
      1  Blog Design: which header do you prefer?
      2  Shop Design
    Reviewer (1)
      3  Shop Reviewer

Sorting by project puts the two Shop sessions together instead. Inside each group, choose **Needs you first** or **By name**.

**Use your own types.** The built-in ones are Gate, Implementer, Reviewer, Design, Research and Cosigner. To replace them, list yours in a file called `config.json` in this folder, in the order you want to see them:

    { "types": ["Frontend", "Backend", ["Docs", "Writer"]] }

The last entry puts sessions ending in "Docs" or "Writer" together under "Docs". Or ask Claude, in this folder: *"Set my session types to Frontend, Backend and Docs."* Sessions that don't end in one of your types go under "Other".

## What you need

- macOS 14 or later (so far only tried on macOS 27 with Apple silicon)
- Claude Code, running in a terminal
- Apple's command line tools. If you don't have them, run `xcode-select --install`

Jumping to a window works only with Apple's own **Terminal** app. Sessions in other terminal apps are listed, but can't be jumped to.

## Install

**The easy way: let Claude do it.** In Terminal:

    git clone https://github.com/afluffywaffle/session-viewer-for-claude-code.git
    cd session-viewer-for-claude-code
    claude

Then say: *"Read docs/CLAUDE_CODE_SETUP.md and set this up for me."* Claude finds where your sessions are kept, builds the app, checks that it can see them, and opens it. It also offers to add the reply rules that turn on **Ready to clear**, and asks before adding them.

Claude is told to list its steps first and offer a **dry run**, which looks at everything and changes nothing. Then it waits for your yes before the real setup, and explains each step as it goes. Wary of downloaded instructions? The setup file starts with everything that gets read or changed, and a way to have Claude check it all before anything runs.

**By hand:** after the first two lines above, run:

    ./build.sh
    open "build/Session Viewer.app"

For the reply rules, or if you've moved Claude Code's folder, see [docs/CLAUDE_CODE_SETUP.md](docs/CLAUDE_CODE_SETUP.md).

Either way, keep the folder where it is afterwards, because the app runs from inside it. To start it with your Mac, choose **Open at Login** in its menu.

The first time you jump to a window, macOS asks whether Session Viewer may control Terminal. It needs that to bring the window forward. If you say no, the list still works, but jumping doesn't. It doesn't need Accessibility, Screen Recording or Full Disk Access. [What each permission allows](docs/CLAUDE_CODE_SETUP.md#what-macos-will-ask-you-to-allow).

## Privacy

The app reads Claude Code's own files on your Mac (normally in `~/.claude`), and never changes them. If you set up plan usage, a script adds one small file there, `usage-limits.json`, holding two percentages and some times. What the app reads includes the recent part of each open session's conversation, which is how it finds the question to show you. It has no network code, so it sends nothing anywhere. If you set up the iPhone button, your phone signs in to your Mac and gets the names of the sessions ready to clear, and how clearing them went. It can keep a log on your Mac, but only if you turn that on: [what it would save](#this-app-can-keep-a-log).

## Good to know

- It relies on files Claude Code keeps for itself, which aren't an official format. A Claude Code update could break it.
- A session waiting for a permission prompt may show as Working.

More detail is in [docs/USAGE.md](docs/USAGE.md).

## Make it yours

Change it, branch off it, share your version. It's under the [MIT licence](LICENSE).

If it saves you some time, you can [leave a tip on Ko-fi](https://ko-fi.com/afluffywaffle). Thank you!
