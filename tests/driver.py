import json
import os
import shutil
import subprocess
import threading
import time

import pyte

if os.name == "nt":
    from windows_terminal import Terminal
else:
    from unix_terminal import Terminal

KEYS = {
    "up": "\x1b[A",
    "down": "\x1b[B",
    "right": "\x1b[C",
    "left": "\x1b[D",
    "home": "\x1b[H",
    "end": "\x1b[F",
    "pageup": "\x1b[5~",
    "pagedown": "\x1b[6~",
    "delete": "\x1b[3~",
    "backspace": "\x7f",
    "enter": "\r",
    "tab": "\t",
    "esc": "\x1b",
    "shift-up": "\x1b[1;2A",
    "shift-down": "\x1b[1;2B",
    "shift-right": "\x1b[1;2C",
    "shift-left": "\x1b[1;2D",
    "shift-end": "\x1b[1;2F",
    "alt-up": "\x1b[1;3A",
    "alt-down": "\x1b[1;3B",
    "alt-shift-down": "\x1b[1;4B",
    "ctrl-home": "\x1b[1;5H",
    "ctrl-end": "\x1b[1;5F",
}


class Micro:
    def __init__(self, version_path, args=(), home=None, config_dir=None, settings=None, plugins=None, env=None,
                 cwd=None, cols=100, rows=30):
        os.makedirs(home, exist_ok=True)
        os.makedirs(os.path.join(config_dir, "plug"), exist_ok=True)
        for name, files in (plugins or {}).items():
            folder = os.path.join(config_dir, "plug", name)
            os.makedirs(folder, exist_ok=True)
            for path in files:
                if os.path.isdir(path):
                    shutil.copytree(path, os.path.join(folder, os.path.basename(path)), dirs_exist_ok=True)
                else:
                    shutil.copy(path, folder)
        options = {"pluginchannels": [], "pluginrepos": [], "clipboard": "internal"}
        options.update(settings or {})
        with open(os.path.join(config_dir, "settings.json"), "w", encoding="utf-8") as handle:
            json.dump(options, handle)
        environment = dict(os.environ)
        for name in ("WAKATIME_API_KEY", "XDG_CONFIG_HOME", "MICRO_CONFIG_HOME"):
            environment.pop(name, None)
        environment.update(HOME=home, USERPROFILE=home, WAKATIME_HOME=home, TERM="xterm-256color")
        environment.update(env or {})
        self.display = pyte.Screen(cols, rows)
        self.stream = pyte.ByteStream(self.display)
        self.lock = threading.Lock()
        argv = [version_path, "-config-dir", config_dir, *args]
        self.terminal = Terminal(argv, environment, cwd or home, cols, rows, self.feed)

    def feed(self, data):
        with self.lock:
            try:
                self.stream.feed(data)
            except Exception:
                pass

    def send(self, text):
        self.terminal.write(text.encode())

    def key(self, *names, gap=0.03):
        for name in names:
            if name in KEYS:
                self.send(KEYS[name])
            elif name.startswith("ctrl-"):
                self.send(chr(ord(name[5:]) & 0x1F))
            elif name.startswith("alt-"):
                self.send("\x1b" + name[4:])
            else:
                self.send(name)
            time.sleep(max(gap, 0.15) if name == "esc" else gap)

    def paste(self, text):
        if os.name == "nt":
            self.send(text.replace("\n", "\r"))
        else:
            self.send("\x1b[200~" + text + "\x1b[201~")

    def click(self, column, row, button=0):
        self.send(f"\x1b[<{button};{column};{row}M")
        if button < 64:
            self.send(f"\x1b[<{button};{column};{row}m")

    def command(self, text):
        self.key("ctrl-e")
        self.wait_for(lambda screen: screen.rsplit("\n", 1)[-1].startswith(">"))
        self.send(text)
        time.sleep(0.05)
        self.key("enter")

    def screen(self):
        with self.lock:
            return "\n".join(line.rstrip() for line in self.display.display).rstrip()

    def wait_for(self, wanted, timeout=5):
        end = time.monotonic() + timeout
        while True:
            screen = self.screen()
            if wanted(screen) if callable(wanted) else wanted in screen:
                return True
            if time.monotonic() > end:
                return False
            time.sleep(0.01)

    def wait_exit(self, timeout=5):
        try:
            self.terminal.process.wait(timeout)
            return True
        except subprocess.TimeoutExpired:
            return False

    def alive(self):
        return self.terminal.alive()

    def kill(self):
        self.terminal.kill()

    def hang_up(self):
        self.terminal.close()
