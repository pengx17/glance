// The settings: %APPDATA%\Glance\config.json, plain JSON the person edits (the icon's 编辑配置文件) and Glance reads
// as it starts and as the icon's 重新加载配置 is chosen. A file that is not there is written with the defaults; a
// setting that is not there, or not of its kind, is its default.

///|
/// A service of the OpenAI chat-completions kind (OpenAI's own, DeepSeek's, any compatible endpoint): its key read
/// from the settings (`api_key`) or, better, from the environment variable named `api_key_env`.
#derive(Eq, Debug)
struct Llm {
  base_url : String
  model : String
  key_env : String
  key : String
}

///|
#derive(Eq, Debug)
struct Config {
  hotkey : String
  provider : String
  target : String
  target_alt : String
  max_chars : Int
  cache : Bool
  fallback : String
  openai : Llm
  deepseek : Llm
}

///|
fn default_config() -> Config {
  {
    hotkey: "Ctrl+Alt+T",
    provider: "google",
    target: "zh-CN",
    target_alt: "en",
    max_chars: 3000,
    cache: true,
    fallback: "mymemory",
    openai: {
      base_url: "https://api.openai.com/v1",
      model: "gpt-4o-mini",
      key_env: "OPENAI_API_KEY",
      key: "",
    },
    deepseek: {
      base_url: "https://api.deepseek.com/v1",
      model: "deepseek-flash",
      key_env: "DEEPSEEK_API_KEY",
      key: "",
    },
  }
}

///|
let config : Ref[Config] = Ref(default_config())

///|
fn llm_text(l : Llm, indent : String) -> String {
  "{\n" +
  indent +
  "  \"base_url\": \{jq(l.base_url)},\n" +
  indent +
  "  \"model\": \{jq(l.model)},\n" +
  indent +
  "  \"api_key_env\": \{jq(l.key_env)},\n" +
  indent +
  "  \"api_key\": \{jq(l.key)}\n" +
  indent +
  "}"
}

///|
/// The settings as the file has them.
fn config_text(c : Config) -> String {
  "{\n" +
  "  \"hotkey\": \{jq(c.hotkey)},\n" +
  "  \"provider\": \{jq(c.provider)},\n" +
  "  \"target\": \{jq(c.target)},\n" +
  "  \"target_when_same\": \{jq(c.target_alt)},\n" +
  "  \"max_chars\": \{c.max_chars},\n" +
  "  \"cache\": \{if c.cache { "true" } else { "false" }},\n" +
  "  \"fallback\": \{jq(c.fallback)},\n" +
  "  \"openai\": \{llm_text(c.openai, "  ")},\n" +
  "  \"deepseek\": \{llm_text(c.deepseek, "  ")}\n" +
  "}\n"
}

///|
fn llm_of_json(j : Json?, d : Llm) -> Llm {
  match j {
    Some(Object(o)) => {
      base_url: jtext(o, "base_url", d.base_url),
      model: match jtext(o, "model", d.model) {
        // DeepSeek retired these names (2026-07-24); files written by older Glance still have them
        "deepseek-chat" | "deepseek-reasoner" => "deepseek-flash"
        m => m
      },
      key_env: jtext(o, "api_key_env", d.key_env),
      key: jtext(o, "api_key", d.key),
    }
    _ => d
  }
}

///|
/// The settings in `text`, each missing one its default; Err says why the file cannot be read.
fn parse_config(text : String) -> Result[Config, String] {
  let d = default_config()
  // (a BOM, as Notepad may write one)
  let t = if text.length() > 0 && text.code_unit_at(0).to_int() == 0xFEFF {
    after_first(text)
  } else {
    text
  }
  match json_of(t) {
    Some(Object(o)) => {
      let max = jint(o, "max_chars", d.max_chars)
      Ok({
        hotkey: jtext(o, "hotkey", d.hotkey),
        provider: jtext(o, "provider", d.provider).trim(chars=" ").to_owned().to_lower(),
        target: jtext(o, "target", d.target),
        target_alt: jtext(o, "target_when_same", d.target_alt),
        max_chars: if max < 50 { 50 } else if max > 20000 { 20000 } else { max },
        cache: jbool(o, "cache", d.cache),
        fallback: jtext(o, "fallback", d.fallback).to_lower(),
        openai: llm_of_json(o.get("openai"), d.openai),
        deepseek: llm_of_json(o.get("deepseek"), d.deepseek),
      })
    }
    _ => Err("配置文件不是合法的 JSON")
  }
}

///|
fn config_path() -> String {
  data_file("config.json")
}

///|
/// The settings read from the file (written with the defaults where there is none): "" read, else what is wrong (the
/// defaults then in use).
fn load_config() -> String {
  let path = config_path()
  let raw = text_of(gl_read_file(cstr(path)))
  if raw.trim(chars=" \t\r\n").to_owned() == "" {
    config.val = default_config()
    save_config()
    return ""
  }
  match parse_config(raw) {
    Ok(c) => {
      config.val = c
      if raw.contains("\"deepseek-chat\"") || raw.contains("\"deepseek-reasoner\"") {
        save_config()
      }
      ""
    }
    Err(why) => {
      config.val = default_config()
      why
    }
  }
}

///|
fn save_config() -> Unit {
  if gl_write_file(cstr(config_path()), @utf8.encode(config_text(config.val))) != 1 {
    log("config: not written")
  }
}

// ---- the shortcut ----

///|
let mod_alt : Int = 1

///|
let mod_ctrl : Int = 2

///|
let mod_shift : Int = 4

///|
let mod_win : Int = 8

///|
/// A key's Windows virtual-key code by its name as the settings write it ("t", "f1", "space"…): 0 none.
fn key_vk(k : String) -> Int {
  if k.length() == 1 {
    let c = k.code_unit_at(0).to_int()
    if c >= 0x61 && c <= 0x7A {
      return c - 0x20
    }
    if (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) {
      return c
    }
    return match k {
      ";" => 0xBA
      "=" => 0xBB
      "," => 0xBC
      "-" => 0xBD
      "." => 0xBE
      "/" => 0xBF
      "`" => 0xC0
      "[" => 0xDB
      "\\" => 0xDC
      "]" => 0xDD
      "'" => 0xDE
      _ => 0
    }
  }
  if k.length() >= 2 && k.length() <= 3 && k.code_unit_at(0).to_int() == 0x66 {
    let n = @string.parse_int(after_first(k)) catch { _ => 0 }
    if n >= 1 && n <= 24 {
      return 0x70 + n - 1
    }
  }
  match k {
    "space" => 0x20
    "enter" | "return" => 0x0D
    "tab" => 0x09
    "insert" | "ins" => 0x2D
    "home" => 0x24
    "end" => 0x23
    "pageup" | "pgup" => 0x21
    "pagedown" | "pgdn" => 0x22
    "pause" => 0x13
    _ => 0
  }
}

///|
/// The shortcut the settings name ("Ctrl+Alt+T"): its modifiers and key, None where it names none (a key alone is
/// taken only where it is a function key).
fn parse_hotkey(s : String) -> (Int, Int)? {
  let mut mods = 0
  let mut vk = 0
  for part in s.split("+") {
    let p = part.trim(chars=" \t").to_owned().to_lower()
    match p {
      "ctrl" | "control" => mods = mods | mod_ctrl
      "alt" => mods = mods | mod_alt
      "shift" => mods = mods | mod_shift
      "win" | "windows" | "super" | "meta" => mods = mods | mod_win
      "" => return None
      _ => {
        if vk != 0 {
          return None
        }
        vk = key_vk(p)
        if vk == 0 {
          return None
        }
      }
    }
  }
  if vk == 0 {
    return None
  }
  if mods == 0 && !(vk >= 0x70 && vk <= 0x87) {
    return None
  }
  Some((mods, vk))
}

///|
/// A shortcut as it is shown: "Ctrl+Alt+T".
fn hotkey_text(mods : Int, vk : Int) -> String {
  let parts : Array[String] = []
  if (mods & mod_ctrl) != 0 {
    parts.push("Ctrl")
  }
  if (mods & mod_alt) != 0 {
    parts.push("Alt")
  }
  if (mods & mod_shift) != 0 {
    parts.push("Shift")
  }
  if (mods & mod_win) != 0 {
    parts.push("Win")
  }
  let key = if (vk >= 0x41 && vk <= 0x5A) || (vk >= 0x30 && vk <= 0x39) {
    char_text(vk.unsafe_to_char())
  } else if vk >= 0x70 && vk <= 0x87 {
    "F\{vk - 0x70 + 1}"
  } else {
    match vk {
      0x20 => "Space"
      0x0D => "Enter"
      0x09 => "Tab"
      0x2D => "Insert"
      0x24 => "Home"
      0x23 => "End"
      0x21 => "PageUp"
      0x22 => "PageDown"
      0x13 => "Pause"
      0xBA => ";"
      0xBB => "="
      0xBC => ","
      0xBD => "-"
      0xBE => "."
      0xBF => "/"
      0xC0 => "`"
      0xDB => "["
      0xDC => "\\"
      0xDD => "]"
      0xDE => "'"
      _ => "?"
    }
  }
  parts.push(key)
  parts.join("+")
}

///|
/// `s` without its first character.
fn after_first(s : String) -> String {
  let sb = StringBuilder()
  let mut first = true
  for c in s {
    if first {
      first = false
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn char_text(c : Char) -> String {
  let sb = StringBuilder()
  sb.write_char(c)
  sb.to_string()
}
