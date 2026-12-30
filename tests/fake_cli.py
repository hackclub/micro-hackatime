#!/usr/bin/env python3
import json
import os
import sys
import time
from pathlib import Path

HELP = """Usage: hackatime-cli [flags]

Flags:
      --alternate-language string   Optional alternate language name.
      --entity string               Absolute path to file for the heartbeat.
      --extra-heartbeats            Reads extra heartbeats from STDIN as a JSON array until EOF.
      --line-additions int          Optional number of lines added.
      --line-deletions int          Optional number of lines deleted.
      --sync-ai-disabled            Disables reading AI chat logs.
"""
NAMES = {
    "--entity": "entity",
    "--time": "time",
    "--plugin": "plugin",
    "--lineno": "lineno",
    "--cursorpos": "cursorpos",
    "--lines-in-file": "lines",
    "--alternate-language": "alternate_language",
    "--alternate-project": "alternate_project",
    "--human-line-changes": "human_line_changes",
    "--line-additions": "line_additions",
    "--line-deletions": "line_deletions",
}
NUMBERS = {"lineno", "cursorpos", "lines", "human_line_changes", "line_additions", "line_deletions"}
SWITCHES = {"--write": "is_write", "--is-unsaved-entity": "is_unsaved_entity"}


def read(path):
    for _ in range(50):
        try:
            return path.read_text(encoding="utf-8", errors="surrogateescape")
        except PermissionError:
            time.sleep(0.02)
    return path.read_text(encoding="utf-8", errors="surrogateescape")


def notes(folder, kind):
    paths = sorted(Path(folder).glob("*." + kind)) if os.path.isdir(folder) else []
    return [json.loads(read(path)) for path in paths]


def runs(folder):
    return notes(folder, "run")


def heartbeats(folder):
    found = []
    for run in runs(folder):
        args = run["args"]
        first = {"is_write": False, "is_unsaved_entity": False}
        for flag, value in zip(args, args[1:]):
            name = NAMES.get(flag)
            if name:
                first[name] = int(value) if name in NUMBERS else value
        for flag, name in SWITCHES.items():
            first[name] = flag in args
        found.append(first)
        if run["stdin"]:
            found.extend({**extra, "plugin": first["plugin"]} for extra in json.loads(run["stdin"]))
    return found


def setting(name, default=""):
    return os.environ.get("FAKE_CLI_" + name) or default


def write_down(kind, note):
    folder = setting("LOG")
    if not folder:
        return
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, f"{time.time_ns()}-{os.getpid()}")
    with open(path + ".part", "w", encoding="utf-8", errors="surrogateescape", newline="") as handle:
        json.dump(note, handle, ensure_ascii=False)
    os.replace(path + ".part", path + "." + kind)


def main(args):
    if args[:1] == ["--help"]:
        write_down("help", {"args": args})
        time.sleep(float(setting("HELP_SLEEP", "0")))
        print(setting("HELP", HELP))
        return int(setting("HELP_EXIT", "0"))
    if args[:1] == ["--version"]:
        print("v9.8.7")
        return 0
    if args[:1] == ["--today"]:
        write_down("today", {"args": args})
        time.sleep(float(setting("TODAY_SLEEP", "0")))
        print(setting("TODAY", "1 hr 2 mins"))
        return int(setting("TODAY_EXIT", "0"))
    note = {"args": args, "stdin": sys.stdin.buffer.read().decode("utf-8", "surrogateescape")}
    write_down("started", note)
    time.sleep(float(setting("SLEEP", "0")))
    write_down("run", note)
    return int(setting("EXIT", "0"))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
