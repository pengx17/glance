# Glance

**English** · [简体中文](README.zh-CN.md)

Select text anywhere on Windows, press **Ctrl+Alt+T**, and a small translation card appears next to the pointer. It lives in the tray: no main window, no taskbar button.

![Selecting English in Chrome and pressing Ctrl+Alt+T](docs/popup.png)

## Features

- **Instant**: the card opens the moment you press the shortcut, then the translation streams in.
- **Never steals focus**: your caret, selection and IME stay where they were. Press `Esc` or click elsewhere to close it.
- **Keeps the shape of what you selected**: paragraphs, lists, headings and code come through from browsers, Word and other apps that copy HTML, and the card lays them out the same way.
- **Translation services**: Google (default, no key needed), DeepSeek, or OpenAI. DeepSeek and OpenAI stream the result, and any OpenAI-compatible endpoint works too.
- **Small and light**: a single native Windows x64 exe with native Win11 Acrylic glass (`HostBackdropBrush`) that uses no CPU while idle.

## Usage

| Action | How |
| --- | --- |
| Translate the selection | Select text, then press `Ctrl+Alt+T` |
| Close the card | `Esc`, or click anywhere outside it |
| Move the card | Drag it |
| Copy the translation | **复制** (Copy) at the top right (appears when the translation is complete) |
| Translate copied text | Tray menu → **翻译剪贴板中的文字** (translate clipboard) |
| See the last translation again | Press the shortcut with nothing selected |

Foreign text is translated into Simplified Chinese. Chinese text is translated into English.

## Install

Download `glance.exe` (or the portable zip `Glance-<version>-win-x64.zip`) from the [latest GitHub Release](https://github.com/pengx17/glance/releases/latest) and run `glance.exe` directly — no installation required.

Or build from source and install into `%LOCALAPPDATA%\Programs\Glance` with a Start menu shortcut:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1     # installs to %LOCALAPPDATA%\Programs\Glance
powershell -ExecutionPolicy Bypass -File scripts\uninstall.ps1   # add -Purge to also delete settings and cache
```

## Configuration

The interface is in Chinese. Tray menu → **设置…** (Settings) opens the settings window. Every change applies as soon as you make it; there's nothing to save or reload.

| Tab | What's there |
| --- | --- |
| 常规 (General) | Shortcut (click the box and press the new combination), start at login, target language, the language to use when the text is already in the target language, and the maximum length translated |
| 翻译服务 (Services) | Google, DeepSeek or OpenAI; the MyMemory fallback for Google; and, for DeepSeek and OpenAI, the API key, endpoint (`base_url`) and model. Any OpenAI-compatible service works |
| 缓存 (Cache) | Turn the local translation cache on or off, and clear it |

**API keys**: type one into the settings, or leave it empty and set an environment variable such as `setx DEEPSEEK_API_KEY "sk-..."`. The settings show which one is in use. Glance reads the variable on every request, so you don't need to restart it.

### config.json (advanced)

All settings live in `%APPDATA%\Glance\config.json`. Tray menu → **编辑配置文件** (edit config) opens it in Notepad; after saving, choose **重新加载配置** (reload config).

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

- `provider` can be `google`, `deepseek` or `openai`.
- `api_key` holds a key typed into the settings; `api_key_env` names the environment variable read when it's empty.
- Other keys: `base_url`, `max_chars` (default 20000, counting words only, not blanks or Markdown marks; Google stops at 5000), `cache` (default `true`), and `fallback` (`"mymemory"`, or `""` for none).

## How it reads the selection

1. **UI Automation** comes first: it reads the selection without pressing keys or touching the clipboard.
2. **Ctrl+C** is the fallback, and also how formatting is captured in browsers. Glance copies the selection, reads it, then puts your clipboard back exactly as it was. It never sends Ctrl+C to a terminal.

Password fields are never read. Apps running as administrator can't be read from a normal-privilege Glance; copy the text and use the tray menu's **翻译剪贴板中的文字** instead.

## Privacy

- Selected text is sent only to the translation service you chose.
- Translations are cached locally in `%APPDATA%\Glance\cache.json` (up to 300 entries). Turn this off or clear it in Settings → 缓存 (Cache).
- The log (`glance.log`) records timings and character counts only. It never records text or keys.

## Build

You need Windows 10/11 x64, Visual Studio 2022 with C++ desktop development, clang (LLVM or [llvm-mingw](https://github.com/mstorsjo/llvm-mingw)), and a `pionc` built from [Pion](https://github.com/AFK-surf/pion). Check out [Invar](https://github.com/AFK-surf/invar) next to this repository, at the commit pinned in `.github/workflows/windows.yml` (build `pionc` from the Pion commit pinned there too), and fetch the WebView2 SDK once with `sh ../invar/packages/host/tools/fetch-webview2.sh`.

```powershell
$env:PIONC = "..\pion\out\pionc_release.exe"
powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -Configuration Release   # out\Release\glance.exe
out\Release\glance.exe --selftest
out\Release\glance.exe --smoke deepseek "Hello, world"   # one real request
```

The UI is written in Pion on [Invar](https://github.com/AFK-surf/invar); the Windows side (tray, shortcut, reading the selection, HTTP) is plain C/C++ in `native/`.

## Known limitations

- There's no translate-on-select: you always press the shortcut.
- With nothing selected, VS Code copies the current line, so that line is what gets translated.
- The default Google endpoint is unofficial and can be rate-limited. For reliable translation, use DeepSeek or OpenAI.
- The exe isn't code-signed, so SmartScreen may warn on first run. There are no automatic updates.

## License

[MIT](LICENSE)
