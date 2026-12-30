import json
import os
import re
import sys
import time
from pathlib import Path

from driver import Micro

TESTS = Path(__file__).resolve().parent
VERSION = re.search(r'^VERSION = "(.+)"$', (TESTS.parent / "hackatime.lua").read_text(encoding="utf-8"), re.M)[1]
WINDOWS = os.name == "nt"
PATIENCE = 40 if WINDOWS else 15
CALM = 0.75 if WINDOWS else 0.25
COUNTS = ("human_line_changes", "line_additions", "line_deletions")


def until(condition, problem, seconds=PATIENCE):
    end = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > end:
            raise AssertionError(problem() if callable(problem) else problem)
        time.sleep(0.01)


def same(actual, wanted, about=""):
    assert actual == wanted, f"expected {wanted}, got {actual}\n{about}"


def read_lines(path):
    return path.read_bytes().decode("utf-8", "surrogateescape").split("\n")[:-1] if path.exists() else []


class Watch:
    def __init__(self, micro, folder, files=("a.txt",), settings=None, upload=False, cwd=None, args=None, env=None, others=None, cols=100, rows=30, wait=True):
        self.folder = folder
        self.home = folder / "home"
        self.work = folder / "work"
        self.log = folder / "log"
        self.work.mkdir(exist_ok=True)
        self.clock = 0
        for name in files:
            if not (self.work / name).exists():
                (self.work / name).write_bytes(b"one\ntwo\nthree\nfour\nfive\n")
        self.home.mkdir(exist_ok=True)
        if not (self.home / ".wakatime.cfg").exists():
            self.configure("api_key = 11111111-2222-4333-8444-555555555555")
        self.places = {kind: folder / f"{kind}.test" for kind in ("CLOCK", "ERRORS", "HEARTBEATS", "NOTES")}
        environment = {"TEST_" + kind: str(path) for kind, path in self.places.items()}
        environment.update(TEST_PYTHON=sys.executable, TEST_FAKE=str(TESTS / "fake_cli.py"), FAKE_CLI_LOG=str(self.log))
        if upload:
            environment["TEST_UPLOAD"] = "yes"
        environment.update(env or {})
        plugin = [TESTS.parent / "hackatime.lua", TESTS.parent / "src", TESTS.parent / "help", TESTS / "real" / "watching.lua"]
        self.editor = Micro(
            micro,
            list(files[:1]) if args is None else args,
            home=str(self.home),
            config_dir=str(folder / "config"),
            settings={"savecursor": False, **(settings or {})},
            plugins={"hackatime": plugin, **(others or {})},
            env=environment,
            cols=cols,
            rows=rows,
            cwd=str(cwd or self.work),
        )
        self.seen = 0
        if wait:
            until(lambda: "ready" in self.notes(), lambda: "Micro did not start:\n" + self.editor.screen())

    def __enter__(self):
        return self

    def __exit__(self, kind, *_):
        self.editor.kill()
        if kind is None:
            same(self.errors(), [], "errors inside the plugin")

    def configure(self, *settings):
        (self.home / ".wakatime.cfg").write_text("\n".join(["[settings]", *settings, ""]))

    def errors(self):
        return read_lines(self.places["ERRORS"])

    def notes(self):
        return read_lines(self.places["NOTES"])

    def every(self):
        return [json.loads(line) for line in read_lines(self.places["HEARTBEATS"])]

    def set_clock(self, text):
        time.sleep(0.05)
        fresh = self.folder / "clock.new"
        fresh.write_text(text)
        os.replace(fresh, self.places["CLOCK"])

    def tick(self, seconds):
        self.clock += seconds
        self.set_clock(str(self.clock))

    def paste_evenly(self, text, wanted):
        self.set_clock(f"{self.clock} evenly")
        self.editor.paste(text)
        self.shows(wanted)
        self.tick(60)

    def next(self, count=1):
        until(
            lambda: len(self.every()) >= self.seen + count,
            lambda: f"expected {count} more after {self.every()[:self.seen]}, got {self.every()[self.seen:]}\n{self.errors()}\n{self.editor.screen()}",
        )
        found = self.every()[self.seen:]
        same(len(found), count, f"too many heartbeats: {found}")
        self.seen += count
        return found[0] if count == 1 else found

    def none(self, quiet=0.35):
        time.sleep(quiet)
        same(self.every()[self.seen:], [], "expected no heartbeat")

    def key(self, *names, gap=0.03):
        self.editor.key(*names, gap=gap)

    def type(self, text):
        self.editor.send(text)
        time.sleep(0.08)

    def shows(self, wanted):
        until(lambda: self.editor.wait_for(wanted, 0), lambda: f"never showed {wanted!r}:\n{self.editor.screen()}")

    def command(self, text):
        self.editor.command(text)
        until(lambda: not self.editor.screen().rsplit("\n", 1)[-1].startswith("> "), lambda: "the command bar stayed:\n" + self.editor.screen())
        time.sleep(0.08)

    def test_command(self, name, *args):
        before = len(self.notes())
        self.command(" ".join(["test" + name, *map(str, args)]))
        until(lambda: len(self.notes()) > before, "the test command did not run")

    def other(self, what, after=0.4):
        before = self.notes().count(what)
        self.test_command("other", what, after)
        return lambda: until(lambda: self.notes().count(what) > before, f"{what} never happened")

    def look(self):
        time.sleep(CALM)
        self.tick(130)
        self.key("left", "right")
        return self.next()

    def look_without_moving(self):
        time.sleep(CALM)
        self.tick(130)
        self.key("shift-right")
        return self.next()

    def counts(self):
        beat = self.look()
        return tuple(beat[name] for name in COUNTS)

    def text(self, name="a.txt"):
        return (self.work / name).read_bytes().decode()

    def write(self, name, text):
        time.sleep(0.02)
        (self.work / name).write_bytes(text.encode())
