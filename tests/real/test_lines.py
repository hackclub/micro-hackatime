import time

from watch import WINDOWS, Watch, same


def counts(micro, folder, wanted, act, text=None, **options):
    if text is not None:
        (folder / "work").mkdir(exist_ok=True)
        (folder / "work" / "a.txt").write_bytes(text.encode())
    with Watch(micro, folder, **options) as it:
        it.next()
        act(it)
        same(it.counts(), wanted, it.editor.screen())
        same(it.counts(), (0, 0, 0), "the lines were sent twice")


def keys(*names):
    return lambda it: it.key(*names)


def test_typing_in_one_line_is_one_line(micro, folder):
    counts(micro, folder, (0, 1, 1), lambda it: it.type("many letters"))


def test_a_new_line_at_the_end_of_a_line(micro, folder):
    counts(micro, folder, (1, 1, 0), keys("end", "enter", "x"))


def test_enter_in_the_middle_of_a_line(micro, folder):
    counts(micro, folder, (1, 2, 1), keys("right", "enter"))


def test_joining_two_lines(micro, folder):
    counts(micro, folder, (-1, 1, 2), keys("end", "delete"))


def test_joining_an_empty_line(micro, folder):
    counts(micro, folder, (-1, 0, 1), keys("end", "delete"), "one\n\ntwo\n")


def test_deleting_whole_lines(micro, folder):
    counts(micro, folder, (-2, 0, 2), keys("ctrl-k", "ctrl-k"))


def test_deleting_a_selection_of_lines(micro, folder):
    counts(micro, folder, (-2, 0, 2), keys("shift-down", "shift-down", "delete"))


def test_deleting_across_lines(micro, folder):
    counts(micro, folder, (-1, 1, 2), keys("right", "shift-down", "delete"))


def test_duplicating_a_line(micro, folder):
    counts(micro, folder, (1, 1, 0), keys("ctrl-d"))


def test_a_paste_alone_is_no_typing(micro, folder):
    def act(it):
        it.paste_evenly("some pasted words\n" * 10, "(11,1)")

    counts(micro, folder, (0, 11, 1) if WINDOWS else (0, 10, 0), act)


def test_copy_and_paste_inside_micro(micro, folder):
    counts(micro, folder, (2, 4, 2), keys("shift-down", "shift-down", "ctrl-c", "ctrl-v", "ctrl-v"), "a\nb\nc\n")


def test_a_very_large_paste(micro, folder):
    def act(it):
        it.paste_evenly("pasted words here\n" * size, f"({size + 1},1)")
        it.type("x")

    size = 60 if WINDOWS else 300
    counts(micro, folder, (0, size + 1, 1), act)


def test_undo_and_redo(micro, folder):
    def act(it):
        it.key("ctrl-k")
        time.sleep(0.2)
        it.key("ctrl-z", "ctrl-y")

    counts(micro, folder, (-1, 1, 2), act)


def test_undoing_after_the_heartbeat(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.key("end", "enter")
        same(it.counts(), (1, 1, 0))
        it.key("ctrl-z")
        same(it.counts(), (-1, 0, 1))
        it.key("ctrl-y")
        same(it.counts(), (1, 1, 0))


def test_replaceall_with_one_match(micro, folder):
    counts(micro, folder, (0, 1, 1), lambda it: it.command("replaceall three 3"))


def test_replaceall_in_a_long_file(micro, folder):
    text = "".join(f"line {i} {'odd' if i % 2 else 'even'}\n" for i in range(3000))
    counts(micro, folder, (0, 1500, 1500), lambda it: it.command("replaceall odd strange"), text)


def test_replaceall_without_a_match(micro, folder):
    counts(micro, folder, (0, 0, 0), lambda it: it.command("replaceall nowhere x"), "word\n" * 3000)


def test_replaceall_without_a_match_in_different_lines(micro, folder):
    text = "".join(f"line {i}\n" for i in range(3000))
    counts(micro, folder, (0, 0, 0), lambda it: it.command("replaceall nowhere x"), text)


def test_replaceall_here_and_there(micro, folder):
    text = "".join(f"line {i} {'here' if i % 700 in (3, 4) else ''}\n" for i in range(6000))
    counts(micro, folder, (0, 18, 18), lambda it: it.command("replaceall here somewhere"), text)


def test_undoing_a_replaceall(micro, folder):
    def act(it):
        it.command("replaceall word sentence")
        it.look()
        it.key("ctrl-z")

    counts(micro, folder, (0, 500, 500), act, "word\nother\n" * 500)


def test_replaceall_then_typing_elsewhere(micro, folder):
    def act(it):
        it.command("replaceall one 1")
        it.key("ctrl-end", "enter")

    counts(micro, folder, (1, 2, 1), act)


def test_a_macro_is_nobodys(micro, folder):
    def act(it):
        it.key("ctrl-u", "enter", "x", "ctrl-u")
        it.look()
        it.key("ctrl-j", "ctrl-j")

    counts(micro, folder, (0, 0, 0), act)


def test_typing_right_after_a_macro_counts(micro, folder):
    def act(it):
        it.key("ctrl-u", "enter", "ctrl-u")
        it.look()
        it.key("ctrl-j", "enter")

    counts(micro, folder, (1, 1, 0), act)


def test_two_cursors(micro, folder):
    counts(micro, folder, (2, 2, 0), keys("alt-shift-down", "enter"), "\n\n\n\n")


def test_two_cursors_in_two_lines(micro, folder):
    counts(micro, folder, (0, 2, 2), keys("alt-shift-down", "x", "esc"))


def test_windows_line_ends(micro, folder):
    def act(it):
        it.key("end", "enter", "x", "down", "delete")

    counts(micro, folder, (1, 2, 1), act, "one\r\ntwo\r\nthree\r\n")


def test_the_same_file_in_two_splits_counts_once(micro, folder):
    def act(it):
        it.command("vsplit a.txt")
        it.key("end", "enter", "ctrl-w")
        it.key("end", "enter", "x")

    counts(micro, folder, (2, 2, 0), act)


def test_other_files_keep_their_lines(micro, folder):
    with Watch(micro, folder, ("a.txt", "b.txt")) as it:
        it.next()
        it.key("enter")
        it.command("tab b.txt")
        same(it.next()["human_line_changes"], 0)
        it.key("enter", "enter", "alt-,")
        beat = it.next()
        same((beat["entity"][-5:], beat["human_line_changes"], beat["line_additions"]), ("a.txt", 1, 1))
        it.key("alt-.")
        beat = it.next()
        same((beat["entity"][-5:], beat["human_line_changes"], beat["line_additions"]), ("b.txt", 2, 2))


def test_an_automatic_reload_is_nobodys(micro, folder):
    def act(it):
        it.key("enter")
        it.write("a.txt", "\none\nnew\nnew\ntwo\nthree\n")
        it.key("enter")
        it.shows("new")

    counts(micro, folder, (2, 2, 0), act, settings={"reload": "auto"})


def test_a_reload_answered_with_yes_is_nobodys(micro, folder):
    def act(it):
        it.write("a.txt", "one\nnew\nnew\ntwo\nthree\n")
        it.key("down")
        it.shows("Reload file")
        it.key("y")
        it.shows("new")
        it.key("enter")

    counts(micro, folder, (1, 1, 0), act)


def test_a_reload_answered_with_no_keeps_counting(micro, folder):
    def act(it):
        it.write("a.txt", "one\nnew\nnew\ntwo\nthree\n")
        it.key("enter")
        it.shows("Reload file")
        it.key("n", "enter")

    counts(micro, folder, (2, 2, 0), act)


if not WINDOWS:

    def test_a_paste_that_brings_the_reload_question_counts(micro, folder):
        def act(it):
            it.write("a.txt", "one\nnew\n")
            it.editor.paste("pasted\n")
            it.shows("Reload file")
            it.key("n")

        counts(micro, folder, (1, 1, 0), act)


def test_with_reloading_off_edits_still_count(micro, folder):
    def act(it):
        it.write("a.txt", "one\nnew\n")
        it.key("enter")
        it.editor.paste("pasted\n")

    counts(micro, folder, (2, 3, 1) if WINDOWS else (2, 2, 0), act, settings={"reload": "disabled"})


def test_reopening_without_saving_is_nobodys(micro, folder):
    def act(it):
        it.key("enter")
        it.look()
        it.command("reopen")
        it.shows("Save file before reopen")
        it.key("n")

    counts(micro, folder, (0, 0, 0), act)


def test_retab_is_missed_and_later_lines_stay_right(micro, folder):
    def act(it):
        it.command("set tabstospaces on")
        it.command("retab")
        it.key("enter")

    counts(micro, folder, (1, 1, 0), act, "\tone\n\ttwo\n")


def test_moving_a_line_down(micro, folder):
    counts(micro, folder, (0, 1, 1), keys("alt-down"))
