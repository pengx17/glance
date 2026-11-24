# Glance

Windows 上的划词翻译：在任意程序里选中文字，按 **Ctrl+Alt+T**，光标旁立刻弹出一张毛玻璃小卡片，译文流式写进去。没有主窗口、不占任务栏，常驻在通知区域（托盘）。

![在 Chrome 里选中英文，按 Ctrl+Alt+T](docs/popup.png)

技术路线基于 [AFK-surf/pion](https://github.com/AFK-surf/pion) + [AFK-surf/invar](https://github.com/AFK-surf/invar) + [AFK-surf/pion-packages](https://github.com/AFK-surf/pion-packages)：界面和逻辑用纯 Pion 写在 Invar 上，系统相关的部分是一层薄 Win32 原生代码（`native/`），零本地框架补丁（透明子窗口和 1024² 图集均调用 Invar 上游宿主 API）。

## 用法

| 操作 | 说明 |
| --- | --- |
| 选中文字 → **Ctrl+Alt+T** | 在光标旁弹出译文 |
| **Esc**，或点卡片以外的地方 | 关闭卡片（按键和点击照常传给原来的程序） |
| 卡片右上角「复制」（译文全部显示后出现） | 复制完整译文 |
| 按住卡片拖动（「复制」按钮除外） | 把卡片挪开，不会抢走原程序的焦点 |
| 托盘菜单「翻译剪贴板中的文字」 | 翻译已复制的文字（适合读不到选区的程序） |

- 英文等外文默认译成简体中文；选中的是中文时译成英文（`target_when_same`）。
- 弹出卡片不会抢走焦点：原程序的光标、选区和输入法都保持不变。
- 卡片背后是系统的 Acrylic 毛玻璃（DWM 实时模糊，叠在任何内容上都是玻璃），系统圆角、系统阴影；里面的内容弹出时淡入并上浮几个点，关闭时淡出。
- 只用快捷键唤出，不做「选中即弹出」。
- 卡片贴着光标出现，自动避开屏幕边缘（下面放不下就放到光标上方），多显示器和不同缩放比例下按光标所在显示器的 DPI 计算大小。
- 按下快捷键卡片立刻弹出（不等取词、不等网络），先放一根细的呼吸光标；原文读到就显示，译文边到边写（DeepSeek / OpenAI 走流式接口，Google 一次返回）。没有进度条；网络出错时卡片里直接写原因。
- 流式译文按片段到达的节奏逐字打出来，每个字淡入；全部到齐后会更快地追上。卡片顶部的服务名一行固定不动，只有底部随译文逐行长高，窗口高度用约 150 ms 的缓动跟上，不会一跳一跳。拖动过的卡片在继续长高时留在你放的位置。
- 格式保留：在浏览器或 Word 里选中多行（跨段落、带列表）时，Glance 拿到这段内容的 HTML，转成 Markdown（标题、段落、列表、行内代码、代码块、粗体）再翻译；DeepSeek / OpenAI 会被要求保留这些结构，只翻文字，代码、路径和链接原样保留。卡片按 Markdown 排版：列表有圆点和悬挂缩进，行内代码用等宽字加浅底，代码块单独一块底色。「复制」复制的是 Markdown 文本。
- 卡片里的文字从不截断成「…」：原文最多显示三行，超出部分可以滚动查看；卡片最高为所在显示器工作区的 60%（且不超过 440 pt），译文超出部分在卡片里滚动。
- 原文超过 `max_chars`（默认 3000 字）只翻译前面这部分，卡片里会写「原文共 N 字，只翻译了前 3000 字」。

### 取词方式

1. **UI Automation**（优先）：读取当前焦点控件的 TextPattern 选区，不按任何键、不碰剪贴板。Word、Chrome/Edge 网页、Windows Terminal、记事本、大多数 WinUI/WPF 程序都走这条路。
   - 例外：在浏览器（Chrome、Edge、Firefox、Brave 等）或 Word / Outlook / OneNote 里读到**多行**时，为了拿到 HTML 保留格式，会再走一次下面的复制（剪贴板同样原样还原）；复制失败就用 UIA 读到的纯文字。只选一行时不复制。
   - 走复制时，程序如果同时往剪贴板放了 HTML（比如 monoid 复制消息时），就按 HTML 保留格式；VS Code 等代码编辑器复制出的 HTML 只是代码配色，不用。
2. **模拟 Ctrl+C**（回退）：UIA 读不到时，先等你松开快捷键，再给前台程序发 Ctrl+C，读出剪贴板文字，然后把剪贴板**原样还原**（所有内存格式的数据；还原时带上 `ExcludeClipboardContentFromMonitorProcessing` 标记，不会在 Win+V 历史里多出一条）。如果这期间你自己又复制了新内容，就不还原，以免覆盖。
   - 终端（Windows Terminal、conhost、mintty 等）**不会**走这一步：终端里 Ctrl+C 可能中断正在运行的程序。
   - 密码框不读取。

## 安装与卸载

构建见下文。装到当前用户（`%LOCALAPPDATA%\Programs\Glance\glance.exe`，并建开始菜单快捷方式）：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1
```

便携版：`packaging\pack-portable.ps1` 生成 `out\dist\Glance-<版本>-win-x64.zip`，解压后直接运行 `glance.exe`。

**卸载**：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\uninstall.ps1          # 保留配置和缓存
powershell -ExecutionPolicy Bypass -File scripts\uninstall.ps1 -Purge   # 连 %APPDATA%\Glance 一起删
```

卸载会：退出正在运行的 Glance；删除开机自启项（只删 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 下名为 `Glance` 的值）；删除开始菜单快捷方式、程序目录和着色器缓存（`%LOCALAPPDATA%\Glance`）。Glance 不写其他注册表项，不改输入法或任何系统设置。

便携版直接删掉文件夹即可；如果在托盘菜单里开过「开机时启动」，先在菜单里关掉，或运行一次 `uninstall.ps1`。

## 配置

托盘菜单 →「编辑配置文件」会用记事本打开 `%APPDATA%\Glance\config.json`，改完后选「重新加载配置」即可生效（快捷键也会重新注册）。

```json
{
  "hotkey": "Ctrl+Alt+T",
  "provider": "google",
  "target": "zh-CN",
  "target_when_same": "en",
  "max_chars": 3000,
  "cache": true,
  "fallback": "mymemory",
  "openai": {
    "base_url": "https://api.openai.com/v1",
    "model": "gpt-4o-mini",
    "api_key_env": "OPENAI_API_KEY",
    "api_key": ""
  },
  "deepseek": {
    "base_url": "https://api.deepseek.com/v1",
    "model": "deepseek-flash",
    "api_key_env": "DEEPSEEK_API_KEY",
    "api_key": ""
  }
}
```

| 键 | 含义 |
| --- | --- |
| `hotkey` | 快捷键，如 `Ctrl+Alt+T`、`Ctrl+Shift+F1`、`Alt+Space`、`Win+Shift+;`。修饰键 Ctrl/Alt/Shift/Win，按键支持字母、数字、F1–F24、Space 等。单独一个字母不行（F 键可以）。 |
| `provider` | `google`（默认，免密钥）、`openai`、`deepseek`。也可以在托盘菜单里直接切换。 |
| `target` | 目标语言，默认 `zh-CN`。 |
| `target_when_same` | 原文已经是中文时译成什么，默认 `en`。 |
| `max_chars` | 一次最多翻译多少字（50–20000），默认 3000。 |
| `cache` | 是否在本机缓存译文，默认 `true`。 |
| `fallback` | Google 连不上或被限流时改用的免费服务，默认 `mymemory`（只用于 450 字节以内的短文本）；填 `""` 关闭。 |

### 快捷键冲突

快捷键被别的程序占用时，Glance 会弹出系统通知，托盘菜单第一项变成「快捷键 … 被占用，点此修改」。点它打开配置文件，把 `hotkey` 换成别的组合，保存后选「重新加载配置」。

### 用自己的 API key（OpenAI / DeepSeek）

推荐用环境变量，key 不落在任何文件里：

```powershell
setx OPENAI_API_KEY "sk-..."      # 或
setx DEEPSEEK_API_KEY "sk-..."
```

`setx` 写入的是用户环境变量；Glance 每次请求时都会读一次（先读自己进程的环境，再读 `HKCU\Environment`），所以**不用重启 Glance**。然后在托盘菜单里选「OpenAI」或「DeepSeek」。

也可以把 key 填到配置文件对应的 `api_key` 里（`%APPDATA%\Glance` 只有你自己的账户和管理员能读）。`api_key_env` 可以改成任意变量名；`base_url`、`model` 可以换成任何 OpenAI 兼容的服务。

key 只用在发往该服务的 HTTPS 请求头里：不写日志、不进缓存、不出现在错误提示中（服务返回 401 时 Glance 只显示自己的提示，不转述服务的原话，因为那里面可能带着 key 的片段）。

## 数据与隐私

- 选中的文字会发给你选的翻译服务（默认是 Google 翻译的公开网页端点 `translate.googleapis.com`；Google 不可用时短文本发给 MyMemory，可以用 `fallback` 关掉）。
- 缓存：`%APPDATA%\Glance\cache.json`，保存原文和译文，最多 300 条，最久未用的先删。可在配置里关掉（`cache: false`），或在托盘菜单「清空翻译缓存」。
- 日志：`%APPDATA%\Glance\glance.log`，只记事件、耗时、字数、程序名，不记原文、译文和 key；超过 1 MB 重新开始。
- 网络请求走系统的 WinHTTP，自动使用系统代理设置。

## 构建

需要：Windows 10/11 x64、Visual Studio 2022（C++ 桌面开发）、`clang`/`clang++`（支持 `--target=x86_64-pc-windows-msvc`）、Pion 编译器（`pionc`，通过 `PIONC` 环境变量或 `PATH`），以及 `pion.toml` 引用的 `AFK-surf/invar`（Windows 宿主已放好 WebView2 SDK）和 `AFK-surf/pion-packages`。

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -Configuration Release   # out\Release\glance.exe
powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -Configuration Debug     # out\Debug\glance.exe
```

不再需要本地 `patches/` 补丁：透明无边框子窗口（`mb_app_next_clear`）和紧凑字形图集（`mb_render_set_atlas_size(1024)`）均已上游到 `AFK-surf/invar`。构建产物在 `out/`，不进 git。

### 自检

```powershell
out\Release\glance.exe --selftest                       # 快捷键解析、截断、目标语言、各服务的请求/响应解析、缓存、配置、弹窗定位
out\Release\glance.exe --smoke "Hello, world"           # 用配置里的服务真实请求一次
out\Release\glance.exe --smoke deepseek "Hello, world"  # 指定服务
```

### 真机端到端测试

`tools/drive.ps1 -Phase chrome|terminal|vscode` 在当前桌面上：开一个测试窗口（Chrome 用独立的临时 profile，VS Code 用独立的临时 user-data-dir，Windows Terminal 开新窗口）写入英文 → 选中 → 把鼠标放到选区末尾 → 按 Ctrl+Alt+T → 截图（特写、整屏、卡片）→ 按 Esc，Chrome 那一轮再按一次快捷键并点卡片外面验证「点外面关闭」，最后关掉测试窗口。每次按键前都会确认前台窗口确实是它自己开的测试窗口，不是就停下。剪贴板只记录格式列表和文本哈希，用来核对还原，不记录内容。它会动真实的鼠标和键盘，请在没人用这台电脑时运行。

`tools/stream-test.ps1 [-Provider mock|deepseek]` 录流式显示：临时退出已安装的 Glance，用单独的数据目录（`GLANCE_DATA_DIR`）起一个测试实例，接本地模拟的流式服务（`tools/mock-sse.ps1`，不需要 key）或 DeepSeek（key 从 `DEEPSEEK_API_KEY` 环境变量读：当前进程的，或用户环境变量里的，不写进配置），跑 `drive.ps1 -Phase stream` 连续抓帧，最后关掉测试实例、重新启动已安装的 Glance。抓帧前会等屏幕空闲（不在 still.fail 的任务里运行时，半分钟内有人动过键盘鼠标就直接不跑）。

### 命令行

| 参数 | 作用 |
| --- | --- |
| （无） | 启动；已在运行时只提示一下 |
| `--translate` | 让正在运行的 Glance 读取当前选区并翻译（和按快捷键一样） |
| `--text "<文字>"` | 翻译给定的文字 |
| `--config` | 用记事本打开配置文件 |
| `--quit` | 退出正在运行的 Glance |

## 代码结构

```
pion.toml            Pion 包清单（依赖 invar 与 pion-packages/json，声明 [link.windows]）
src/                 纯 Pion 界面与逻辑
  main.pion          启动、托盘菜单、取词→翻译→显示的流程
  popup.pion         弹出卡片（Invar 视图树）和定位计算
  markdown.pion      HTML → Markdown 与 Markdown 分块解析
  translate.pion     各翻译服务的请求构造与响应解析（纯函数）
  config.pion        配置文件、快捷键解析
  cache.pion         本地缓存（LRU）
  selftest.pion      --selftest / --smoke
  platform.pion      Win32 C FFI 包装与 UTF-8 / JSON 辅助
native/              薄 Win32 原生层（无 MoonBit 运行时依赖）
  platform_win.c     单实例、托盘、全局快捷键、弹窗窗口样式与位置、关闭用的低级钩子、文件、日志、开机自启
  grab_win.cpp       取词：UI Automation，回退到 Ctrl+C + 剪贴板还原
  http_win.c         WinHTTP 请求（后台线程）
assets/              图标（scripts/make-icon.ps1 生成）与资源脚本
scripts/             build / install / uninstall / make-icon
packaging/           pack-portable.ps1（便携 zip）
tools/               开发用：drive.ps1（真机端到端测试），stream-test.ps1（流式显示录屏）
```

## 资源占用

开发机（i9-14900K、RTX 5080、4K 150% 缩放）上常驻、弹过几次卡片之后：工作集约 100 MB，私有内存约 100 MB，独占显存约 35 MB，空闲 10 秒 CPU 0 ms。显存大头是 Invar 的 D3D11 渲染器（交换链和着色器）；字形图集在启动时通过 `mb_render_set_atlas_size(1024)` 从 4096² 缩到 1024²（显存少约 60 MB）。

## 已知限制

- **以管理员身份运行的程序**：普通权限的 Glance 读不到它们的选区，也不能给它们发按键（Windows 的 UIPI 限制）。卡片会说明原因；可以复制后用托盘「翻译剪贴板中的文字」。
- **只有快捷键，没有「划词即译」**：选中后不会自动弹出，需要按快捷键。
- **VS Code 等 Electron 程序**：UIA 不一定拿得到选区，会回退到 Ctrl+C；VS Code 在**什么都没选**时按 Ctrl+C 会复制整行，所以此时翻译的是当前行。
- **Chrome**：第一次被 UIA 访问时 Chrome 才开启无障碍树，偶尔第一次会回退到 Ctrl+C，之后走 UIA。
- **终端**：只用 UIA，不发 Ctrl+C（Windows Terminal 的焦点元素本身没有 TextPattern，Glance 会在窗口里找它的文本控件读选区）。不提供 UIA 选区的终端请复制后用托盘菜单翻译。
- **Word**：开发机上没有装 Office，没有实测；Word 的正文支持 UIA TextPattern，按设计走 UIA，读不到时回退到 Ctrl+C。
- **剪贴板回退**：被复制出来的那段文字仍会被目标程序写进剪贴板历史（Win+V）一次（在浏览器里选多行翻译时也是这样，因为要拿 HTML）；位图类的 GDI 格式（CF_BITMAP 等）不单独保存，靠 CF_DIB 还原。
- **默认的 Google 端点不是官方 API**：免密钥但可能限流（429）或变更；被限流时短文本会改用 MyMemory（每天有免费额度）。需要稳定性请配 OpenAI / DeepSeek 的 key。
- 没有 OCR、没有朗读（TTS）、没有查词典模式、没有设置界面（直接编辑 JSON）。
- 安装包和 exe 都**没有 Authenticode 签名**，首次运行 SmartScreen 可能提示；没有自动更新（PinShot 的 ECDSA 校验更新通道尚未接入）。
