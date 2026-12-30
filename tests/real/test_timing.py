import time

from watch import Watch, same


def test_opening_a_file_makes_a_heartbeat(micro, folder):
    with Watch(micro, folder) as it:
        beat = it.next()
        assert abs(beat.pop("time") - time.time()) < 30
        same(beat, {
            "entity": str(it.work / "a.txt"), "lineno": 1, "cursorpos": 1, "lines": 6, "is_write": False,
            "is_unsaved": False, "alternate_project": "work", "human_line_changes": 0, "line_additions": 0, "line_deletions": 0,
        })
        it.none()


def test_typing_without_a_pause_makes_one_every_two_minutes(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        for _ in range(12):
            it.tick(25)
            it.type("a")
        first, second = it.next(2)
        assert 120 < second["time"] - first["time"] < 150, (first, second)
        same(first["human_line_changes"], 0)


def test_moving_waits_for_two_minutes(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.tick(110)
        it.key("down")
        it.none()
        it.tick(11)
        it.key("right")
        beat = it.next()
        same((beat["lineno"], beat["cursorpos"], beat["is_write"]), (2, 2, False))
        it.key("right", "down")
        it.none()


def test_page_down_and_a_click_count_as_moving(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.tick(130)
        it.key("pagedown")
        it.next()
        it.tick(130)
        it.editor.click(5, 2)
        same(it.next()["lineno"], 2)


def test_escape_the_wheel_and_copying_make_nothing(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.tick(130)
        it.key("esc")
        time.sleep(0.2)
        it.editor.click(5, 3, 65)
        it.editor.click(5, 3, 64)
        it.key("ctrl-c")
        it.none()


def test_another_file_counts_at_once(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt", "c.txt")) as it:
        it.next()
        it.command("open b.txt")
        assert it.next()["entity"].endswith("b.txt")
        it.command("tab c.txt")
        assert it.next()["entity"].endswith("c.txt")
        it.key("alt-,")
        assert it.next()["entity"].endswith("b.txt")
        it.command("vsplit a.txt")
        assert it.next()["entity"].endswith("a.txt")
        it.key("ctrl-w")
        assert it.next()["entity"].endswith("b.txt")


def test_a_click_on_the_tab_bar_or_in_a_split_switches(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.command("tab b.txt")
        it.next()
        it.editor.click(4, 1)
        assert it.next()["entity"].endswith("a.txt")
        it.command("vsplit b.txt")
        it.next()
        it.editor.click(5, 4)
        assert it.next()["entity"].endswith("a.txt")


def test_the_same_file_in_a_split_is_no_other_file(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.command("vsplit a.txt")
        it.key("ctrl-w", "ctrl-w")
        it.none()


def test_a_clock_moved_back_does_not_stop_recording(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.tick(-5000)
        it.type("a")
        it.next()
        it.tick(130)
        it.type("a")
        it.next()


def test_a_file_outside_the_folder_has_no_project(micro, folder):
    (folder / "elsewhere.txt").write_text("x\n")
    with Watch(micro, folder, args=[str(folder / "elsewhere.txt")]) as it:
        beat = it.next()
        same(beat["entity"], str(folder / "elsewhere.txt"))
        assert "alternate_project" not in beat, beat


def test_a_new_named_file_is_marked_as_not_saved_yet(micro, folder):
    with Watch(micro, folder, args=["new.lua"]) as it:
        beat = it.next()
        same((beat["entity"], beat["is_unsaved"], beat["language"]), (str(it.work / "new.lua"), True, "lua"))
        it.type("x")
        it.key("ctrl-s")
        beat = it.next()
        same((beat["is_unsaved"], beat["is_write"]), (False, True))


def test_changing_the_folder_keeps_the_file(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.command("cd ..")
        it.type("x")
        it.none()
        beat = it.look()
        same(beat["entity"], str(it.work / "a.txt"))
        same((beat["line_additions"], beat["line_deletions"]), (1, 1))


def test_the_column_counts_utf16_units(micro, folder):
    (folder / "work").mkdir()
    (folder / "work" / "a.txt").write_bytes("\té🎉x\r\nsecond\r\n".encode())
    with Watch(micro, folder) as it:
        it.next()
        it.tick(130)
        it.key("end")
        beat = it.next()
        same((beat["lineno"], beat["cursorpos"], beat["lines"]), (1, 6, 3))


def test_a_selection_counts_from_its_start(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.key("right", "shift-down", "shift-right")
        beat = it.look_without_moving()
        same((beat["lineno"], beat["cursorpos"]), (1, 2))
