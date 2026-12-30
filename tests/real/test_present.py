import time

from fake_cli import heartbeats
from watch import WINDOWS, Watch, same, until

SECRET = "zebra quartz"


def test_sitting_idle_makes_nothing(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.tick(1000)
        it.none(1.5)


def test_another_plugin_makes_nothing(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.command("vsplit b.txt")
        it.next()
        it.key("ctrl-w")
        it.next()
        for what in ("move", "edit", "save", "switch"):
            done = it.other(what)
            it.tick(1000)
            done()
            it.none()
        it.key("ctrl-w")
        it.next()
        same(it.counts(), (0, 0, 0))


def test_a_question_from_another_plugin_is_nobody(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        done = it.other("ask")
        it.tick(1000)
        done()
        it.shows("A question")
        it.none()
        it.key("n", "ctrl-end")
        same(it.next()["line_additions"], 0)


def test_lines_of_another_plugin_are_nobodys_after_the_person_returns(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        done = it.other("edit")
        it.tick(1000)
        done()
        it.key("ctrl-end")
        same(it.next()["human_line_changes"], 0)
        it.type("x")
        same(it.counts(), (0, 1, 1))


if not WINDOWS:

    def test_a_paste_through_the_terminal_counts_as_a_person(micro, folder):
        with Watch(micro, folder) as it:
            it.next()
            for _ in range(2):
                it.tick(1000)
                it.editor.paste("pasted\n")
                beat = it.next()
                same((beat["line_additions"], beat["line_deletions"]), (1, 0))


if not WINDOWS:

    def test_an_old_paste_message_does_not_vouch_for_another_plugin(micro, folder):
        with Watch(micro, folder) as it:
            it.next()
            done = it.other("edit", 1.2)
            it.editor.paste("pasted\n")
            it.shows("Pasted clipboard")
            it.tick(1000)
            done()
            it.none()


def test_a_command_after_a_long_break_counts(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.tick(5000)
        it.command("open b.txt")
        assert it.next()["entity"].endswith("b.txt")


def test_letters_in_the_command_bar_are_no_text(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.tick(130)
        it.key("ctrl-e")
        it.shows("\n>")
        it.type("nothing")
        it.key("backspace", "esc")
        it.none()


def test_answers_in_the_command_bar_count(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.command("replace o 0")
        it.shows("Perform replacement")
        it.tick(1000)
        it.key("y")
        beat = it.next()
        same((beat["line_additions"], beat["line_deletions"]), (1, 1))
        it.tick(1000)
        it.key("n")
        it.next()
        it.key("esc")
        it.none()


def test_help_log_and_unnamed_files_are_ignored(micro, folder):
    with Watch(micro, folder, args=[]) as it:
        it.type("hello")
        it.key("enter", "up")
        it.tick(130)
        it.key("down")
        it.command("help")
        it.key("down", "down")
        it.tick(130)
        it.key("down")
        it.command("log")
        it.key("down")
        it.command("term")
        it.type("x")
        it.none()


def test_nothing_is_recorded_while_blocked(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.test_command("block", "on")
        it.key("enter", "enter")
        it.type("hidden")
        it.tick(130)
        it.key("ctrl-s", "down")
        it.none()
        it.test_command("block", "off")
        it.key("up")
        beat = it.next()
        same((beat["human_line_changes"], beat["line_additions"], beat["line_deletions"]), (0, 0, 0))
        it.key("enter")
        same(it.counts()[0], 1)


def test_trouble_inside_never_reaches_the_person(micro, folder):
    it = Watch(micro, folder)
    try:
        it.next()
        it.test_command("trouble", "on")
        it.tick(130)
        for letter in "typed":
            it.type(letter)
        it.key("ctrl-s")
        it.none()
        assert it.editor.alive()
        assert "typed" in it.editor.screen().split("\n")[0], it.editor.screen()
        assert "trouble" not in it.editor.screen(), it.editor.screen()
        assert it.text().startswith("typed")
        assert it.errors()
        it.test_command("trouble", "off")
        it.tick(130)
        it.type("x")
        it.next()
    finally:
        it.editor.kill()


def test_typed_text_is_in_nothing_sent_or_kept(micro, folder):
    with Watch(micro, folder, upload=True) as it:
        it.type(SECRET)
        it.key("enter")
        it.editor.paste(SECRET + "\n")
        it.key("ctrl-z", "ctrl-y")
        it.command("replaceall zebra 'zebra quartz'")
        it.key("ctrl-s")
        until(lambda: any(beat["is_write"] for beat in heartbeats(it.log)), lambda: f"the save was not sent: {it.every()}\n{heartbeats(it.log)}\n{it.editor.screen()}")
        time.sleep(0.5)
        found = [path for path in folder.rglob("*") if path.is_file() and path != it.work / "a.txt"]
        assert len(found) > 5, found
        for path in found:
            if "buffers" not in path.parts and "backups" not in path.parts:
                assert b"quartz" not in path.read_bytes(), path
