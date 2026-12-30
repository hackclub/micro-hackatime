import json
import os
import time

from driver import Micro
from fake_cli import heartbeats
from watch import TESTS, VERSION, Watch, same, until

NO_KEY = "Hackatime: API key missing or wrong. See https://hackatime.hackclub.com/setup"
OLD_PLUGIN = "Hackatime: not recording. Run: micro -plugin remove wakatime, then restart it."
REPO = json.dumps([{"Name": "hackatime", "Versions": [{"Version": VERSION}, {"Version": "99.2.0"}]}])


def configured(folder, *settings):
    (folder / "home").mkdir(exist_ok=True)
    (folder / "home" / ".wakatime.cfg").write_text("\n".join(["[settings]", *settings, ""]))


def never(it, text, seconds=1.5):
    time.sleep(seconds)
    assert text not in it.editor.screen(), it.editor.screen()


def other_plugin(folder, name):
    path = folder / "other.lua"
    path.write_text("function init()\nend\n")
    return {name: [path]}


def test_normal_use_is_silent(micro, folder):
    with Watch(micro, folder, upload=True) as it:
        until(lambda: heartbeats(it.log), "nothing was sent")
        never(it, "ackatime")


def test_a_missing_key_is_said_once(micro, folder):
    configured(folder, "debug = false")
    with Watch(micro, folder, upload=True, env={"FAKE_CLI_EXIT": "104", "TEST_MESSAGE_SECONDS": "3"}) as it:
        it.shows(NO_KEY)
        until(lambda: NO_KEY not in it.editor.screen(), "the message stayed")
        it.type("x")
        it.key("ctrl-s")
        until(lambda: len(heartbeats(it.log)) >= 2, "nothing more was sent")
        never(it, NO_KEY)


def test_a_rejected_key_is_said(micro, folder):
    with Watch(micro, folder, upload=True, env={"FAKE_CLI_EXIT": "104"}) as it:
        it.shows(NO_KEY)


def test_a_broken_config_file_is_said(micro, folder):
    with Watch(micro, folder, upload=True, env={"FAKE_CLI_EXIT": "103"}) as it:
        it.shows("Hackatime: could not read ~/.wakatime.cfg")


def test_a_failed_download_is_said(micro, folder):
    with Watch(micro, folder, env={"TEST_INSTALL": "the download step failed: no network", "TEST_NO_UPLOADER": "yes"}) as it:
        it.shows("Hackatime: could not install its uploader (download). See > hackatime.info")
        it.command("hackatime.info")
        it.shows("the download step failed: no network")


def test_messages_wait_for_a_prompt(micro, folder):
    with Watch(micro, folder, upload=True, env={"FAKE_CLI_EXIT": "104", "FAKE_CLI_SLEEP": "1.5"}) as it:
        it.key("ctrl-e")
        it.type("goto 3")
        never(it, NO_KEY, 2.5)
        it.shows("> goto 3")
        it.key("enter")
        it.shows(NO_KEY)
        it.shows("(3,1)")


def test_the_old_plugin_stops_everything(micro, folder):
    with Watch(micro, folder, others=other_plugin(folder, "wakatime"), env={"TEST_MESSAGE_SECONDS": "3"}) as it:
        it.shows(OLD_PLUGIN)
        until(lambda: OLD_PLUGIN not in it.editor.screen(), "the message stayed")
        it.type("x")
        it.key("ctrl-s")
        it.none()
        never(it, OLD_PLUGIN)
        it.command("hackatime.today")
        it.shows(OLD_PLUGIN)


def test_turning_the_old_plugin_off_starts_recording(micro, folder):
    with Watch(micro, folder, others=other_plugin(folder, "wakatime")) as it:
        it.shows(OLD_PLUGIN)
        it.command("set wakatime off")
        time.sleep(1.2)
        it.tick(1)
        it.key("down")
        it.next()


def test_disabled_records_nothing_and_says_nothing(micro, folder):
    configured(folder, "disabled = true")
    with Watch(micro, folder, upload=True) as it:
        it.type("x")
        it.key("ctrl-s")
        never(it, "ackatime")
        same(heartbeats(it.log), [])
        it.command("hackatime.today")
        it.shows("not recording, because disabled = true is set in ~")


def test_a_new_version_is_said_once(micro, folder):
    settings = {"pluginrepos": ["https://raw.githubusercontent.com/hackclub/micro-hackatime/main/repo.json"]}
    text = f"Hackatime 99.2.0 is out, you have {VERSION}. Run: micro -plugin update hackatime"
    with Watch(micro, folder, env={"TEST_REPO": REPO}, settings=settings) as it:
        it.shows(text)
    with Watch(micro, folder, env={"TEST_REPO": REPO}, settings=settings) as it:
        never(it, "99.2.0")
        same(it.notes().count("looked for a new version"), 1, "looked again within a day")


def test_a_new_version_for_other_installs(micro, folder):
    with Watch(micro, folder, env={"TEST_REPO": REPO}) as it:
        it.shows("Hackatime 99.2.0 is out. See github.com/hackclub/micro-hackatime#updating")


def test_the_update_check_can_be_turned_off(micro, folder):
    with Watch(micro, folder, env={"TEST_REPO": REPO}, settings={"hackatime.check_updates": False}) as it:
        never(it, "99.2.0")
        same(it.notes().count("looked for a new version"), 0)


def test_the_debug_log_holds_no_key_and_no_text(micro, folder):
    key = "12345678-1234-4234-8234-123456789abc"
    configured(folder, "api_key = " + key, "debug = true")
    with Watch(micro, folder, upload=True) as it:
        until(lambda: heartbeats(it.log), "nothing was sent")
        it.type("secretword")
        it.key("ctrl-s")
        until(lambda: len(heartbeats(it.log)) >= 2, "the save was not sent")
        log = it.home / ".wakatime" / "micro-hackatime" / "hackatime.log"
        until(lambda: log.exists() and log.read_text().count("upload: ok") >= 2, "nothing was logged")
        text = log.read_text()
        assert "started, micro/" in text and key not in text and "secretword" not in text, text


if os.environ.get("MICRO_OLD"):

    def test_an_old_micro_gets_one_clear_message(_, folder):
        for path in os.environ["MICRO_OLD"].split(os.pathsep):
            place = folder / os.path.basename(path)
            place.mkdir()
            (place / "a.txt").write_text("one\ntwo\n")
            editor = Micro(
                path,
                ["a.txt"],
                home=str(place / "home"),
                config_dir=str(place / "config"),
                plugins={"hackatime": [TESTS.parent / "hackatime.lua", TESTS.parent / "src"]},
                cwd=str(place),
            )
            try:
                until(lambda: editor.wait_for("Hackatime needs Micro 2.0.14 or newer.", 0), editor.screen)
                editor.key("down", "enter", "ctrl-s")
                until(lambda: (place / "a.txt").read_text() == "one\n\ntwo\n", editor.screen)
                editor.command("hackatime.info")
                until(lambda: editor.wait_for("Hackatime needs Micro 2.0.14 or newer.", 0), editor.screen)
                editor.key("ctrl-q")
                assert editor.wait_exit(10), editor.screen()
                assert not (place / "home" / ".wakatime").exists()
            finally:
                editor.kill()


def test_a_wrong_uploader_path_is_said(micro, folder):
    settings = {"hackatime.cli_path": "C:Usersmehackatime-cli.exe"}
    with Watch(micro, folder, settings=settings, env={"TEST_REAL_ENSURE": "yes", "TEST_NO_UPLOADER": "yes"}) as it:
        it.shows("Hackatime: hackatime.cli_path cannot be run. See > hackatime.info")
        it.command("hackatime.info")
        it.shows("hackatime.cli_path cannot be run: C:Usersmehackatime-cli.exe")
        same(it.editor.screen().count("Problem:"), 1)


def test_a_folder_that_cannot_be_written_is_said(micro, folder):
    (folder / "home").mkdir()
    (folder / "home" / ".wakatime").write_text("")
    with Watch(micro, folder, upload=True) as it:
        it.shows("Hackatime: could not save your time. See > hackatime.info")
        it.command("hackatime.info")
        it.shows("1 to send")


def test_no_home_folder_is_said(micro, folder):
    environment = {"HOME": "", "USERPROFILE": "", "WAKATIME_HOME": ""}
    with Watch(micro, folder, env=environment, wait=False) as it:
        it.shows("Hackatime: not recording, because it could not find your home folder.")
        it.key("enter", "ctrl-s")
        it.command("hackatime.info")
        it.shows("Hackatime: not recording, because it could not find your home folder.")
