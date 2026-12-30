import json
import time

from fake_cli import heartbeats, notes
from watch import VERSION, Watch, same, until

KEY = "12345678-1234-4234-8234-123456789abc"


def configured(folder, *settings):
    (folder / "home").mkdir(exist_ok=True)
    (folder / "home" / ".wakatime.cfg").write_text("\n".join(["[settings]", *settings, ""]))


def recorded(it, count):
    until(lambda: len(heartbeats(it.log)) >= count, lambda: f"sent {heartbeats(it.log)}\n{it.editor.screen()}")
    same(len(heartbeats(it.log)), count, "too many heartbeats")


def test_today_shows_the_time(micro, folder):
    with Watch(micro, folder, upload=True) as it:
        it.command("hackatime.today")
        it.shows("Hackatime today: 1 hr 2 mins")
        it.command("hackatime.today")
        it.shows("Hackatime today: 1 hr 2 mins")
        same(len(notes(it.log, "today")), 1, "a second look within a minute asks again")


def test_today_explains_what_went_wrong(micro, folder):
    cases = {
        "104": "API key missing or wrong. See https://hackatime.hackclub.com/setup",
        "102": "Hackatime cannot be reached right now",
        "1": "could not get today's time (code 1). See > hackatime.info",
    }
    for code, message in cases.items():
        place = folder / code
        place.mkdir()
        with Watch(micro, place, upload=True, env={"FAKE_CLI_TODAY_EXIT": code}) as it:
            it.command("hackatime.today")
            it.shows(message)


def test_today_without_any_time_yet(micro, folder):
    with Watch(micro, folder, upload=True, env={"FAKE_CLI_TODAY": " "}) as it:
        it.command("hackatime.today")
        it.shows("no time recorded today yet")


def test_the_status_line_shows_today(micro, folder):
    with Watch(micro, folder, upload=True, settings={"statusformatr": "<$(hackatime.status)>"}) as it:
        it.shows("<1 hr 2 mins>")


def test_the_status_line_can_be_turned_off(micro, folder):
    configured(folder, "api_key = " + KEY, "status_bar_enabled = false")
    with Watch(micro, folder, upload=True, settings={"statusformatr": "<$(hackatime.status)>"}) as it:
        it.shows("<>")
        time.sleep(1.5)
        it.key("down")
        it.shows("<>")
        same(notes(it.log, "today"), [])


def test_the_info_page(micro, folder):
    configured(folder, "api_key = " + KEY)
    with Watch(micro, folder, upload=True) as it:
        recorded(it, 1)
        it.command("hackatime.info")
        for wanted in (
            "Recording:     yes",
            "Last upload:   20",
            ", ok",
            "Waiting:       0 to send",
            "Plugin:        " + VERSION,
            "Micro:         2.0.1",
            "Uploader:      hackatime-cli 9.8.7",
            "API key found: yes",
            "AI chat logs:  on",
            "Hackatime, press Ctrl-q to close",
        ):
            it.shows(wanted)
        assert "12345678" not in it.editor.screen(), it.editor.screen()
        assert "Problem" not in it.editor.screen(), it.editor.screen()


def test_the_info_page_is_never_recorded(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.command("hackatime.info")
        it.shows("press Ctrl-q")
        it.tick(1000)
        it.key("down", "down", "x")
        it.none()
        it.key("ctrl-q")
        beat = it.next()
        same(beat["entity"], str(it.work / "a.txt"))
        assert "press Ctrl-q" not in it.editor.screen()
        assert it.editor.alive()


def test_the_info_page_opens_only_once(micro, folder):
    with Watch(micro, folder) as it:
        for _ in range(3):
            it.command("hackatime.info")
            it.shows("press Ctrl-q")
        same(it.editor.screen().count("press Ctrl-q"), 1)
        it.key("ctrl-q")
        until(lambda: "press Ctrl-q" not in it.editor.screen(), "the page stayed")
        assert it.editor.alive()


def test_the_info_page_shows_what_matters_in_a_small_terminal(micro, folder):
    env = {"TEST_INSTALL": "the download step failed: no network", "TEST_NO_UPLOADER": "yes"}
    with Watch(micro, folder, env=env, cols=80, rows=24) as it:
        it.shows("could not install")
        it.command("hackatime.info")
        it.shows("press Ctrl-q to close")
        it.shows("Recording:     yes, but nothing can be sent")
        it.shows("Problem:       the download step failed: no network")


def test_the_info_page_says_why_nothing_is_recorded(micro, folder):
    configured(folder, "disabled = true")
    with Watch(micro, folder, env={"TEST_NO_UPLOADER": "yes"}) as it:
        it.command("hackatime.info")
        it.shows("no, because disabled = true is set in ~")
        it.shows("Uploader:      not found")
        it.shows("API key found: no")


def test_both_commands_can_be_completed(micro, folder):
    with Watch(micro, folder) as it:
        it.key("ctrl-e")
        it.type("hackatime.i")
        it.key("tab")
        it.shows("> hackatime.info")


def test_the_help_page(micro, folder):
    with Watch(micro, folder) as it:
        it.next()
        it.command("help hackatime")
        it.shows("This plugin records the time you spend coding in Micro")
        it.tick(1000)
        it.key("down")
        it.none()


def test_settings_changed_in_micro_apply_at_once(micro, folder):
    with Watch(micro, folder, env={"TEST_REPO": json.dumps([{"Versions": [{"Version": "9.0.0"}]}])}) as it:
        it.shows("Hackatime 9.0.0 is out")
        it.command("hackatime.info")
        it.shows("9.0.0 is out")
        it.key("ctrl-q")
        it.command("set hackatime.check_updates false")
        it.tick(5)
        until(lambda: opened_without_update(it), "the update is still shown")


def opened_without_update(it):
    it.command("hackatime.info")
    it.shows("press Ctrl-q")
    return "9.0.0 is out" not in it.editor.screen()
