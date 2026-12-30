import json
import os
import time

from fake_cli import heartbeats
from watch import COUNTS, Watch, same, until


def test_every_way_of_saving_counts(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.type("a")
        it.key("ctrl-s")
        same(it.next()["is_write"], True)
        it.type("b")
        it.command("save")
        same(it.next()["is_write"], True)
        it.type("c")
        it.command("save other.txt")
        beat = it.next()
        same((beat["is_write"], beat["entity"]), (True, str(it.work / "other.txt")))
        it.none()


def test_a_save_that_changes_nothing_counts_when_the_cursor_moved(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        for name in ("ctrl-s", "ctrl-s"):
            it.key("down")
            time.sleep(0.05)
            it.key(name)
            same(it.next()["is_write"], True)


def test_a_repeated_save_in_place_is_dropped_for_ten_minutes(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.key("ctrl-s")
        it.next()
        it.tick(590)
        it.key("ctrl-s")
        it.none()
        it.tick(610)
        it.key("ctrl-s")
        same(it.next()["is_write"], True)


def test_autosave_counts_only_while_a_person_is_there(micro, folder):
    with Watch(micro, folder, settings={"autosave": 1}) as it:
        it.next()
        it.type("a")
        same(it.next()["is_write"], True)
        done = it.other("edit", 0.2)
        it.tick(1000)
        done()
        it.none(1.5)
        assert "other" in it.text()


def test_saving_all_counts_the_current_file(micro, folder):
    config = folder / "config"
    config.mkdir()
    (config / "bindings.json").write_text(json.dumps({"F5": "SaveAll"}))
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.type("x")
        it.command("tab b.txt")
        it.next()
        it.type("y")
        it.editor.send("\x1b[15~")
        beat = it.next()
        same((beat["is_write"], beat["entity"]), (True, str(it.work / "b.txt")))
        assert it.text("a.txt").startswith("x")
        it.none()


def test_a_failed_save_is_no_save(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.type("a")
        it.command("save missing/folder/x.txt")
        it.none()
        same(it.look()["is_write"], False)


def test_a_reload_is_no_save(micro, folder):
    with Watch(micro, folder, settings={"reload": "auto"}) as it:
        it.next()
        it.type("mine")
        it.write("a.txt", "new\ntext\n")
        it.key("down")
        it.shows("new")
        it.none()


def test_a_reload_that_brings_the_same_text_is_no_save(micro, folder):
    with Watch(micro, folder, settings={"reload": "auto"}) as it:
        it.next()
        it.type("x")
        it.write("a.txt", "x" + it.text())
        it.key("down")
        it.none()


def test_an_unnamed_file_counts_from_its_first_save(micro, folder):
    with Watch(micro, folder, args=[]) as it:
        it.type("hello")
        it.key("enter", "ctrl-s")
        it.shows("Filename:")
        it.type("fresh.txt")
        it.key("enter")
        beat = it.next()
        same((beat["entity"], beat["is_write"]), (str(it.work / "fresh.txt"), True))
        same((beat["human_line_changes"], beat["line_additions"], beat["line_deletions"]), (0, 0, 0))
        it.key("enter")
        same(it.counts()[0], 1)


def test_the_last_line_added_by_a_save_is_nobodys(micro, folder):
    (folder / "work").mkdir()
    (folder / "work" / "a.txt").write_bytes(b"one\ntwo")
    with Watch(micro, folder) as it:
        it.next()
        it.key("enter", "ctrl-s")
        beat = it.next()
        same((beat["human_line_changes"], beat["line_additions"], beat["line_deletions"]), (1, 1, 0))
        same(it.text(), "\none\ntwo\n")
        same(it.counts(), (0, 0, 0))


def test_closing_a_tab_keeps_its_lines_and_its_save(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.command("tab b.txt")
        it.next()
        it.key("enter", "ctrl-q")
        it.shows("Save changes")
        left = it.next()
        same((left["entity"], left["is_write"], left["human_line_changes"]), (str(it.work / "b.txt"), False, 1))
        it.key("y")
        saved, back = it.next(2)
        same((saved["entity"], saved["is_write"], saved["human_line_changes"]), (str(it.work / "b.txt"), True, 0))
        assert back["entity"].endswith("a.txt")


def test_closing_a_tab_with_autosave_on_is_a_save(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt"), settings={"autosave": 600}) as it:
        it.next()
        it.command("tab b.txt")
        it.next()
        it.key("enter", "ctrl-q")
        left, saved, back = it.next(3)
        same([beat["is_write"] for beat in (left, saved, back)], [False, True, False])
        same(left["human_line_changes"], 1)


def sent_after(it, leave, wanted):
    leave()
    assert it.editor.wait_exit(10), it.editor.screen()
    until(lambda: len(heartbeats(it.log)) >= wanted, lambda: f"sent {heartbeats(it.log)}")
    time.sleep(0.4)
    found = heartbeats(it.log)
    same(len(found), wanted, str(found))
    return found[-1]


def test_quitting_right_after_an_edit_sends_its_lines(micro, folder):
    with Watch(micro, folder, upload=True) as it:
        until(lambda: heartbeats(it.log), "the first heartbeat was not sent")
        it.key("enter")
        last = sent_after(it, lambda: it.key("ctrl-q", "n"), 2)
        same((last["human_line_changes"], last["line_additions"]), (1, 1))


def test_quitting_without_changes_sends_nothing_more(micro, folder):
    with Watch(micro, folder, upload=True) as it:
        until(lambda: heartbeats(it.log), "the first heartbeat was not sent")
        it.key("down")
        sent_after(it, lambda: it.key("ctrl-q"), 1)


def lines_by_file(it):
    return {
        os.path.basename(beat["entity"]): tuple(beat.get(name, 0) for name in COUNTS)
        for beat in heartbeats(it.log)[-2:]
    }


def bind(folder, bindings):
    (folder / "config").mkdir()
    (folder / "config" / "bindings.json").write_text(json.dumps(bindings))


def test_quitting_everything_sends_the_lines_of_every_file(micro, folder):
    bind(folder, {"F5": "QuitAll"})
    with Watch(micro, folder, ("a.txt", "b.txt", "c.txt"), upload=True) as it:
        until(lambda: len(heartbeats(it.log)) == 1, "the first heartbeat was not sent")
        it.command("tab c.txt")
        until(lambda: len(it.every()) == 2, "opening c.txt was not recorded")
        it.command("tab b.txt")
        until(lambda: len(it.every()) == 3, "opening b.txt was not recorded")
        it.command("tabswitch 1")
        until(lambda: len(it.every()) == 4, "going back was not recorded")
        it.key("enter", "enter", "ctrl-s")
        until(lambda: len(it.every()) == 5, "the save was not recorded")
        it.key("enter")
        it.command("tabswitch 3")
        until(lambda: len(it.every()) == 6, "going to b.txt was not recorded")
        it.key("enter", "enter")

        def leave():
            it.editor.send("\x1b[15~")
            it.shows("Quit micro?")
            it.key("y")

        sent_after(it, leave, 8)
        same(lines_by_file(it), {"a.txt": (1, 1, 0), "b.txt": (2, 2, 0)})


def test_a_cancelled_quit_of_everything_counts_lines_once(micro, folder):
    bind(folder, {"F5": "QuitAll"})
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.key("enter")
        it.command("tab b.txt")
        it.next()
        it.editor.send("\x1b[15~")
        it.shows("Quit micro?")
        beat = it.next()
        same((os.path.basename(beat["entity"]), beat["human_line_changes"]), ("a.txt", 1))
        it.key("esc", "down", "up")
        it.none()
        it.command("tabswitch 1")
        same(it.next()["human_line_changes"], 0)


def test_lines_of_a_file_that_was_replaced_are_sent_when_quitting(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt"), upload=True) as it:
        until(lambda: len(heartbeats(it.log)) == 1, "the first heartbeat was not sent")
        it.key("enter", "ctrl-s")
        until(lambda: len(it.every()) == 2, "the save was not recorded")
        it.key("enter", "ctrl-s")
        until(lambda: len(it.every()) == 3, "the second save was not recorded")
        it.key("enter")
        it.command("open b.txt")
        it.shows("Save changes")
        it.key("n")
        until(lambda: len(it.every()) == 4, "opening b.txt was not recorded")
        sent_after(it, lambda: it.key("ctrl-q"), 5)
        same(lines_by_file(it), {"a.txt": (1, 1, 0), "b.txt": (0, 0, 0)})


def test_a_cancelled_quit_counts_lines_once(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.key("enter", "ctrl-q")
        it.shows("Save changes")
        same(it.next()["human_line_changes"], 1)
        it.key("esc", "enter")
        same(it.counts()[0], 1)


def test_closing_one_split_goes_on_recording(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.command("vsplit b.txt")
        it.next()
        it.key("ctrl-q")
        assert it.next()["entity"].endswith("a.txt")
        it.key("enter")
        same(it.counts()[0], 1)


def test_lines_follow_a_file_to_its_new_name(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.key("enter", "enter", "enter")
        it.command("save other.txt")
        beat = it.next()
        same((beat["entity"], *(beat[name] for name in COUNTS)), (str(it.work / "other.txt"), 3, 3, 0))
        it.command("vsplit a.txt")
        beat = it.next()
        same((beat["entity"], *(beat[name] for name in COUNTS)), (str(it.work / "a.txt"), 0, 0, 0))
