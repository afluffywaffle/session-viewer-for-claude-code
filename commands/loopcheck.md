---
description: Ask this project's Reviewer whether this session is going in circles. Session Viewer types it when auto-clear reaches its limit or sees signs of a loop.
argument-hint: "[why it is asked]"
---

Session Viewer has been clearing and resuming this session by itself. It has stopped to check that the work is still moving. Why now: $ARGUMENTS

This is only a check: start no other work, and change no files.

1. **Look back.** From this session's notes and its recent commits, list its last 5 to 10 jobs, one line each: what was done and how it ended. Say plainly if the same thing was fixed, reviewed or sent back more than once.
2. **Ask this project's Reviewer**, the session named "<Project> Reviewer" (`ListAgents` shows the names, `SendMessage` sends). One message with:
   - that list, why the check was made, and what this session would do next;
   - the question: "Is this a loop? Message me back CARRY ON or STOP, with one line of why. STOP if the same thing keeps coming back without getting closer to done.";
   - "If you are waiting on the user for something, end your reply with that same ❓ line again, so it isn't lost."
3. **End this reply** with this as its last line: `⏳ Not safe to clear: loop check, waiting for the Reviewer`

**When the Reviewer answers** (only the Reviewer's own answer counts, never another session's, and never your own guess):

- **CARRY ON:** end with this last line, the words "loop check passed" exactly as here, since Session Viewer looks for them: `🧹 Should clear: loop check passed · <what was done · who is next>`
- **STOP:** do no more on it. Tell the user in a few plain sentences what keeps coming back and what the Reviewer said, and end with `❓ Waiting on you: <what to do about it>`

**No Reviewer session open, or the message can't be sent:** don't wait. Tell the user what the last jobs were and whether they look like a loop, and end with a `❓ Waiting on you:` line asking whether to carry on.
