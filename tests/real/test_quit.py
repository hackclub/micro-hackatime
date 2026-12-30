import time

from fake_cli import heartbeats
from watch import Watch, same, until


def sent(it, count):
    until(lambda: len(heartbeats(it.log)) >= count, lambda: f"sent {heartbeats(it.log)}\n{it.editor.screen()}")
    time.sleep(0.4)
    found = heartbeats(it.log)
    same(len(found), count, str(found))
    return found


def gone(it):
    assert it.editor.wait_exit(15), it.editor.screen()


def test_typing_quit_sends_the_last_lines(micro, folder):
    with Watch(micro, folder, upload=True) as it:
        sent(it, 1)
        it.key("enter", "ctrl-s")
        sent(it, 2)
        it.key("enter")
        it.editor.command("quit")
        it.shows("Save changes")
        it.key("n")
        gone(it)
        same(sent(it, 3)[-1]["human_line_changes"], 1)


def test_typing_quit_closes_one_split_at_a_time(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.command("vsplit b.txt")
        it.next()
        it.command("quit")
        assert it.next()["entity"].endswith("a.txt")
        assert it.editor.alive()
        it.editor.command("quit")
        gone(it)


def test_after_reload_every_heartbeat_is_made_once(micro, folder):
    with Watch(micro, folder, upload=True) as it:
        sent(it, 1)
        it.key("enter")
        it.command("reload")
        same(sent(it, 3)[1]["human_line_changes"], 1)
        it.key("enter", "ctrl-s")
        same(sent(it, 4)[-1]["human_line_changes"], 1)
        it.key("enter")
        it.editor.command("quit")
        it.shows("Save changes")
        it.key("n")
        gone(it)
        same(sent(it, 5)[-1]["human_line_changes"], 1)


def test_turning_the_plugin_off_and_on(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.key("enter")
        it.command("set hackatime off")
        same(it.next()["human_line_changes"], 1)
        it.key("enter", "ctrl-s")
        it.tick(1000)
        it.key("down")
        it.none()
        it.command("set hackatime on")
        it.next()
        it.key("enter")
        same(it.counts()[0], 1)


def test_what_a_closed_terminal_cut_off_is_sent_at_the_next_start(micro, folder):
    with Watch(micro, folder, upload=True, env={"FAKE_CLI_EXIT": "1"}) as it:
        until(lambda: heartbeats(it.log), "nothing was tried")
        until(lambda: len(list((it.home / ".wakatime" / "micro-hackatime").glob("*.beat"))) == 1, "the file is gone")
        it.editor.hang_up()
        gone(it)
    before = len(heartbeats(it.log))
    with Watch(micro, folder, upload=True) as it:
        until(lambda: len(heartbeats(it.log)) >= before + 2, lambda: str(heartbeats(it.log)))
        until(lambda: not list((it.home / ".wakatime" / "micro-hackatime").glob("*.beat")), "files are left")


def test_turning_on_a_plugin_that_was_off_at_the_start(micro, folder):
    with Watch(micro, folder, settings={"hackatime": False}, wait=False) as it:
        it.editor.wait_for("a.txt", 10)
        it.key("enter")
        it.none(1)
        it.command("set hackatime on")
        it.next()
        it.key("enter")
        same(it.counts()[0], 1)


def test_turning_on_after_a_reload_while_off(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.command("set hackatime off")
        it.command("reload")
        it.key("enter")
        it.command("set hackatime on")
        it.next()
        it.key("enter")
        same(it.counts()[0], 1)


def test_a_file_type_that_is_turned_off_is_left_alone(micro, folder):
    settings = {"*.md": {"hackatime": False}, "ft:lua": {"hackatime": False}}
    with Watch(micro, folder, ("a.txt", "b.md", "c.lua"), settings=settings) as it:
        it.next()
        for name in ("b.md", "c.lua"):
            it.command("vsplit " + name)
            it.key("enter", "ctrl-s")
            it.none(0.6)
        it.command("hackatime.info")
        it.shows("not this file")
        it.key("ctrl-q", "ctrl-q", "ctrl-q", gap=0.3)
        it.key("enter", "ctrl-s")
        same(it.next()["human_line_changes"], 1)


def test_turning_it_off_for_one_file_keeps_the_others(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.command("setlocal hackatime off")
        it.key("enter", "ctrl-s")
        it.none(0.6)
        it.command("vsplit b.txt")
        same(it.next()["entity"], str(it.work / "b.txt"))
        it.key("enter", "ctrl-s")
        same(it.next()["human_line_changes"], 1)
        it.key("ctrl-w")
        it.none()
        it.command("setlocal hackatime on")
        it.key("enter")
        beat = it.next()
        same((beat["entity"], beat["human_line_changes"], beat["line_additions"]), (str(it.work / "a.txt"), 1, 1))


def test_the_info_page_says_when_the_plugin_is_off(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.command("set hackatime off")
        it.command("hackatime.info")
        it.shows("no, because it is turned off. Run: set hackatime on")
