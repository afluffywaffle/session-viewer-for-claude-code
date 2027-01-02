# Setup for Claude Code

This is for Claude Code only. Session Viewer can't see sessions in other AI tools.

**If you're a person:** open Claude Code in this folder and say: *"Read docs/CLAUDE_CODE_SETUP.md and set this up for me."*

## Before you run this

You're right to be careful about giving Claude instructions you downloaded. This file is short, so read it first. You can also have Claude check it before anything runs:

> *"Don't run or change anything. Read docs/CLAUDE_CODE_SETUP.md, commands/loopcheck.md, build.sh and the code in app and plugin. Tell me in plain words what they read, change and send, and anything that worries you."*

| | During setup | The app, once it's running |
|---|---|---|
| **Reads** | Your macOS version, whether Apple's tools are installed, any line in your shell startup files that mentions `CLAUDE_CONFIG_DIR`, your `CLAUDE.md` (only if you want the reply rules), and Claude Code's `settings.json` and your status line script (only if you want plan usage). The check in step 3 also reads what the app reads, but shows only counts and folder names | Claude Code's list of open sessions, the recent part of each open session's conversation (to find its last reply or question), the list of running programs (to see which sessions are still open), a project's own `open-sessions.sh`, if it has one (to find each session's resume command), and `usage-limits.json` in Claude Code's folder, if you set up plan usage |
| **Changes** | Files in this folder. Your `CLAUDE.md`, a command called `loopcheck` in Claude Code's folder, and your status line in Claude Code's `settings.json` or your own status line script, each only if you say yes | Its settings and small status files, in this folder. A log there too, only if you turn it on ([what it saves](../README.md#this-app-can-keep-a-log), never message text). How you sort the list, where the search window opens and what plan usage shows, in macOS's own preferences (`local.session-viewer`). Your login items, only if you choose Open at Login. If you set up plan usage, Claude Code runs `plugin/save_usage.py`, which writes `usage-limits.json` in Claude Code's folder |
| **Controls** | Nothing | Terminal, only if you allow it: to bring a window forward, **to type commands into a Claude Code session** when you clear it or have auto-clear on, and to run a project's own script when you reopen it |
| **Sends** | Nothing beyond your normal Claude Code session, which sees what Claude reads during setup | Nothing. It has no network code. Only if you set up the iPhone button, your phone can sign in and get the names of the sessions ready to clear, and how clearing them went |

Session Viewer never needs your password or `sudo`. The one exception is Apple's own installer for the command line tools, which may ask for your password in a macOS window. Never type a password into the Claude chat.

## What macOS will ask you to allow

| Permission | When | Why | If you say no |
|---|---|---|---|
| **Control Terminal** (listed under Automation) | The first time you jump to a window or clear a session | To find the right Terminal window, bring it forward, and type into it when a session is cleared | The list still works, but jumping and clearing don't |
| **Open at Login** | Only if you choose it in the app's menu | To start with your Mac | You open the app yourself |

Be aware that macOS has no "only bring windows forward" option. Allowing control of Terminal lets an app do anything Terminal can be told to do, including running commands. Session Viewer uses it for these things:

- **Finding and showing windows:** `jump()` in `app/main.swift`. After reopening a project, it also returns you to the window you were in.
- **Typing into a session:** `type()` in `app/main.swift`. It types `/clear`, the session's resume command, or `/loopcheck`, and refuses anything that doesn't start with `/` or has unusual characters in it. This happens only when you clear a session (Option + a number, the clear all row, or your phone if you set that up), or when you have turned auto-clear on for it.
- **Closing the small window** a project's script ran in, once the script has finished. The script itself runs only when you choose the project.

It doesn't need Accessibility, Screen Recording or Full Disk Access. If you're asked for one of those in Session Viewer's name, say no.

You can change your mind in System Settings, under **Privacy & Security > Automation** and **General > Login Items**.

## Steps for Claude

Keep the user informed the whole way:

- **Before you start,** list the steps in plain words, including what you'll read, run and change. Then offer two choices, and wait for an answer: a **dry run** first (recommended), or the real setup.
- **Before each step,** say what you're about to read or run, and why.
- **After each step,** say what you found or changed, with full file paths.
- **Ask first** before changing anything outside this folder, and show the exact text you'll add.
- **Stay within these steps.** If something else seems necessary, explain it and ask.
- **At the end,** list every file you created or changed, and how to undo each one.

### The dry run

This only looks. Don't create or change any file, build, install or open anything.

1. Do the checks in step 1. If Apple's tools are missing, say so and skip number 4 below.
2. Look for the sessions folder as in step 2. If `config.json` would be needed, show its exact contents instead of creating it.
3. Read `build.sh`, `commands/loopcheck.md` and the code in `app` and `plugin`. Say in plain words whether it matches "Before you run this", and point out anything that doesn't.
4. Run `/usr/bin/python3 -I plugin/sessions.10s.py --check`. It only reads, and shows whether the app would see the user's sessions. It checks `~/.claude` unless there's a `config.json`, so say so if theirs is somewhere else.
5. Check whether a copy is already running, as in step 4.
6. If the user is interested in the reply rules, read their `CLAUDE.md` and show the exact text you would add, and where.
7. If they are interested in plan usage, read `settings.json` in Claude Code's folder, and their status line script if there is one. Show what you would add, and where (step 8).

Then report what you found, list every file the real setup would create or change and every permission macOS would ask for, and ask whether to go ahead for real. Yes to the dry run is not yes to the setup.

### 1. Check the Mac

It needs macOS 14 or later (`sw_vers`) and Apple's command line tools (`xcode-select -p`). If the tools are missing, ask the user to run `xcode-select --install`, and wait until it finishes.

### 2. Find where Claude Code keeps its sessions

The usual place is `~/.claude`. Some people move it with the `CLAUDE_CONFIG_DIR` setting, or keep more than one, such as work and personal.

- Run `echo "$CLAUDE_CONFIG_DIR"`, and look for that name in the user's shell startup files (print only the matching lines).
- The right folder has a `sessions` folder inside it. Confirm that before using it.
- If it's only `~/.claude`, go to step 3. No settings file is needed.
- Otherwise, create `config.json` in this folder, listing every one the user wants to see:

```json
{ "claude_folders": ["~/.claude", "~/.claude-work"] }
```

Use full paths, or paths starting with `~/`. If the app is already open, quit and reopen it after changing this file.

### 3. Build it and check it

    ./build.sh
    /usr/bin/python3 -I plugin/sessions.10s.py --check

Every folder should say `found`, and at least one open session should be listed: this one. If a folder says `MISSING`, go back to step 2. If the folders are found but no sessions are listed, tell the user. Their version of Claude Code may store sessions differently.

### 4. Open it

First check whether a copy is already running: `pgrep -fl SessionViewer`. If one is, tell the user where it's running from, and ask them to choose **Quit Session Viewer** in its menu before you open this one. Only one copy can run at a time: a second one quits straight away, without saying so. If they'd rather keep the copy they have, stop here.

**Before opening the app,** tell the user about the permissions in "What macOS will ask you to allow": what each one is, why it's needed, what it really allows, and that they can say no. Don't wait for the macOS prompt to explain it. Ask if they're happy to go on.

    open "build/Session Viewer.app"

Tell the user:

- It's in the menu bar now. Command + Option + S opens a searchable list: the number beside a session jumps to it, and typing letters searches by name.
- The first jump makes macOS ask about controlling Terminal, as explained above. Jumping works only in Apple's Terminal app.
- **Open at Login** is in its menu.
- This folder has to stay where it is, because the app runs from inside it.

### 5. Offer the reply rules

These make questions clearer and turn on the **Ready to clear** group. They're optional.

1. Ask whether they want the rules. If not, go to step 6. If so, read their `CLAUDE.md` in the folder from step 2, if there is one. Look for existing rules about how replies should end.
2. Show the user the block below and say where it will go. If it clashes with a rule they already have, ask which one they want.
3. Once they agree, add the block to that `CLAUDE.md`, in each folder they use. Create the file if it's missing, and leave everything else in it unchanged.
4. Tell them to start a new session to be sure the rules are loaded.

### 6. Offer their own session types

The menu can sort by type, read from the end of each session's name: "Shop Design" is a Design session. This is optional.

1. Ask whether they name sessions this way, and which types they use. The built-in ones are Gate, Implementer, Reviewer, Design, Research and Cosigner. If those suit them, or they don't want this, go to step 7.
2. Otherwise, add their list to `config.json` in this folder, in the order they want the groups. Create the file if it's missing, and keep anything already in it:

```json
{ "types": ["Frontend", "Backend", ["Docs", "Writer"]] }
```

   Entries in inner brackets count as one type, shown under the first name. The list replaces the built-in one.
3. Run `/usr/bin/python3 -I plugin/sessions.10s.py --check`. It shows the types in use and how many open sessions have one.

### 7. Offer auto-clear

Auto-clear clears and resumes chosen sessions by itself. This is optional, and most people won't need it. Say plainly what it means: the app types into those sessions without being asked each time, and they go on working, and using the user's Claude plan, while nobody is watching.

It only works for someone who has all of these. If anything is missing, say what, and go to step 8:

- the reply rules from step 5
- sessions whose names end in Gate, Implementer or Cosigner, each with a command of its own that picks its work up again
- a script in the project that opens those sessions and lists them with their commands, as described in [USAGE.md](USAGE.md#clearing-a-session) under "Which resume command"

A session called "<Project> Reviewer" is needed too, for judging whether another session is going in circles. Without one, the check asks the user instead.

1. Ask whether they want it. If not, go to step 8.
2. If so, show them `commands/loopcheck.md`, and say it will be copied to `commands/loopcheck.md` in each Claude Code folder from step 2. If there is already a command of that name, ask first. Copy it once they agree.
3. Tell them how to turn it on themselves: open one of the project's sessions, choose the project under **Add a project** in the menu, then click **Auto-clear**. Suggest starting with one session and a low number under "Check after", such as 3. Don't turn it on for them.

### 8. Offer plan usage

The menu, and the menu bar if they like, can show how much of the user's Claude plan is used. This is optional, and only for Pro, Max and Ultra plans.

1. Ask whether they want it. Tell them plainly that the number can be out of date or slightly off, and why: see [USAGE.md](USAGE.md#when-the-number-can-be-wrong).
2. If so, read `settings.json` in the Claude Code folder from step 2, and look for `statusLine`. If there are several folders, use the first in `claude_folders`: the app shows the usage of that one only.
3. If there is none, show them the `statusLine` setting from [USAGE.md](USAGE.md#setting-it-up) with the full path to this folder filled in, and add it once they agree. Leave everything else in the file unchanged.
4. If there is one, read the command or script it runs. Work out the smallest change that also passes its input on to `plugin/save_usage.py --quiet`, whatever it is written in. Show them that change and where it goes, and make it once they agree. Don't replace their status line.
5. After the next reply, check that `usage-limits.json` is in that folder, and ask them to compare the menu with `/usage`. To put it in the menu bar, they choose **Plan usage** in the menu.

## The block to add

```markdown
## Last line of a reply (read by Session Viewer)

End a reply with one of these lines when it applies. It must be the last line, start with the
emoji, and keep the words before the colon exactly as written.

- You need an answer from me:
  `❓ Waiting on you: <the question in a few words>`
- The work is finished, nothing would be lost, and there's no need to clear:
  `✅ Safe to clear: <what was done>`
- The work is finished, nothing would be lost, and I should clear, because the conversation
  has grown long or the next job is unrelated:
  `🧹 Should clear: <what was done>`
- The work is finished, but something is unsaved or uncommitted:
  `⏳ Not safe to clear: <what is unsaved>`

Check for uncommitted changes before using ✅ or 🧹. If you need an answer, use only the ❓ line.
Use none of them in the middle of a job. Never clear the session yourself.
```

## What each line does

| Last line starts with | Where the session appears |
|---|---|
| `❓ Waiting on you:` | Needs you, with the question beside it |
| `🧹 Should clear:` | Ready to clear |
| `✅ Safe to clear:` | Just finished |
| `⏳ Not safe to clear:` | Just finished |
| none of these, but it ends with `?` | Needs you |
| anything else | Just finished |

"Just finished" sessions move to "Idle a while" after 30 minutes.

If Claude knows the size of the conversation, it can add it to the end of a `🧹` line as `📏 154k`, and the menu shows it. This is optional. Claude shouldn't guess the number.

## To undo it

- **The reply rules:** delete the block from your `CLAUDE.md`. The app keeps working without it.
- **Auto-clear:** switch it off in its window, and delete `commands/loopcheck.md` from Claude Code's folder.
- **Plan usage:** if setup added a `statusLine` to Claude Code's `settings.json`, remove that whole entry. If you had a status line already, remove only the line that mentions `save_usage.py`. Then delete `usage-limits.json` from Claude Code's folder, and any file whose name starts with that.
- **The phone button:** turn Remote Login off, or delete Session Viewer's line from `~/.ssh/authorized_keys`.
- **The app:** turn off **Open at Login** in its menu if you turned it on, quit it, then delete this folder. To remove its preferences too, run `defaults delete local.session-viewer`.
