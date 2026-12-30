# Micro Hackatime

Records the time you spend coding in [Micro](https://micro-editor.github.io) and sends it to [Hackatime](https://hackatime.hackclub.com), Hack Club's coding time tracker.

You need Micro 2.0.14 or newer (`micro -version` shows yours), on Windows, macOS or Linux.

## Install

1. If you use Micro's `wakatime` plugin, remove it. This plugin records nothing while the old one is there.

   ```sh
   micro -plugin remove wakatime
   ```

2. Go to https://hackatime.hackclub.com/setup and follow the steps. They save your API key in `.wakatime.cfg` in your home folder. Skip this if another plugin on this computer already sends your time to Hackatime.

   The setup replaces the whole file, so add any lines of your own again afterwards, such as `disabled = true` or `sync_ai_disabled = true`.

3. Open Micro's settings with `micro ~/.config/micro/settings.json` and add the `pluginrepos` line, which tells Micro where to find the plugin. If the file already has settings, add only the middle line, with a comma after it.

   ```json
   {
       "pluginrepos": ["https://raw.githubusercontent.com/hackclub/micro-hackatime/main/repo.json"]
   }
   ```

4. Save with `Ctrl-s`, quit with `Ctrl-q`, and run:

   ```sh
   micro -plugin install hackatime
   ```

The next time you open Micro, it starts recording. It also downloads `hackatime-cli`, the small program that sends your time, from [Hack Club's GitHub releases](https://github.com/hackclub/hackatime-cli/releases) and keeps it up to date. Linux and macOS need `curl` or `wget` for that. If you already have `hackatime-cli` on your PATH, the plugin uses that one and leaves updating it to you.

`hackatime-cli` also reads the chat logs that AI coding tools keep on your computer, to mark time as AI coding. To turn that off, press `Ctrl-e` in Micro and type `set hackatime.ai_transcripts false`.

## Use

Press `Ctrl-e`, type one of these and press Enter:

- `hackatime.today` shows your coding time today.
- `hackatime.info` shows whether it's recording, and what's wrong if it isn't.
- `help hackatime` shows a short help page.

New time can take a few minutes to show up.

To see today's time in your status line, add this to `settings.json`:

```json
"statusformatr": "$(hackatime.status) | $(bind:ToggleHelp): help"
```

## Updating

The plugin tells you when a new version is out. Run this, then restart Micro:

```sh
micro -plugin update hackatime
```

## Settings

Change these with `Ctrl-e`, for example `set hackatime.check_updates false`.

| Setting | Default | What it does |
|---|---|---|
| `hackatime` | `true` | Turns recording on or off. Use `setlocal` instead of `set` for the open file only. |
| `hackatime.ai_transcripts` | `true` | Whether AI chat logs may be read. |
| `hackatime.check_updates` | `true` | Whether to look on GitHub for new versions of the plugin, about once a day. |
| `hackatime.cli` | `hackatime` | Set it to `wakatime` to use a `wakatime-cli` you installed yourself. |
| `hackatime.cli_path` | empty | The full path of the program to use instead. On Windows, type it with forward slashes, like `C:/tools/hackatime-cli.exe`. |

These lines work in `.wakatime.cfg`, under `[settings]`:

| Line | What it does |
|---|---|
| `disabled = true` | Stops recording. |
| `status_bar_enabled = false` | Hides the time in the status line. |
| `debug = true` | Writes logs to the `.wakatime` folder, to help find problems. |

## What is sent

- the file's full path, project, git branch, language, and the names of the libraries it imports
- the time, your cursor position, how many lines the file has, how many you added, removed or changed, and whether you saved
- your computer's name, system and time zone, and the versions of Micro, the plugin and `hackatime-cli`
- your API key, so Hackatime knows the time is yours
- details about AI use from AI chat logs, such as the tool, the model, and which files it changed and when

The keys you press, the text you type and the contents of your files are not sent.

If `hackatime-cli` crashes or finds its saved data damaged, it sends Hackatime an error report, which can include file paths. With `debug = true`, the report can also include pieces of your AI chats, with any code in them, so turn that off when you're done.

If you want your time to count for a Hack Club program, don't hide file or project names. Hackatime's [privacy page](https://hackatime.hackclub.com/docs/configuration/privacy) explains those settings.

## Help

Start with `hackatime.info`.

- API key missing or wrong: do step 2 again. Time recorded in the meantime is kept and sent later, and so is time recorded offline.
- Nothing is recorded: a new file needs a name first, so save it with `Ctrl-s`.
- `hackatime-cli` can't be installed: check your internet connection. The plugin tries again about every 10 minutes.
- `hackatime-cli` can't be started: antivirus or a rule set by your school may be blocking it. Put a copy in a folder where programs may run, and set `hackatime.cli_path` to it.

Still stuck? [Open an issue](https://github.com/hackclub/micro-hackatime/issues) and paste what `hackatime.info` says. It can include folder paths with your name in them.

## License

[MIT](LICENSE)
