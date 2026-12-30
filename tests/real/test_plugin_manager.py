import json
import os
import re
import subprocess
import threading
import zipfile
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

from driver import Micro
from watch import TESTS, same, until

ROOT = TESTS.parent
VERSION = re.search(r'^VERSION = "([\d.]+)"$', (ROOT / "hackatime.lua").read_text(encoding="utf-8"), re.M).group(1)
PARTS = ["*.lua", "src/*", "repo.json", "README.md", "LICENSE", "help/*", "tests/*.py", "tests/unit/*", "tests/real/*"]


class Quiet(SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


class Store:
    def __init__(self, micro, folder):
        self.micro, self.home, self.config = micro, folder / "home", folder / "config"
        self.site, self.plugin = folder / "site", folder / "config" / "plug" / "hackatime"
        for path in (self.site, self.home, self.config):
            path.mkdir()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Quiet, directory=str(self.site)))
        self.address = f"http://127.0.0.1:{self.server.server_port}"
        self.settings = {"pluginchannels": [], "pluginrepos": [self.address + "/micro-hackatime/repo.json"]}
        (self.config / "settings.json").write_text(json.dumps(self.settings))
        (self.home / ".wakatime.cfg").write_text("[settings]\ndisabled = true\n")

    def __enter__(self):
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        return self

    def __exit__(self, *_):
        self.server.shutdown()
        self.server.server_close()

    def release(self, version, extra=()):
        files = {}
        for part in PARTS:
            for path in ROOT.glob(part):
                if path.is_file():
                    files[path.relative_to(ROOT).as_posix()] = path.read_bytes()
        files["hackatime.lua"] = files["hackatime.lua"].replace(VERSION.encode(), version.encode(), 1)
        files.update(extra)
        with zipfile.ZipFile(self.site / f"v{version}.zip", "w") as archive:
            archive.writestr(f"micro-hackatime-{version}/", "")
            for name, data in files.items():
                archive.writestr(f"micro-hackatime-{version}/{name}", data)
        info = json.loads((ROOT / "repo.json").read_text(encoding="utf-8"))
        info[0]["Versions"][0].update(Version=version, Url=f"{self.address}/v{version}.zip")
        (self.site / "micro-hackatime").mkdir(exist_ok=True)
        (self.site / "micro-hackatime" / "repo.json").write_text(json.dumps(info))
        return files

    def run(self, *args):
        environment = {**os.environ, "HOME": str(self.home), "USERPROFILE": str(self.home)}
        done = subprocess.run(
            [self.micro, "-config-dir", str(self.config), "-plugin", *args],
            env=environment,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=60,
        )
        return done.stdout + done.stderr

    def installed(self):
        return {
            path.relative_to(self.plugin).as_posix(): path.read_bytes()
            for path in self.plugin.rglob("*")
            if path.is_file()
        }


def shows_version(store, folder, version):
    (folder / "a.txt").write_text("one\n")
    editor = Micro(
        store.micro,
        ["a.txt"],
        home=str(store.home),
        config_dir=str(store.config),
        settings=store.settings,
        cwd=str(folder),
    )
    try:
        until(lambda: editor.wait_for("one", 0), editor.screen)
        editor.command("hackatime.info")
        until(lambda: editor.wait_for("Plugin:        " + version, 0), editor.screen)
    finally:
        editor.kill()


def test_installing_and_updating(micro, folder):
    with Store(micro, folder) as store:
        first = store.release("1.0.0", {"old.lua": b"old = {}\n"})
        said = store.run("install", "hackatime")
        same(sorted(store.installed()), sorted(first), said)
        same(store.installed(), first)
        shows_version(store, folder, "1.0.0")
        second = store.release("1.0.1")
        said = store.run("update", "hackatime")
        same(sorted(store.installed()), sorted(second), said)
        same(store.installed(), second)
        shows_version(store, folder, "1.0.1")


def test_a_folder_with_another_name_works(micro, folder):
    with Store(micro, folder) as store:
        store.release("1.0.0")
        store.run("install", "hackatime")
        (store.plugin.parent / "aaa").mkdir()
        store.plugin.rename(store.plugin.parent / "micro-hackatime")
        shows_version(store, folder, "1.0.0")


def test_removing(micro, folder):
    with Store(micro, folder) as store:
        store.release("1.0.0")
        store.run("install", "hackatime")
        said = store.run("remove", "hackatime")
        assert not store.plugin.exists() or not store.installed(), said


def test_the_release_details_match(*_):
    newest = json.loads((ROOT / "repo.json").read_text(encoding="utf-8"))[0]
    same(newest["Name"], "hackatime")
    same(newest["Versions"][0]["Version"], VERSION)
    assert newest["Versions"][0]["Url"].endswith(f"/v{VERSION}.zip"), newest
