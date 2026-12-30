#!/usr/bin/env python3
import importlib.util
import os
import shutil
import sys
import tempfile
import time
import traceback
from pathlib import Path

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parent
UNIT_LIMIT = 600

sys.dont_write_bytecode = True
sys.path.insert(0, str(TESTS))


class Report:
    def __init__(self):
        self.total = 0
        self.failed = 0

    def passed(self, label):
        self.total += 1
        print("ok   " + label, flush=True)

    def fail(self, label, message):
        self.total += 1
        self.failed += 1
        print("FAIL " + label, flush=True)
        for line in message.rstrip().split("\n"):
            print("     " + line, flush=True)


def unescape(text):
    return text.replace("\\n", "\n")


def run_unit(micro, wanted, report):
    from driver import Micro

    suites = sorted(path for path in (TESTS / "unit").glob("test_*.lua") if not wanted or path.stem[5:] in wanted)
    if not suites:
        return
    with tempfile.TemporaryDirectory(prefix="micro-unit-", ignore_cleanup_errors=True) as folder:
        base = Path(folder).resolve()
        results = base / "results"
        scratch = base / "scratch"
        scratch.mkdir()
        plugin = sorted(path for path in ROOT.glob("*.lua") if path.name != "hackatime.lua")
        editor = Micro(
            micro,
            home=str(base / "home"),
            config_dir=str(base / "config"),
            plugins={"hackatime": plugin, "hackatime_tests": [TESTS / "unit" / "init.lua", *suites]},
            env={
                "HACKATIME_RESULTS": str(results),
                "HACKATIME_SCRATCH": str(scratch),
                "HACKATIME_SUITES": ",".join(path.stem[5:] for path in suites),
                "HACKATIME_PYTHON": sys.executable,
                "HACKATIME_FAKE": str(TESTS / "fake_cli.py"),
            },
        )
        problems = []
        end = time.monotonic() + UNIT_LIMIT
        while editor.alive() and time.monotonic() < end:
            if editor.wait_for("Press enter to continue", 0.1):
                problems.append(editor.screen())
                editor.key("enter", gap=0.5)
        timed_out = editor.alive()
        last_screen = editor.screen()
        editor.kill()

        finished = False
        running = None
        lines = results.read_text(encoding="utf-8", errors="replace").split("\n") if results.exists() else []
        for line in lines:
            kind, _, rest = line.partition("\t")
            if kind == "start":
                running = rest
            elif kind == "ok":
                running = None
                report.passed(rest)
            elif kind == "fail":
                running = None
                label, _, message = rest.partition("\t")
                report.fail(label, unescape(message))
            elif kind == "done":
                finished = True
        for screen in problems:
            report.fail("unit: Micro showed an error while loading", screen)
        if not finished:
            label = running or "unit: the tests did not finish"
            why = "timed out" if timed_out else "Micro stopped early"
            report.fail(label, why + "\n" + last_screen)


def run_real(micro, wanted, report):
    for path in sorted((TESTS / "real").glob("test_*.py")):
        name = path.stem[5:]
        if wanted and name not in wanted:
            continue
        try:
            spec = importlib.util.spec_from_file_location(path.stem, path)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
        except Exception:
            report.fail(name + " (loading)", traceback.format_exc())
            continue
        for case, function in sorted(vars(module).items()):
            if not case.startswith("test_") or not callable(function):
                continue
            label = name + ": " + case[5:].replace("_", " ")
            with tempfile.TemporaryDirectory(prefix="micro-real-", ignore_cleanup_errors=True) as folder:
                try:
                    function(micro, Path(folder).resolve())
                    report.passed(label)
                except Exception:
                    report.fail(label, traceback.format_exc())


def main(args):
    kinds = {"unit": run_unit, "real": run_real}
    if args and args[0] not in kinds:
        print("usage: run.py [unit|real] [names]")
        return 1
    micro = os.environ.get("MICRO") or shutil.which("micro")
    if not micro:
        print("FAIL no Micro: set MICRO to its path")
        return 1
    micro = str(Path(micro).resolve())
    wanted = args[1:]
    report = Report()
    for kind in args[:1] or kinds:
        kinds[kind](micro, wanted, report)
    if report.total == 0:
        report.fail("run", "no tests found")
    print(f"{report.total} run, {report.failed} failed")
    return 1 if report.failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
