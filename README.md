# Glance

**English** · [简体中文](README.zh-CN.md)

Select text anywhere on Windows, press **Ctrl+Alt+T**, and a small translation card appears next to the pointer. It lives in the tray: no main window, no taskbar button.

![Selecting English in Chrome and pressing Ctrl+Alt+T](docs/popup.png)

## Features

- **Instant**: the card opens the moment you press the shortcut, then the translation streams in.
- **Never steals focus**: your caret, selection and IME stay where they were. Press `Esc` or click elsewhere to close it.
- **Keeps the shape of what you selected**: paragraphs, lists, headings and code come through from browsers, Word and other apps that copy HTML, and the card lays them out the same way.
- **Translation services**: Google (default, no key needed), DeepSeek, or OpenAI. DeepSeek and OpenAI stream the result, and any OpenAI-compatible endpoint works too.
- **Small and light**: a single native exe of about 5 MB that uses no CPU while idle.

## Usage

| Action | How |
| --- | --- |
| Translate the selection | Select text, then press `Ctrl+Alt+T` |
| Close the card | `Esc`, or click anywhere outside it |
| Move the card | Drag it |
| Copy the translation | **复制** (Copy) at the top right (appears when the translation is complete) |
| Translate copied text | Tray menu → **翻译剪贴板中的文字** (translate clipboard) |

Foreign text is translated into Simplified Chinese. Chinese text is translated into English.

## Install

There is no prebuilt download yet. [Build it](#build), then run:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1     # installs to %LOCALAPPDATA%\Programs\Glance
powershell -ExecutionPolicy Bypass -File scripts\uninstall.ps1   # add -Purge to also delete settings and cache
```

## Configuration

The interface is in Chinese. Tray menu → **编辑配置文件** (edit config) opens `%APPDATA%\Glance\config.json` in Notepad. After saving, choose **重新加载配置** (reload config).

```json
{
  "hotkey": "Ctrl+Alt+T",
  "provider": "google",
  "target": "zh-CN",
  "target_when_same": "en",
  "deepseek": { "model": "deepseek-flash", "api_key_env": "DEEPSEEK_API_KEY" },
  "openai":   { "model": "gpt-4o-mini",    "api_key_env": "OPENAI_API_KEY" }
}
```

- `provider` can be `google`, `deepseek` or `openai`. You can also switch it from the tray menu.
- **API keys**: the best place for a key is an environment variable, such as `setx DEEPSEEK_API_KEY "sk-..."`. Glance reads it on every request, so you don't need to restart it. You can also put a key in `api_key`.
- `base_url` and `model` can point at any OpenAI-compatible service.
- Other keys: `max_chars` (default 3000), `cache` (default `true`), and `fallback` (the free service used when Google is rate-limited; set it to `""` to turn it off).

## How it reads the selection

1. **UI Automation** comes first: it reads the selection without pressing keys or touching the clipboard.
2. **Ctrl+C** is the fallback, and also how formatting is captured in browsers. Glance copies the selection, reads it, then puts your clipboard back exactly as it was. It never sends Ctrl+C to a terminal.

Password fields are never read. Apps running as administrator can't be read from a normal-privilege Glance; copy the text and use the tray menu's **翻译剪贴板中的文字** instead.

## Privacy

- Selected text is sent only to the translation service you chose.
- Translations are cached locally in `%APPDATA%\Glance\cache.json` (up to 300 entries). Set `"cache": false` to turn this off, or clear it from the tray menu.
- The log (`glance.log`) records timings and character counts only. It never records text or keys.

## Build

You need Windows 10/11 x64, Visual Studio 2022 with C++ desktop development, Git for Windows, and the MoonBit toolchain (`moon`).

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -Configuration Release   # out\Release\glance.exe
out\Release\glance.exe --selftest
out\Release\glance.exe --smoke deepseek "Hello, world"   # one real request
```

The UI is built on [mbui](https://github.com/AFK-surf/still.fail/tree/main/libs/mbui). `scripts/fetch-stillfail.sh` fetches only that directory, at the commit in `stillfail.lock`.

## Known limitations

- There's no translate-on-select: you always press the shortcut.
- With nothing selected, VS Code copies the current line, so that line is what gets translated.
- The default Google endpoint is unofficial and can be rate-limited. For reliable translation, use DeepSeek or OpenAI.
- The exe isn't code-signed, so SmartScreen may warn on first run. There are no automatic updates.
