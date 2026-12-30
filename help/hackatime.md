# Hackatime

This plugin records the time you spend coding in Micro and sends it to
Hackatime, Hack Club's coding time tracker. It starts by itself.

## Commands

Press `Ctrl-e`, type one of these and press Enter:

* `hackatime.today` shows your coding time today.
* `hackatime.info` shows the versions, whether your API key was found, when
  the last upload was, and the reason if nothing is being recorded.

## API key

Go to https://hackatime.hackclub.com/setup and follow the steps. They save
your key in the file `.wakatime.cfg` in your home folder.

## Today's time in the status line

Add this to `settings.json`, or put `$(hackatime.status)` anywhere in the
format you already use:

```json
"statusformatr": "$(hackatime.status) | $(bind:ToggleHelp): help"
```

## Settings

Change these with `Ctrl-e`, such as `set hackatime.ai_transcripts false`:

* `hackatime.ai_transcripts`: read the chat logs of AI coding tools on this
  computer, to tell time spent with AI apart from other coding time.
  Default: `true`
* `hackatime.check_updates`: look for a new version of this plugin once a day.
  Default: `true`
* `hackatime.cli`: which uploader to look for first. Set it to `wakatime` to
  use a wakatime-cli you installed yourself. Default: `hackatime`
* `hackatime.cli_path`: the full path of an uploader, if you want to pick the
  exact file. On Windows, type it with forward slashes. Default: empty

`set hackatime off` stops recording and `set hackatime on` starts it again.
`setlocal hackatime off` leaves out only the open file.

These go in `.wakatime.cfg`, under `[settings]`:

* `disabled = true` stops recording.
* `status_bar_enabled = false` hides the time in the status line.
* `debug = true` writes a log to `.wakatime/micro-hackatime/hackatime.log` in
  your home folder.
