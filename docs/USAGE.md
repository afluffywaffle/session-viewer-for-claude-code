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

## How much of your plan is used

The first line of the menu, also shown under the search box, says how much of your Claude plan is used this week and in the current 5 hours, and when each starts afresh: "Week: 62% used, resets Sun 9:00 · 5 hours: 29% used, resets 14:20". These are the same limits `/usage` shows.

Choose **Plan usage** near the bottom of the menu to change it:

- **Show how much is:** Used or Left. It applies everywhere, the menu bar included.
- **In the menu bar:** Nothing (as it starts), Week, 5 hours, or Both. A calendar marks the week and a clock the 5 hours, each with its percentage, after the session counts.

The numbers are for your whole plan, not for one project. They are at best as fresh as the last Claude reply on this Mac; after 15 minutes without one, the line says how old they are ("as of 2h ago"). A limit that has started afresh since then is left out until the next reply.

### Setting it up

Claude Code gives these numbers only to its status line (the line at the bottom of each session), and only on Pro, Max and Ultra plans. So nothing is shown until a status line script saves them. `plugin/save_usage.py` does that: it writes one small file, `usage-limits.json`, in Claude Code's folder, and sends nothing. It uses none of your plan.

- **If you have no status line,** add this to `settings.json` in Claude Code's folder (normally `~/.claude`), with the full path to your copy. It also shows the percentages at the bottom of each session:

      "statusLine": { "type": "command", "command": "/usr/bin/python3 -I '/full/path/to/plugin/save_usage.py'" }

- **If you already have a status line script,** keep it, and have it pass on what it is given. In a shell script that has read its input into `input`:

      printf '%s' "$input" | /usr/bin/python3 -I "/full/path/to/plugin/save_usage.py" --quiet

If yours isn't a shell script, have it run that script with the same input it was given, or ask Claude to add it.

The numbers appear after Claude's next reply. To take it out again, see [To undo it](CLAUDE_CODE_SETUP.md#to-undo-it). With several Claude Code folders in `config.json`, the app shows the usage of the first one.

### When the number can be wrong

The percentages are Claude Code's own; the app only rounds and shows them. `/usage` is the one to trust if they disagree. They can differ because:

- **It's out of date.** It only updates when Claude replies on this Mac. What you use on the web, your phone or another computer is missing until then. The line in the menu gives its age after 15 minutes, but **the percentage in the menu bar doesn't**.
- **You came back to an idle session.** Its older number can show, as if it were new, until the next reply.
- **Rounding.** It's a whole percent, so it can be about a point off.
- **You use two Claude accounts** in the same Claude Code folder. It shows whichever replied last.
- **Not every limit is included.** `/usage` may list others, such as a separate week for one model.
- **Claude Code changed.** If an update stops giving the numbers, the line shows its age, then goes away as each limit resets.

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

Clicking the menu bar icon opens the menu, where 1 to 9 work as well. Auto-clear, Sort by, Search opens, Plan usage, Open at Login, Restart and Quit are only there.

## Clearing a session

Hold Option and press the number of a session that is **Ready to clear**. Session Viewer types `/clear` into it, waits until it has been cleared, then types its resume command. The session stays where it is: its window doesn't come to the front, and you can carry on with something else. Anything half-typed in that session's box is thrown away.

- **All of them:** Option + 0 clears and resumes every session that is ready to clear, one after another. With two or more ready, the list also has a **Clear and resume all** row that does the same. In the search window it covers only the sessions listed, so typing `shop` first limits it to those. If any fail, the rest still go ahead, and one message at the end says which.
- It works in the search window and in the menu. A numbered session you can clear shows a small grey reminder, such as **⌥1 clear** (⌥ is the Option key).
- Holding Option changes those rows to say what will happen, such as "Clear and resume Shop Gate (/gate)". You can click the row then instead of pressing its number.
- On any other session, Option + a number does nothing.
- After Command + Option + S, let go of Option once before using it with a number.
- Session Viewer looks at the session again just before typing. If it is no longer ready to clear, nothing is typed and a message says so. A message also appears if the session doesn't clear or resume.

**Which resume command:** the one in the project's own `scripts/open-sessions.sh` (or `open-sessions.sh`), if that script lists its sessions as quoted rows with `|` between the parts. One part is the session's name, and the command is the first part after it that starts with `/`:

    "1|gate|Shop Gate|/gate|opus"

Capitals and accents in the name don't matter. A session that isn't listed gets `/resumeproject` if you have a command of that name; otherwise it is only cleared. So is one that is listed without a command, or whose command has anything but plain letters, numbers, spaces and `_ : . / -` in it.

### By itself (auto-clear)

Session Viewer can clear and resume chosen sessions without you pressing anything. It's off until you turn it on. Resumed sessions go on working, and using your Claude plan, while you're away.

**Switching it on and off:** open the menu, which says whether it's on, and click **Auto-clear** to open its window. A change there counts straight away.

- **The switch at the top** is for all of it. Off keeps your ticks for next time.
- **One session:** its box is in its project's row, under its type. Untick it before testing something with that session, so that it isn't cleared while you're still at it.
- **A whole row or column:** tick the box beside the project's name, or beside the type at the top. Click again to untick them all. A dash in the box means only some are ticked.
- **The numbers** are explained below. Tab goes from one to the next. What you type counts when you press Return or leave the box.

It works for sessions of the types Gate, Implementer and Cosigner, in the projects on your **Reopen a project** list. A dash where a box would be means no session of that type is open; ticking a whole row or column leaves it out. Taking a project off the list also forgets its auto-clear settings.

**The two numbers:**

- **Wait:** how long a session stays ready before it is cleared, so you can read its last reply. 30 seconds unless you change it.
- **Check after:** how many times in a row a session is cleared before it has to ask its Reviewer whether it's going in circles. Each project has its own; 5 unless you change it.

**It never clears by itself:**

- a session that has asked you something. This holds even if the session has replied to another session since: it waits until you answer, or clear it yourself.
- the tab you're in. The wait starts again when you leave it. If you walk away with that tab in front, it stays as it is.
- a session with no resume command.

**Checking for circles:** when a session reaches its number, Session Viewer types `/loopcheck` into it instead of clearing it. The session tells the project's Reviewer what it has been doing and asks whether to go on. If the Reviewer says carry on, auto-clear goes on with a fresh count. If it says stop, or no Reviewer is open, the session asks you. The check also comes early if a session ends with the same last line twice, or is ready again within 5 minutes of being cleared. This needs a Claude command named `loopcheck`: copy `commands/loopcheck.md` from this folder into the `commands` folder in `~/.claude`.

The count also starts afresh when a session asks you something, when you clear it yourself, and when Session Viewer restarts.

**In the list,** a session with auto-clear on has a small grey note. Hover over the session in the menu, or the note itself in the search window, for what it means:

- **↻ 3/10**: cleared 3 times out of 10 before the next check
- **↻ asking the Reviewer**: waiting for the Reviewer's answer
- **↻ asked you something**: ready, but an earlier question to you is still open
- **↻ no resume command**: it wouldn't know how to go on, so it's left alone
- **↻ stopped**: something went wrong, and a message said what. It's left alone until it has worked again.

### From your iPhone

A button on your iPhone can do the same clearing, at home or away. The Mac has to be awake, with Session Viewer running. The button is an Apple Shortcut that reaches the Mac by SSH.

**On the Mac, once:**

1. System Settings > General > Sharing, then the ⓘ beside **Remote Login**. Turn it on, choose **Only these users** with your account, and leave **Allow full disk access for remote users** off.
2. For away from home, have Tailscale running on the Mac and the iPhone, signed in to the same account. Note the Mac's name in Tailscale.

**On the iPhone, in Shortcuts:**

1. New shortcut. Add **Run Script over SSH**. Host: the Mac's Tailscale name, or its local name (shown under Sharing, ending in `.local`) if you only use it at home. Port: 22. User: your Mac account's short name (`whoami` in Terminal shows it). Authentication: **SSH Key**. Script: `list`
2. Add **Split Text**, by New Lines.
3. Add **Choose from List**, using the split text.
4. Add a second **Run Script over SSH** with the same settings, its Script being **Chosen Item**.
5. Add **Show Result**.
6. From the share menu, **Add to Home Screen**.

For a button that clears everything in one tap, make a second shortcut with only step 1, its script being `clear all`, then **Show Result**.

To put that button in Control Center: open Control Center, tap **+** at the top left, **Add a Control**, **Shortcut**, **Choose**, then pick it.

**Approve the phone's key, once:** in the SSH action, share the **public** key and copy it to the Mac. In Terminal on the Mac, run these, putting the key where it says, and the full path of this folder (it must have no spaces) in place of `FOLDER`:

    mkdir -p ~/.ssh && chmod 700 ~/.ssh
    printf '\n%s\n' 'restrict,command="/usr/bin/python3 -I FOLDER/plugin/phone.py" PASTE-THE-KEY-HERE' >> ~/.ssh/authorized_keys
    chmod 600 ~/.ssh/authorized_keys

The start of that line limits the key: whoever holds it can run only Session Viewer's phone script.

**What to know:**

- The list shows the sessions that are ready to clear. Two with the same name are told apart by their project and, if need be, their tab number.
- What happened comes back to the phone. A problem also leaves a message on the Mac.
- Remote Login also lets anyone who can reach your Mac try your Mac password. To allow keys only, run this once (it asks for your password); delete that file to undo it:

        printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' | sudo tee /etc/ssh/sshd_config.d/050-keys-only.conf

- If sync is turned on in Shortcuts, the shortcuts appear on your other devices too.
- To stop using it: turn Remote Login off, or delete the line from `~/.ssh/authorized_keys`.

## Reopening a project

If a project has a script that opens its Claude Code sessions in Terminal, the app can run it for you, for example after a restart. With no sessions open, your projects are listed under **Reopen a project**, in the menu and in the search window: click one, or press its number. With sessions open, they are in the **Reopen a project** submenu of the menu only.

The script runs in a small Terminal window of its own. That window closes when the script has finished; if something went wrong, it stays open so you can read why, until you press Return. The script has the same permissions as anything you run in Terminal; Session Viewer needs no extra ones for it. A script that makes tabs by clicking Terminal's menu needs Terminal to be allowed under Accessibility in System Settings; one that only opens windows doesn't. If you pick another project meanwhile, it waits its turn.

While tabs are being made, the new window has the keyboard, so stop typing for those few seconds. When the last project is done, you are back in the window or app you came from, unless you've gone to another app meanwhile or a script failed.

With two or more projects, **Open all** at the end of the list opens every one of them, one after the other. A script that fails doesn't stop the next one. Whether sessions that are already open are skipped is up to each script.

**To add a project,** open at least one of its sessions, then choose it under **Add a project**, below the list. Only projects that are open now and not on the list yet are offered. The app uses the script `scripts/open-sessions.sh` in the project's folder, or `open-sessions.sh`; a project with neither is greyed out. It gets the name shown in the menu.

**To take one off,** choose it under **Remove a project**. Only the list changes: the script and any open sessions stay as they are. Both are greyed out while a project is being reopened.

You write the script yourself: the app only runs it, with no options. It has to be executable (`chmod +x`). A project whose script can't be found is greyed out.

The list is kept in `config.json` in Session Viewer's own folder. Edit it there to change a name or the order; changes show the next time you open the menu:

    { "reopen": [ { "name": "Shop", "script": "~/Projects/shop/open-sessions.sh" } ] }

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

Run `./build.sh`, then open `build/Session Viewer.app`. Choose **Open at Login** in its menu to start it with the Mac. After a rebuild, choose **Restart Session Viewer** in its menu; macOS may ask about Terminal again.

## If Claude Code's folder isn't the usual one

The app looks in `~/.claude`. To use another folder, or several, create `config.json` in the project folder, then quit and reopen the app:

    { "claude_folders": ["~/.claude", "~/.claude-work"] }

To see whether the folders were found, how many open sessions are listed, and which types are in use:

    /usr/bin/python3 -I plugin/sessions.10s.py --check

## Logs

Off unless you turn them on, by adding `"log": true` to `config.json` in the project folder. Turn them on if something doesn't work, then make it happen again. The [README](../README.md#this-app-can-keep-a-log) lists everything they save. Never message text, and never which letters you type. Clearing a session also saves the commands typed into it. `reopen.log` holds whatever your reopen scripts print. From the project folder:

    tail -n 50 logs/app.log
    tail -n 50 logs/sessions.log
    tail -n 50 logs/reopen.log
