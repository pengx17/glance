// Windows Bob: the words selected in any program translated in a popup by the pointer, as Bob does it on a Mac, on
// mbui as PinShot is made (the UI and what it does in MoonBit; what is the system's in a thin native side). One run per
// person, kept in the notification area; its shortcut (Ctrl+Alt+T by default) reads the selection (grab_win.cpp), the
// words go to the translation service the settings name (translate.mbt), and the answer shows in the popup (popup.mbt)
// till Escape or a click outside it.
//
//   bob.exe                  the run (started again: the one running says it runs)
//   bob.exe --translate      the one running reads the selection and translates it, as its shortcut
//   bob.exe --text <words>   the one running translates these words (or this one, as it starts)
//   bob.exe --config         the settings opened in Notepad
//   bob.exe --quit           the one running ended
//   bob.exe --selftest       the pure parts checked (parsers, the shortcut, the cache, where the popup goes); no window
//   bob.exe --smoke [service] <words>   one real request to a translation service, its answer printed; no window

///|
fn main {
  let args = text_of(wb_args())
    .split("\n")
    .map(fn(s) { s.to_owned() })
    .filter(fn(s) { s != "" })
    .collect()
  let first = if args.length() > 0 { args[0] } else { "" }
  if first == "--selftest" {
    wb_exit(selftest())
    return
  }
  if first == "--smoke" {
    wb_exit(smoke(args))
    return
  }
  let again = match first {
    "--config" => 1
    "--quit" => 2
    "--translate" => 3
    _ => 0
  }
  let given = if first == "--text" && args.length() > 1 { args[1] } else { "" }
  if wb_start(again, @utf8.encode(given)) == 0 || again == 2 {
    return
  }
  let wrong = load_config()
  cache_load()
  apply_settings(wrong, true)
  log("started: icon \{if wb_tray_on() == 1 { "shown" } else { "not shown" }}, service \{config.val.provider}")
  @ui.on_message_said("wb", fn(json, bytes) {
    told(json, bytes)
    true
  })
  if again == 1 {
    wb_edit_file(cstr(config_path()))
  }
  if given != "" {
    // (translated once the popup is there: told back on "wb" between frames, as a second run's words are)
    wb_post_text(@utf8.encode(given))
  }
  // (the popup made out of sight: it shows only once there is something in it; made the popup once its window is
  // there, as the first message between frames says)
  wb_post_ready()
  @hostapi.window_hold()
  @hostapi.window_setup(40.0, 30.0, card_w, 160.0)
  // (the popup a window of its own beside the first, which shows nothing and is kept hidden: own_popup)
  @ui.set_window_tree(fn(_wid, _what) {
    fn(root) {
      @ui.set_tree_theme(fn() { theme_kept })
      popup_window(root)
    }
  })
  @ui.run("Windows Bob", fn(_root) { () }, theme=fn() { theme_kept })
}

// ---- the settings applied ----

///|
/// Whether the shortcut is ours: 0 it is, 1 another program has it, 2 the settings' shortcut is not one.
let hotkey_state : Ref[Int] = Ref(0)

///|
/// The settings applied: the shortcut taken, the icon's menu and tip. `wrong`: what was wrong with the file ("" nothing),
/// said in a note with whatever else the person has to fix.
fn apply_settings(wrong : String, starting : Bool) -> Unit {
  let c = config.val
  let problems : Array[String] = []
  if wrong != "" {
    problems.push(wrong + "，先用默认设置。")
  }
  match parse_hotkey(c.hotkey) {
    None => {
      wb_hotkey(0, 0) |> ignore
      hotkey_state.val = 2
      problems.push("快捷键「\{c.hotkey}」看不懂，例如写成 Ctrl+Alt+T。")
    }
    Some((mods, vk)) =>
      if wb_hotkey(mods, vk) == 1 {
        hotkey_state.val = 0
      } else {
        hotkey_state.val = 1
        problems.push("快捷键 \{hotkey_text(mods, vk)} 已被其他程序占用：在配置文件里换一个（hotkey），再选「重新加载配置」。")
      }
  }
  if is_llm(c.provider) && api_key(llm_of(c, c.provider)) == "" {
    problems.push("没有 \{provider_name(c.provider)} 的 API key：设置环境变量 \{llm_of(c, c.provider).key_env}，或在配置文件里填写。")
  }
  refresh_menu()
  log("settings: hotkey \{c.hotkey} state \{hotkey_state.val}, service \{c.provider}, cache \{c.cache}")
  if problems.length() > 0 {
    note("Windows Bob", problems.join("\n"))
  } else if !starting {
    note("Windows Bob", "配置已重新加载：\{hotkey_shown()} 翻译选中的文字。")
  }
}

///|
fn hotkey_shown() -> String {
  match parse_hotkey(config.val.hotkey) {
    Some((m, vk)) => hotkey_text(m, vk)
    None => config.val.hotkey
  }
}

///|
fn refresh_menu() -> Unit {
  let c = config.val
  let p = c.provider
  let check = fn(on : Bool) { if on { "c" } else { "" } }
  let head = match hotkey_state.val {
    0 => "title\tWindows Bob · \{hotkey_shown()} 翻译选中文字\tg"
    1 => "config\t快捷键 \{hotkey_shown()} 被占用，点此修改\td"
    _ => "config\t快捷键设置有误，点此修改\td"
  }
  let lines = [
    head,
    "-",
    "clip\t翻译剪贴板中的文字\t",
    "-",
    "p-google\tGoogle 翻译（免密钥）\t\{check(p == "google")}",
    "p-openai\tOpenAI（需 API key）\t\{check(p == "openai")}",
    "p-deepseek\tDeepSeek（需 API key）\t\{check(p == "deepseek")}",
    "-",
    "autostart\t开机时启动\t\{check(wb_autostart() == 1)}",
    "config\t编辑配置文件\t",
    "reload\t重新加载配置\t",
    "clear\t清空翻译缓存\t",
    "folder\t打开数据目录\t",
    "-",
    "quit\t退出\t",
  ]
  wb_set_menu(@utf8.encode(lines.join("\n")))
  wb_tray_tip(cstr("Windows Bob — \{hotkey_shown()} 翻译选中文字"))
}

// ---- what the native side told ----

///|
/// The translation under way: its request's id, the words, where the pointer was, and the service asked.
struct Job {
  http : Int
  x : Int
  y : Int
  text : String
  total : Int
  target : String
  provider : String
  key : String
  started : Double
}

///|
let job : Ref[Job?] = Ref(None)

///|
let http_seq : Ref[Int] = Ref(0)

///|
/// The latest shortcut press dismissed (Escape, a click outside) before its words came: those words are let go.
let dismissed_upto : Ref[Int] = Ref(0)

///|
fn told(json : String, bytes : Bytes?) -> Unit {
  guard json_of(json) is Some(Object(o)) else { return }
  let what = jtext(o, "do", "")
  let words = match bytes {
    Some(b) => text_of(b)
    None => ""
  }
  match what {
    "grabbed" => grabbed(o, words)
    "text" => {
      wb_session_begin()
      translate_words(jint(o, "x", 0), jint(o, "y", 0), words, "arg")
    }
    "http" => answered(o, words)
    "shown" => popup_shown()
    // (the popup's first frame, drawn out of sight: hidden till it is placed)
    "built" =>
      if !pop_up.val {
        wb_popup_hide()
      }
    "dismissed" => {
      popup_gone()
      dismissed_upto.val = jint(o, "seq", 0)
      if job.val is Some(j) {
        log("dismissed (\{jtext(o, "by", "")}) while \{j.provider} was asked")
      }
      job.val = None
    }
    "ready" => {
      own_popup()
      log("popup window \{if popup_owned.val { "made" } else { "not there yet" }}")
    }
    "again" => note("Windows Bob", "已经在运行：选中文字后按 \{hotkey_shown()} 翻译。")
    "menu" => menu_chosen(jtext(o, "item", ""))
    _ => ()
  }
}

///|
fn grabbed(o : Map[String, Json], words : String) -> Unit {
  let id = jint(o, "id", 0)
  let how = jtext(o, "how", "")
  let why = jtext(o, "why", "")
  let x = jint(o, "x", 0)
  let y = jint(o, "y", 0)
  log(
    "grab \{id}: \{how} \{why} in \{jtext(o, "app", "?")} (\{jtext(o, "cls", "?")}), uia \{jint(o, "uia", 0)}, \{jint(o, "ms", 0)} ms, \{char_count(words)} chars",
  )
  if id <= dismissed_upto.val || how == "busy" {
    return
  }
  match how {
    "password" => notice(x, y, "这是密码输入框，Bob 不读取其中的文字。")
    "uia" | "clipboard" => translate_words(x, y, words, how)
    _ =>
      notice(
        x,
        y,
        match why {
          "elevated" => "这个程序以管理员身份运行，Bob 读不到它选中的文字。可以把它的文字复制后用托盘菜单「翻译剪贴板中的文字」。"
          "terminal-without-uia" => "这个终端不提供选中的文字。复制后用托盘菜单「翻译剪贴板中的文字」。"
          "keys-held" => "松开快捷键后再试一次。"
          _ => "没有读到选中的文字：先选中一段文字，再按 \{hotkey_shown()}。"
        },
      )
  }
}

///|
/// A word of Bob's own in the popup.
fn notice(x : Int, y : Int, text : String) -> Unit {
  job.val = None
  show_card(1, "", text, "Windows Bob", "")
  popup_show(x, y)
}

///|
/// `raw` translated for the pointer at (x, y): from the cache where it is there, else asked of the service.
fn translate_words(x : Int, y : Int, raw : String, how : String) -> Unit {
  let c = config.val
  let cleaned = clean_text(raw)
  if cleaned == "" {
    notice(x, y, "没有可翻译的文字。")
    return
  }
  let (text, total) = cut_text(cleaned, c.max_chars)
  let target = choose_target(c, text)
  let p = c.provider
  let key = cache_key(c, p, target, text)
  let started = wb_now_ms()
  if c.cache {
    match cache.get(key) {
      Some(item) => {
        job.val = None
        show_translation(x, y, text, total, item.src, target, p, item.text, true)
        log("shown from cache (\{how}): \{p} \{char_count(text)} chars in \{(wb_now_ms() - started).to_int()} ms")
        return
      }
      None => ()
    }
  }
  match request_for(c, p, text, target) {
    Err(why) => {
      job.val = None
      show_card(2, preview_of(text, 120), why, provider_name(p), "")
      popup_show(x, y)
    }
    Ok(req) => {
      http_seq.val = http_seq.val + 1
      job.val = Some({ http: http_seq.val, x, y, text, total, target, provider: p, key, started })
      send(http_seq.val, req)
    }
  }
}

///|
fn send(id : Int, r : Request) -> Unit {
  wb_http(id, cstr(r.verb), cstr(r.url), cstr(r.headers), @utf8.encode(r.body), r.timeout)
}

///|
fn answered(o : Map[String, Json], body : String) -> Unit {
  let id = jint(o, "id", 0)
  let status = jint(o, "status", 0)
  let err = jtext(o, "err", "")
  guard job.val is Some(j) && j.http == id else {
    log("answer \{id} let go: no longer asked for")
    return
  }
  log(
    "answer \{id} from \{j.provider}: \{status} \{err} in \{jint(o, "ms", 0)} ms (\{(wb_now_ms() - j.started).to_int()} ms since asked)",
  )
  let c = config.val
  match read_answer(j.provider, status, err, body) {
    Done(t, src) => {
      job.val = None
      if c.cache {
        // (kept by the service first asked: the fallback's answer stands for it till that one answers again)
        cache.put(j.key, t, src)
        cache_save()
      }
      show_translation(j.x, j.y, j.text, j.total, src, j.target, j.provider, t, false)
    }
    Failed(why) =>
      if falls_back(c, j.provider, status) &&
        mymemory_request(j.text, j.target) is Some(r) {
        http_seq.val = http_seq.val + 1
        job.val = Some({ ..j, http: http_seq.val, provider: "mymemory" })
        log("asking mymemory after google: \{status} \{err}")
        send(http_seq.val, r)
      } else {
        job.val = None
        show_card(2, preview_of(j.text, 120), why, provider_name(j.provider), "")
        popup_show(j.x, j.y)
      }
  }
}

///|
fn show_translation(
  x : Int,
  y : Int,
  text : String,
  total : Int,
  src : String,
  target : String,
  p : String,
  translation : String,
  cached : Bool,
) -> Unit {
  let c = config.val
  let from = if src == "" { "" } else { lang_zh(src) + " → " }
  let model = if is_llm(p) { " · " + llm_of(c, p).model } else { "" }
  let meta = from + lang_zh(target) + " · " + provider_name(p) + model + (if cached { " · 缓存" } else { "" })
  let cut = if total > c.max_chars {
    "原文共 \{total} 字，只翻译了前 \{c.max_chars} 字。"
  } else {
    ""
  }
  show_card(0, preview_of(text, 160), translation, meta, cut)
  popup_show(x, y)
}

// ---- the icon's menu ----

///|
fn menu_chosen(item : String) -> Unit {
  match item {
    "clip" => {
      let t = text_of(wb_clipboard_text())
      let at = numbers_of(text_of(wb_cursor()))
      wb_session_begin()
      translate_words(at[0], at[1], t, "menu")
    }
    "p-google" => set_provider("google")
    "p-openai" => set_provider("openai")
    "p-deepseek" => set_provider("deepseek")
    "autostart" => {
      let on = wb_autostart() == 1
      if wb_set_autostart(if on { 0 } else { 1 }) != 1 {
        note("Windows Bob", "开机启动没有设置成功。")
      }
      log("autostart \{if on { "off" } else { "on" }}")
      refresh_menu()
    }
    "config" => wb_edit_file(cstr(config_path()))
    "reload" => {
      let wrong = load_config()
      if config.val.cache {
        cache_load()
      }
      apply_settings(wrong, false)
    }
    "clear" => {
      cache_clear()
      note("Windows Bob", "翻译缓存已清空。")
    }
    "folder" => wb_open(cstr(text_of(wb_data_dir())))
    "quit" => wb_quit()
    _ => ()
  }
}

///|
fn set_provider(p : String) -> Unit {
  config.val = { ..config.val, provider: p }
  save_config()
  log("service set: \{p}")
  if is_llm(p) && api_key(llm_of(config.val, p)) == "" {
    note(
      "Windows Bob",
      "已切换到 \{provider_name(p)}，但没有找到 API key：设置环境变量 \{llm_of(config.val, p).key_env}，或在配置文件里填写 \{p}.api_key。",
    )
  }
  refresh_menu()
}
