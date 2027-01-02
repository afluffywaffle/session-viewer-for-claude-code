#!/usr/bin/python3 -I
"""Saves how much of your Claude plan is used, so Session Viewer can show it.

Claude Code runs this as (or from) your status line and hands it the numbers on standard input.
It writes one small file, usage-limits.json, in Claude Code's folder: two percentages, when each limit resets, and the
time. Nothing else is kept and nothing is sent. It prints a short status line, or nothing with --quiet.
"""
import json
import os
import sys


def claude_folder(transcript):
    """<folder>/projects/<project>/<session>.jsonl gives <folder>."""
    projects = os.path.dirname(os.path.dirname(transcript))
    if os.path.basename(projects) == "projects":
        return os.path.dirname(projects)
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")


def limit(found):
    """Only the two numbers that are needed, or None."""
    if not isinstance(found, dict) or not isinstance(found.get("used_percentage"), (int, float)):
        return None
    return {k: found[k] for k in ("used_percentage", "resets_at") if isinstance(found.get(k), (int, float))}


def save(data):
    limits = data.get("rate_limits") or {}
    new = {k: limit(limits.get(k)) for k in ("five_hour", "seven_day")}
    transcript = data.get("transcript_path") or ""
    if not any(new.values()) or not os.path.isfile(transcript):
        return new
    path = os.path.join(claude_folder(transcript), "usage-limits.json")
    # When this session was last active: an idle one redrawing its line mustn't replace newer numbers with its old ones.
    new["at"] = int(os.path.getmtime(transcript))
    try:
        with open(path) as f:
            if json.load(f)["at"] > new["at"]:
                return new
    except (OSError, ValueError, KeyError, TypeError):
        pass  # no file yet, or not a readable one
    part = f"{path}.{os.getpid()}"
    with open(part, "w") as f:
        json.dump(new, f)
    os.replace(part, path)
    return new


def main():
    try:
        new = save(json.load(sys.stdin))
    except (OSError, ValueError, AttributeError):
        return  # a status line must never get in the way
    if "--quiet" not in sys.argv[1:]:
        names = (("seven_day", "Week"), ("five_hour", "5 hours"))
        print(" · ".join(f"{name} {int(new[k]['used_percentage'] + 0.5)}% used" for k, name in names if new[k]))


if __name__ == "__main__":
    main()
