import hashlib
import io
import os
import platform
import random
import statistics
import sys
import threading
import time
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from driver import Micro
from fake_cli import heartbeats, notes, runs
from watch import read_lines, same, until

WINDOWS = os.name == "nt"
TESTS = Path(__file__).resolve().parent.parent
PLUGIN = [TESTS.parent / "hackatime.lua", TESTS.parent / "src", TESTS / "real" / "uploader.lua"]
MACHINES = {"x86_64": "amd64", "amd64": "amd64", "aarch64": "arm64", "arm64": "arm64"}
NAME = f"hackatime-cli-{platform.system().lower()}-{MACHINES[platform.machine().lower()]}"
EXE = ".exe" if WINDOWS else ""
LIST = "checksums_sha256.txt"
HOUR = 3600
SIZE = 24_000_000

UPLOADER = """
import os, runpy, sys
args = sys.argv[1:]
if "--config-write" not in args:
    sys.argv = [%r] + args
    sys.path.insert(0, os.path.dirname(sys.argv[0]))
    runpy.run_path(sys.argv[0], run_name="__main__")
with open(args[args.index("--config") + 1], "a") as target:
    target.write("[internal]\\n" + args[-1].replace("=", " = ", 1) + "\\n")
"""


def filler():
    chance = random.Random(1)
    words = [chance.randbytes(chance.randint(3, 9)) for _ in range(4000)]
    return b"".join(chance.choices(words, k=SIZE // 6))


FILLER = []


def make_program(folder, version, big):
    if WINDOWS:
        start = Path(os.environ["SystemRoot"], "System32", "ping.exe").read_bytes()
    else:
        script = folder / f"uploader {version}.py"
        script.write_text(UPLOADER % str(TESTS / "fake_cli.py"))
        start = f"#!/bin/sh\nexec '{sys.executable}' -I '{script}' \"$@\"\nexit\n".encode()
    if big and not FILLER:
        FILLER.append(filler())
    return start + version.encode() + (FILLER[0] if big else b"")


class Release:
    def __init__(self, folder, version="one", big=False):
        self.folder = folder
        self.speed = None
        self.asked = []
        self.lock = threading.Lock()
        self.publish(version, big)
        release = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                release.answer(self)

            def log_message(self, *_):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.daemon_threads = True
        self.url = f"http://127.0.0.1:{self.server.server_port}"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def publish(self, version, big=False, checksum=None):
        self.program = make_program(self.folder, version, big)
        packed = io.BytesIO()
        with zipfile.ZipFile(packed, "w", zipfile.ZIP_DEFLATED) as target:
            info = zipfile.ZipInfo(NAME + EXE)
            info.create_system, info.external_attr, info.compress_type = 3, 0o100755 << 16, zipfile.ZIP_DEFLATED
            target.writestr(info, self.program)
        zipped = packed.getvalue()
        checksum = checksum or hashlib.sha256(zipped).hexdigest()
        self.files = {
            "/" + LIST: f"{'0' * 64} other.zip\n{checksum} {NAME}.zip\n".encode(),
            f"/{NAME}.zip": zipped,
        }

    def answer(self, request):
        with self.lock:
            self.asked.append(request.path[1:])
        data = self.files.get(request.path)
        if data is None:
            return request.send_error(404)
        request.send_response(200)
        request.send_header("Content-Length", str(len(data)))
        request.end_headers()
        try:
            for start in range(0, len(data), 65536):
                request.wfile.write(data[start:start + 65536])
                if self.speed and len(data) > 65536:
                    time.sleep(65536 / self.speed)
        except OSError:
            pass

    def zips(self):
        return self.asked.count(NAME + ".zip")

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.server.shutdown()
        self.server.server_close()


class Session:
    def __init__(self, micro, folder, release, name="one", **env):
        self.home = folder / "home"
        self.log = folder / "log"
        self.resources = self.home / ".wakatime"
        self.target = self.resources / (NAME + EXE)
        self.outbox = self.resources / "micro-hackatime"
        self.noted = folder / f"{name}.notes"
        self.noted.unlink(missing_ok=True)
        self.file = folder / f"{name}.txt"
        if not self.file.exists():
            self.file.write_text("text\n")
        self.editor = Micro(
            micro,
            [str(self.file)],
            home=str(self.home),
            config_dir=str(folder / f"{name}.config"),
            settings={"savecursor": False, "hackatime.check_updates": False},
            plugins={"hackatime": PLUGIN},
            env={"TEST_NOTES": str(self.noted), "TEST_RELEASE": release.url, "FAKE_CLI_LOG": str(self.log), **env},
        )

    def said(self, start):
        return [line for line in read_lines(self.noted) if line.startswith(start)]

    def says(self, start, count=1, seconds=60):
        until(lambda: len(self.said(start)) >= count, lambda: f"never said {start!r}: {read_lines(self.noted)}\n{self.editor.screen()}", seconds)

    def left(self):
        return sorted(path.name for path in self.resources.iterdir() if path != self.outbox)

    def waiting(self):
        return len(list(self.outbox.rglob("*.beat")))

    def sent(self, count):
        if WINDOWS:
            return []
        until(lambda: len(heartbeats(self.log)) >= count and not self.waiting(), lambda: f"sent {heartbeats(self.log)}\n{read_lines(self.noted)}")
        time.sleep(0.2)
        same(len(heartbeats(self.log)), count)
        return heartbeats(self.log)

    def quit(self):
        self.editor.key("ctrl-q")
        assert self.editor.wait_exit(30), self.editor.screen()

    def __enter__(self):
        return self

    def __exit__(self, kind, *_):
        self.editor.kill()
        if kind is None:
            same(self.said("error"), [], "errors inside the plugin")


def test_the_first_start_installs_and_sends_what_waited(micro, folder):
    with Release(folder) as release:
        with Session(micro, folder, release) as it:
            it.says("ready")
            same(it.target.read_bytes(), release.program)
            same(it.left(), [NAME + EXE])
            for beat in it.sent(1):
                same(beat["entity"], str(it.file))
            if not WINDOWS:
                assert "--sync-ai-disabled" not in runs(it.log)[0]["args"], runs(it.log)
                assert "ai_logs_last_parsed_at = 20" in (it.home / "wakatime-internal.cfg").read_text()
            it.quit()
        same(release.asked, [LIST, NAME + ".zip"])
        for later, asked in ((0, 2), (4 * HOUR + 60, 3)):
            with Session(micro, folder, release, TEST_LATER=str(later)) as it:
                it.says("ready")
                same(len(release.asked), asked)
        same(release.zips(), 1)


def test_two_micros_at_once_download_once_and_both_send(micro, folder):
    with Release(folder) as release:
        release.publish("one", big=True)
        release.speed = 40_000_000
        with Session(micro, folder, release, "one") as one, Session(micro, folder, release, "two") as two:
            for it in (one, two):
                it.says("ready")
            same(release.asked, [LIST, NAME + ".zip"])
            same(one.target.read_bytes(), release.program)
            same(one.left(), [NAME + EXE])
            problems = one.said("problem") + two.said("problem")
            assert problems and all("another Micro seems to be installing" in text for text in problems), problems
            same(sorted(beat["entity"] for beat in one.sent(2)), [] if WINDOWS else [str(one.file), str(two.file)])


def test_a_wrong_checksum_is_refused(micro, folder):
    with Release(folder) as release:
        release.publish("one", checksum="a" * 64)
        with Session(micro, folder, release) as it:
            it.says("problem")
            assert "the checksum step failed" in it.said("problem")[0], it.said("problem")
            same(it.left(), [])
            same((it.waiting(), release.zips()), (1, 1))
            it.quit()
        release.publish("one")
        with Session(micro, folder, release, TEST_LATER="700") as it:
            it.says("ready")
            it.sent(2)


def test_without_curl_it_says_so_and_keeps_the_heartbeats(micro, folder):
    if WINDOWS:
        return
    (folder / "empty").mkdir()
    with Release(folder) as release, Session(micro, folder, release, PATH=str(folder / "empty")) as it:
        it.says("problem")
        assert "it needs curl or wget" in it.said("problem")[0], it.said("problem")
        same((it.waiting(), release.asked, it.left()), (1, [], []))
        it.editor.send("still here")
        assert it.editor.wait_for("still here"), it.editor.screen()


def test_an_update_replaces_the_uploader_while_it_is_sending(micro, folder):
    if WINDOWS:
        return
    with Release(folder) as release:
        with Session(micro, folder, release) as it:
            it.says("ready")
            it.sent(1)
            it.quit()
        release.publish("two")
        with Session(micro, folder, release, TEST_LATER=str(5 * HOUR), FAKE_CLI_SLEEP="2") as it:
            until(lambda: len(notes(it.log, "started")) == 2, "the upload did not start")
            it.says("ready")
            same(it.target.read_bytes(), release.program)
            same(len(runs(it.log)), 1)
            it.sent(2)
            same(it.left(), [NAME + EXE])


def test_quitting_during_a_download_leaves_nothing_in_the_way(micro, folder):
    with Release(folder) as release:
        release.publish("one", big=True)
        release.speed = 2_000_000
        with Session(micro, folder, release) as it:
            until(lambda: release.zips() == 1, "the download did not start")
            time.sleep(0.3)
            it.quit()
            left = it.left()
            assert "hackatime-micro.lock" not in left, left
            if not WINDOWS:
                same(left, [])
        release.speed = None
        with Session(micro, folder, release) as it:
            it.says("ready")
            same(it.said("problem"), [])
            same(it.target.read_bytes(), release.program)
            it.sent(2)


def test_a_cancelled_quit_goes_on_installing(micro, folder):
    with Release(folder) as release:
        release.publish("one", big=True)
        release.speed = 2_000_000
        with Session(micro, folder, release) as it:
            until(lambda: release.zips() == 1, "the download did not start")
            it.editor.send("typed")
            it.editor.key("ctrl-q")
            assert it.editor.wait_for("Save changes"), it.editor.screen()
            time.sleep(3)
            same((len(it.said("ensure")), release.zips()), (1, 1))
            release.speed = None
            it.editor.key("esc")
            it.says("ready")
            same(it.target.read_bytes(), release.program)


def type_for(it, going, longest):
    times, end = [], time.monotonic() + longest
    while time.monotonic() < end and (going() or len(times) < 60):
        if len(times) % 40 == 0:
            it.editor.key("enter")
            typed = ""
        typed += "abcdefghij"[len(times) % 10]
        begun = time.monotonic()
        it.editor.send(typed[-1])
        while typed not in it.editor.screen():
            assert time.monotonic() - begun < 5, it.editor.screen()
            time.sleep(0.001)
        times.append((time.monotonic() - begun) * 1000)
        time.sleep(0.02)
    return times


def show(name, times):
    middle, high = statistics.median(times), sorted(times)[int(len(times) * 0.99)]
    print(f"     {name}: {len(times)} letters, middle {middle:.1f} ms, 99 in 100 under {high:.1f} ms, slowest {max(times):.1f} ms")


def test_typing_stays_smooth_during_a_slow_download(micro, folder):
    with Release(folder) as release:
        release.publish("one", big=True)
        size = len(release.files[f"/{NAME}.zip"])
        release.speed = size / 5
        with Session(micro, folder, release, TEST_TIMES="yes") as it:
            until(lambda: release.zips() == 1, "the download did not start")
            during = type_for(it, lambda: not it.said("ready"), 60)
            it.says("ready")
            blocks = [float(line.split()[1]) for line in it.said("block")]
            same(it.target.read_bytes(), release.program)
            calm = type_for(it, lambda: False, 10)
        print(f"     a zip of {size / 1e6:.1f} MB that holds {len(release.program) / 1e6:.1f} MB")
        show("while installing", during)
        show("afterwards", calm)
        print(f"     the longest step inside the plugin took {max(blocks):.1f} ms")
        assert len(during) > 80, len(during)
        assert max(during) < max(calm) + (400 if WINDOWS else 60), (max(during), max(calm))
        assert max(blocks) < (400 if WINDOWS else 40), blocks
