import os
import random
import sys
import time
from pathlib import Path

from driver import Micro
from fake_cli import heartbeats, notes, runs

WINDOWS = os.name == "nt"
PATIENCE = 30 if WINDOWS else 3
TESTS = Path(__file__).resolve().parent.parent
PLUGIN = [
    *(path for path in sorted(TESTS.parent.glob("*.lua")) if path.name != "hackatime.lua"),
    TESTS / "real" / "sending.lua",
]
AWKWARD = [
    "/tmp/plain.lua",
    "/tmp/with space.lua",
    "/tmp/two  spaces /end ",
    "/tmp/it's \"quoted\" `here`.lua",
    "/tmp/$HOME ${PATH} $(touch x) $1 $@.lua",
    "/tmp/100% %s %PATH% %20.lua",
    "/tmp/a & b; c | d > e < f.lua",
    "/tmp/!bang! ^caret^ #hash ~tilde * ? [x] {y}.lua",
    "/tmp/back\\slash\\n\\.lua",
    "/tmp/Zoë/日本語/🎉👩‍💻.lua",
    "/tmp/-dash --write =equals.lua",
    "/tmp/tab\there.lua",
]


class Session:
    def __init__(self, micro, folder, name="one", **env):
        self.home = folder / "home"
        self.log = folder / "log"
        self.notes = folder / (name + ".notes")
        self.beats = folder / (name + ".beats")
        self.file = folder / (name + ".txt")
        self.outbox = self.home / ".wakatime" / "micro-hackatime"
        self.config = folder / (name + ".config")
        self.micro = micro
        self.env = env
        self.editor = None
        self.file.write_text("text\n")

    def start(self, entities=(), **env):
        self.beats.write_bytes("".join(entity + "\n" for entity in entities).encode())
        self.notes.unlink(missing_ok=True)
        self.editor = Micro(
            self.micro,
            [str(self.file)],
            home=str(self.home),
            config_dir=str(self.config),
            plugins={"hackatime": PLUGIN},
            env={
                "TEST_PYTHON": sys.executable,
                "TEST_FAKE": str(TESTS / "fake_cli.py"),
                "TEST_NOTES": str(self.notes),
                "TEST_BEATS": str(self.beats),
                "FAKE_CLI_LOG": str(self.log),
                **self.env,
                **env,
            },
        )
        until(lambda: self.noted("ready"), "Micro did not start:\n" + self.editor.screen())
        return self.editor

    def noted(self, text):
        return [line for line in self.said() if line.startswith(text)]

    def said(self):
        return self.notes.read_text(encoding="utf-8").split("\n")[:-1] if self.notes.exists() else []

    def left(self):
        return sorted(path.name for path in self.outbox.rglob("*")) if self.outbox.exists() else []

    def entities(self):
        return sorted(beat["entity"] for beat in heartbeats(self.log))

    def started(self, count=1):
        until(lambda: len(notes(self.log, "started")) >= count, "the uploader did not start")

    def settle(self, wanted, quiet=0.4):
        wanted = sorted(wanted)
        until(lambda: len(self.entities()) >= len(wanted) and not self.left(), lambda: f"sent {self.entities()}, left {self.left()}")
        time.sleep(quiet)
        same(self.entities(), wanted)
        same(self.left(), [])

    def close(self):
        self.editor.kill()


def until(condition, problem, seconds=60 if WINDOWS else 20):
    end = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > end:
            raise AssertionError(problem() if callable(problem) else problem)
        time.sleep(0.01)


def same(actual, wanted):
    assert actual == wanted, f"expected {wanted}, got {actual}"


def test_awkward_paths_arrive_unchanged(micro, folder):
    session = Session(micro, folder)
    session.start(AWKWARD, TEST_GAP="0.15")
    session.settle(AWKWARD)
    until(lambda: session.noted("pushed"), "not everything was pushed")
    session.close()
    first = [run["args"][1] for run in runs(session.log)]
    assert len(first) > 1, first
    session.log.rename(folder / "old")
    session.start(AWKWARD)
    session.settle(AWKWARD)
    assert len(runs(session.log)) <= 3
    session.close()
    session.log.rename(folder / "older")
    session.start([AWKWARD[0]], FAKE_CLI_SLEEP="1", TEST_LAST=AWKWARD[9])
    session.started()
    session.editor.key("ctrl-q")
    session.settle([AWKWARD[0], AWKWARD[9]])
    same(list(folder.rglob("x")), [])


def test_every_detail_arrives(micro, folder):
    session = Session(micro, folder)
    session.start(["/a", "/b"])
    session.settle(["/a", "/b"])
    session.close()
    for beat in heartbeats(session.log):
        assert abs(float(beat.pop("time")) - time.time()) < 60
        beat.pop("entity")
        assert beat.pop("plugin").endswith(" micro-hackatime/7.8.9")
        same(beat, {
            "lineno": 3, "cursorpos": 2, "lines": 9, "alternate_language": "lua", "alternate_project": "a b",
            "human_line_changes": -2, "line_additions": 4, "line_deletions": 6, "is_write": True, "is_unsaved_entity": True,
        })


def test_two_windows_send_every_heartbeat_once(micro, folder):
    one, two = Session(micro, folder, "one"), Session(micro, folder, "two")
    names = {session: [f"/{name}/{i}" for i in range(100)] for session, name in ((one, "one"), (two, "two"))}
    for session in (one, two):
        session.start(names[session], TEST_GAP="0.01")
    one.settle(names[one] + names[two], quiet=1)
    one.close()
    two.close()


def test_two_windows_share_what_is_waiting(micro, folder):
    one, two = Session(micro, folder, "one"), Session(micro, folder, "two")
    names = [f"/{i}" for i in range(200)]
    one.start(names, FAKE_CLI_SLEEP="30")
    until(lambda: one.noted("pushed"), "not everything was pushed")
    one.started()
    one.editor.terminal.kill_all()
    one.close()
    make_old(one.outbox)
    one.log.rename(folder / "old")
    for session in (one, two):
        session.start([])
    one.settle(names, quiet=1)
    one.close()
    two.close()


def make_old(outbox):
    for path in [*outbox.glob("sending-*"), *outbox.glob("*.tmp-*")]:
        os.utime(path, (1700000000, 1700000000))


def send_what_was_cut_off(session, quiet=8):
    time.sleep(quiet)
    make_old(session.outbox)
    session.start([], FAKE_CLI_SLEEP="0")


def leave_during_upload(micro, folder, leave, cut_off=False):
    session = Session(micro, folder)
    session.start(["/running"], FAKE_CLI_SLEEP="1")
    session.started()
    leave(session)
    assert session.editor.wait_exit(PATIENCE), "Micro did not close:\n" + session.editor.screen()
    same(runs(session.log), [])
    if cut_off:
        send_what_was_cut_off(session)
        session.settle(["/running"])
        session.close()
        return
    session.settle(["/running"])
    same(len(notes(session.log, "started")), 1)
    session.start([])
    session.settle(["/running"])
    same(len(notes(session.log, "started")), 1)
    session.close()


def test_an_upload_goes_on_after_quitting(micro, folder):
    leave_during_upload(micro, folder, lambda session: session.editor.key("ctrl-q"))


def test_an_upload_goes_on_after_a_typed_quit(micro, folder):
    leave_during_upload(micro, folder, lambda session: session.editor.command("quit"))


def test_an_upload_goes_on_after_the_terminal_closes(micro, folder):
    leave_during_upload(micro, folder, lambda session: session.editor.hang_up(), cut_off=WINDOWS)


def test_an_upload_goes_on_after_micro_crashes(micro, folder):
    leave_during_upload(micro, folder, lambda session: session.editor.terminal.crash())


def quit_with_waiting(micro, folder, leave):
    session = Session(micro, folder, TEST_LAST="/last")
    session.start(["/running", "/waiting"], FAKE_CLI_SLEEP="0.7", TEST_GAP="0.4")
    until(lambda: session.noted("pushed"), "not everything was pushed")
    session.started()
    leave(session)
    assert session.editor.wait_exit(PATIENCE), "Micro did not close:\n" + session.editor.screen()
    session.settle(["/running", "/waiting", "/last"], quiet=1)
    session.close()


def test_waiting_heartbeats_go_out_after_quitting(micro, folder):
    quit_with_waiting(micro, folder, lambda session: session.editor.key("ctrl-q"))


def test_waiting_heartbeats_go_out_after_a_typed_quit(micro, folder):
    quit_with_waiting(micro, folder, lambda session: session.editor.command("quit"))


def test_the_handed_over_upload_survives_the_terminal_closing(micro, folder):
    session = Session(micro, folder, TEST_LAST="/last")
    session.start([], FAKE_CLI_SLEEP="1")
    session.editor.key("ctrl-q")
    session.editor.hang_up()
    session.settle(["/last"])


def test_waiting_heartbeats_go_out_at_the_next_start_after_the_terminal_closes(micro, folder):
    session = Session(micro, folder)
    session.start(["/running", "/waiting"], FAKE_CLI_SLEEP="1", TEST_GAP="0.3")
    until(lambda: session.noted("pushed"), "not everything was pushed")
    session.started()
    session.editor.hang_up()
    assert session.editor.wait_exit(PATIENCE)
    if WINDOWS:
        send_what_was_cut_off(session)
    else:
        until(lambda: len(session.left()) == 1, lambda: f"left {session.left()}")
        same(session.entities(), ["/running"])
        session.start([])
    session.settle(["/running", "/waiting"])
    session.close()


def test_closing_at_any_moment_loses_nothing_and_repeats_nothing(micro, folder):
    ways = [
        lambda editor: editor.key("ctrl-q", gap=0),
        lambda editor: editor.hang_up(),
        lambda editor: editor.terminal.crash(),
    ]
    chance = random.Random()
    seed = chance.randrange(10**6)
    chance.seed(seed)
    accepted = set()
    sessions = [Session(micro, folder, name, FAKE_CLI_SLEEP="0.03") for name in ("one", "two")]
    for turn in range(4 if WINDOWS else 12):
        for session in sessions:
            session.start([f"/{session.file.stem}/{turn}/{i}" for i in range(60)], TEST_GAP="0.004")
        for session in chance.sample(sessions, 2):
            time.sleep(0.2 + chance.random() * 0.15)
            ways[(turn + chance.randrange(2)) % 3](session.editor)
        for session in sessions:
            assert session.editor.wait_exit(PATIENCE), session.editor.screen()
            session.close()
            accepted.update(line[5:] for line in session.noted("beat "))
    log, last = sessions[0].log, sessions[0]
    if WINDOWS:
        time.sleep(8)
    else:
        until(lambda: len(notes(log, "started")) == len(notes(log, "run")), "an upload never ended")
        time.sleep(0.3)
    make_old(last.outbox)
    last.start([])
    until(lambda: not last.left(), lambda: f"seed {seed}, left {last.left()}")
    time.sleep(0.3)
    last.close()
    sent = last.entities()
    assert len(accepted) > (20 if WINDOWS else 100), len(accepted)
    same((seed, sorted(accepted - set(sent))), (seed, []))
    twice = sorted({one for one in sent if sent.count(one) > 1})
    if WINDOWS:
        print(f"     {len(accepted)} heartbeats, {len(twice)} sent twice")
    else:
        same((seed, twice), (seed, []))


def test_a_stopped_computer_sends_again_later(micro, folder):
    session = Session(micro, folder)
    session.start(["/a"], FAKE_CLI_SLEEP="5")
    session.started()
    session.editor.terminal.kill_all()
    session.close()
    session.start([])
    time.sleep(0.5)
    same(session.entities(), [])
    session.close()
    make_old(session.outbox)
    session.start([])
    session.settle(["/a"])
    session.close()


def test_a_cancelled_quit_sends_once_and_goes_on(micro, folder):
    session = Session(micro, folder, TEST_LAST="/last")
    editor = session.start(["/first"], FAKE_CLI_SLEEP="0.3")
    editor.send("typed")
    session.started()
    editor.key("ctrl-q")
    assert editor.wait_for("Save changes"), editor.screen()
    editor.key("esc")
    session.settle(["/first", "/last"])
    editor.command("beat /after")
    session.settle(["/after", "/first", "/last"])
    editor.key("ctrl-q")
    assert editor.wait_for("Save changes"), editor.screen()
    editor.key("n")
    assert editor.wait_exit(PATIENCE)
    session.settle(["/after", "/first", "/last"])
    session.close()


def test_typing_goes_on_during_a_slow_upload(micro, folder):
    session = Session(micro, folder)
    names = [f"/{'long' * 50}/{i}" for i in range(50)]
    editor = session.start(names, FAKE_CLI_SLEEP="1.5")
    session.started()
    slowest = 0
    for i in range(20):
        word = f"w{i}x"
        begun = time.monotonic()
        editor.send(word)
        assert editor.wait_for(word, 2), editor.screen()
        slowest = max(slowest, time.monotonic() - begun)
    same(runs(session.log), [])
    assert slowest < (1 if WINDOWS else 0.3), slowest
    session.settle(names)
    session.close()


def test_quitting_takes_a_few_milliseconds(micro, folder):
    times = []
    for i in range(5):
        session = Session(micro, folder, f"s{i}", TEST_LAST=f"/{i}")
        session.start([])
        session.editor.key("ctrl-q")
        assert session.editor.wait_exit(PATIENCE)
        times.append(float(session.noted("quit")[0].split()[1]))
    session.settle([f"/{i}" for i in range(5)])
    print("     quit took " + ", ".join(f"{one:.1f}" for one in times) + " ms")
    assert min(times) < (1000 if WINDOWS else 10), times
