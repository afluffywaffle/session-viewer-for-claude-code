# Session Viewer for Claude Code

A small Mac menu bar app that shows which of your Claude Code sessions needs you.

**It works with Claude Code only.** Sessions in other AI tools, such as Codex or Gemini CLI, won't show up. This is an independent project, not made by or connected with Anthropic.

If you keep several Claude Code sessions open in Terminal, it's easy to miss the one that stopped to ask you something. Session Viewer lists them all in one menu, sorted by who has the next move.

- **Needs you**: it asked you a question, and the question is shown
- **Ready to clear**: it's done, everything is saved, and it's time to start fresh
- **Just finished**: it stopped in the last 30 minutes
- **Working**: it's still busy
- **Idle a while**: everything else

Press **Command + Option + S** anywhere, then a number from **1 to 9**, and that session's window comes to the front.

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

The app reads Claude Code's own files on your Mac (normally in `~/.claude`), and never changes them. That includes the recent part of each open session's conversation, which is how it finds the question to show you. It has no network code, so nothing is sent anywhere. Its logs stay in the `logs` folder and hold session names and status changes, never message text.

## Good to know

- It relies on files Claude Code keeps for itself, which aren't an official format. A Claude Code update could break it.
- A session waiting for a permission prompt may show as Working.

More detail is in [docs/USAGE.md](docs/USAGE.md).

## Make it yours

Change it, branch off it, share your version. It's under the [MIT licence](LICENSE).

If it saves you some time, you can [leave a tip on Ko-fi](https://ko-fi.com/afluffywaffle). Thank you!
