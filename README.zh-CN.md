# Glance

[English](README.md) · **简体中文**

Windows 上的划词翻译：在任意程序里选中文字，按 **Ctrl+Alt+T**，鼠标旁边就会弹出一张小卡片显示译文。Glance 常驻在托盘，没有主窗口，也不占任务栏。

![在 Chrome 里选中英文，按 Ctrl+Alt+T](docs/popup.png)

## 特点

- **立刻弹出**：按下快捷键卡片就出来，译文随后边到边显示。
- **不抢焦点**：原程序的光标、选区和输入法都不受影响。按 `Esc` 或点卡片外面就会关掉。
- **保留格式**：从浏览器、Word 等复制时会带 HTML 的程序里选中内容，段落、列表、标题和代码都会保留，卡片也按这些格式排版。
- **翻译服务**：Google（默认，不用 key）、DeepSeek、OpenAI。DeepSeek 和 OpenAI 用流式输出，也可以接任何兼容 OpenAI 接口的服务。
- **轻量**：单个原生 exe，约 5 MB，空闲时不占 CPU。

## 用法

| 操作 | 方法 |
| --- | --- |
| 翻译选中的文字 | 选中后按 `Ctrl+Alt+T` |
| 关闭卡片 | `Esc`，或点卡片以外的地方 |
| 移动卡片 | 按住卡片拖动 |
| 复制译文 | 点右上角「复制」（译文全部出来后才显示） |
| 翻译已复制的文字 | 托盘菜单「翻译剪贴板中的文字」 |

外文默认翻成简体中文，中文翻成英文。

## 安装

目前还没有现成的下载包。先[自己编译](#编译)，然后运行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1     # 装到 %LOCALAPPDATA%\Programs\Glance
powershell -ExecutionPolicy Bypass -File scripts\uninstall.ps1   # 加 -Purge 会连配置和缓存一起删掉
```

## 配置

托盘菜单「编辑配置文件」会用记事本打开 `%APPDATA%\Glance\config.json`。改完保存后，选「重新加载配置」生效。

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

- `provider` 可以填 `google`、`deepseek` 或 `openai`，也能在托盘菜单里直接切换。
- **API key**：建议放在环境变量里，比如 `setx DEEPSEEK_API_KEY "sk-..."`。Glance 每次请求都会重新读取，改完不用重启。也可以直接填到配置文件的 `api_key` 里。
- `base_url` 和 `model` 可以换成任何兼容 OpenAI 接口的服务。
- 其他选项：
  - `max_chars`：一次最多翻译的字数，默认 3000。
  - `cache`：是否在本机缓存译文，默认 `true`。
  - `fallback`：Google 被限流时改用的免费服务。填 `""` 就不用。

## 怎么读取选中的文字

1. **优先用 UI Automation**：直接读出选中的内容，不按键，也不动剪贴板。
2. **读不到时改用 Ctrl+C**：在浏览器里要保留格式时也走这一步。复制完马上把剪贴板恢复成原来的内容。终端里不会发 Ctrl+C。

密码框一律不读。以管理员身份运行的程序，普通权限的 Glance 读不到它的选区：可以先复制，再用托盘菜单「翻译剪贴板中的文字」。

## 隐私

- 选中的文字只会发给你选择的翻译服务。
- 译文缓存在本机的 `%APPDATA%\Glance\cache.json`，最多 300 条。可以设 `"cache": false` 关掉，或在托盘菜单里清空。
- 日志 `glance.log` 只记录耗时和字数，不记录原文、译文和 key。

## 编译

需要 Windows 10/11 x64、Visual Studio 2022（装「使用 C++ 的桌面开发」）、Git for Windows，以及 MoonBit 工具链（`moon`）。

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -Configuration Release   # 生成 out\Release\glance.exe
out\Release\glance.exe --selftest
out\Release\glance.exe --smoke deepseek "Hello, world"   # 真实请求一次
```

界面基于 [mbui](https://github.com/AFK-surf/still.fail/tree/main/libs/mbui)。`scripts/fetch-stillfail.sh` 只会拉取这一个目录，版本是 `stillfail.lock` 里记录的那个提交。

## 已知限制

- 没有「选中就翻译」，每次都要按快捷键。
- 在 VS Code 里什么都没选时，Ctrl+C 会复制当前整行，所以翻译的就是这一行。
- 默认的 Google 接口不是官方 API，可能会被限流。要稳定的话，请用 DeepSeek 或 OpenAI。
- exe 没有代码签名，第一次运行时 SmartScreen 可能会提示；也没有自动更新。
