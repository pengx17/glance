// Translation services, each a pair of pure parts: what is asked of it (a request: method, URL, headers, body) and how
// its answer is read. The run sends the request (http_win.c) and reads the answer here; nothing of the network is in
// this file, so all of it is checked by --selftest.
//
//   google    Google Translate's public web endpoint (translate.googleapis.com, client=gtx): no key, no account. Not
//             an official API: it may limit or change without notice (README, 已知限制).
//   mymemory  MyMemory's free API: no key, short texts only (≤ 450 bytes). Used, where the settings' `fallback`
//             says so, only when Google gives no answer.
//   openai    OpenAI's chat completions, with the person's own key.
//   deepseek  DeepSeek's (the same API), with the person's own key.

///|
#derive(Eq, Debug)
struct Request {
  verb : String
  url : String
  headers : String
  body : String
  timeout : Int
  /// The answer read as it comes (server-sent events: the models'), not whole at its end.
  stream : Bool
}

///|
#derive(Eq, Debug)
enum Answer {
  /// The translation, and the language the service found the words in ("" not said).
  Done(String, String)
  Failed(String)
}

///|
fn provider_name(p : String) -> String {
  match p {
    "google" => "Google 翻译"
    "mymemory" => "MyMemory"
    "openai" => "OpenAI"
    "deepseek" => "DeepSeek"
    _ => p
  }
}

///|
fn is_llm(p : String) -> Bool {
  p == "openai" || p == "deepseek"
}

///|
fn llm_of(c : Config, p : String) -> Llm {
  if p == "deepseek" {
    c.deepseek
  } else {
    c.openai
  }
}

///|
/// The key for `l`: the settings' own, else its environment variable's ("" none).
fn api_key(l : Llm) -> String {
  let own = l.key.trim(chars=" \t\r\n").to_owned()
  if own != "" {
    return own
  }
  if l.key_env == "" {
    return ""
  }
  text_of(gl_env(cstr(l.key_env))).trim(chars=" \t\r\n").to_owned()
}

// ---- languages ----

///|
/// How much of `s`'s writing is Chinese characters (0 to 1), of the letters in it: Han against Latin, kana and Hangul
/// (Japanese, mostly kana around its kanji, comes out low).
fn han_share(s : String) -> Double {
  let mut han = 0
  let mut other = 0
  for c in s {
    let n = c.to_int()
    if (n >= 0x4E00 && n <= 0x9FFF) || (n >= 0x3400 && n <= 0x4DBF) || (n >= 0x20000 && n <= 0x2A6DF) {
      han = han + 1
    } else if (n >= 0x41 && n <= 0x5A) ||
      (n >= 0x61 && n <= 0x7A) ||
      (n >= 0xC0 && n <= 0x24F) ||
      (n >= 0x370 && n <= 0x52F) ||
      (n >= 0x3040 && n <= 0x30FF) ||
      (n >= 0xAC00 && n <= 0xD7AF) {
      other = other + 1
    }
  }
  if han + other == 0 {
    0.0
  } else {
    han.to_double() / (han + other).to_double()
  }
}

///|
/// What `text` is translated into: the settings' target, or, where the words are in it already (Chinese words with
/// a Chinese target), the other one (`target_when_same`, English by default).
fn choose_target(c : Config, text : String) -> String {
  if c.target.to_lower().has_prefix("zh") && han_share(text) >= 0.5 {
    c.target_alt
  } else {
    c.target
  }
}

///|
fn lang_zh(code : String) -> String {
  let c = code.to_lower()
  if c == "" || c == "auto" {
    return "自动"
  }
  if c.has_prefix("zh") {
    return if c == "zh-tw" || c == "zh-hk" || c == "zh-hant" { "繁体中文" } else { "中文" }
  }
  let mut base = c
  for part in c.split("-") {
    base = part.to_owned()
    break
  }
  match base {
    "en" => "英语"
    "ja" => "日语"
    "ko" => "韩语"
    "fr" => "法语"
    "de" => "德语"
    "es" => "西班牙语"
    "ru" => "俄语"
    "it" => "意大利语"
    "pt" => "葡萄牙语"
    "ar" => "阿拉伯语"
    "vi" => "越南语"
    "th" => "泰语"
    "id" => "印尼语"
    "nl" => "荷兰语"
    "pl" => "波兰语"
    "tr" => "土耳其语"
    "uk" => "乌克兰语"
    _ => code
  }
}

///|
/// The language's name as a model is asked for it.
fn lang_en(code : String) -> String {
  let c = code.to_lower()
  if c == "zh-tw" || c == "zh-hk" || c == "zh-hant" {
    return "Traditional Chinese"
  }
  if c.has_prefix("zh") {
    return "Simplified Chinese"
  }
  match c {
    "en" => "English"
    "ja" => "Japanese"
    "ko" => "Korean"
    "fr" => "French"
    "de" => "German"
    "es" => "Spanish"
    "ru" => "Russian"
    "it" => "Italian"
    "pt" => "Portuguese"
    _ => code
  }
}

// ---- what is translated ----

///|
/// The words as read, tidied: Windows' line ends as one, blanks at either end gone.
fn clean_text(s : String) -> String {
  s
  .replace_all(old="\r\n", new="\n")
  .replace_all(old="\r", new="\n")
  .replace_all(old="\u{0}", new="")
  .trim(chars=" \t\n\u{3000}\u{a0}")
  .to_owned()
}

///|
/// At most `most` characters of `s` (whole characters: a pair of surrogates is one), and how many it had.
fn cut_text(s : String, most : Int) -> (String, Int) {
  let sb = StringBuilder()
  let mut n = 0
  for c in s {
    if n < most {
      sb.write_char(c)
    }
    n = n + 1
  }
  (sb.to_string(), n)
}

///|
fn char_count(s : String) -> Int {
  let mut n = 0
  for _ in s {
    n = n + 1
  }
  n
}

///|
/// What the popup shows of the words read: one line of them, its blanks as one, at most `most` characters.
fn preview_of(s : String, most : Int) -> String {
  let sb = StringBuilder()
  let mut n = 0
  let mut blank = false
  for c in s {
    if n >= most {
      sb.write_char('…')
      break
    }
    if c == '\n' || c == '\t' || c == ' ' || c == '\u{3000}' {
      if !blank && n > 0 {
        sb.write_char(' ')
        n = n + 1
      }
      blank = true
    } else {
      sb.write_char(c)
      n = n + 1
      blank = false
    }
  }
  sb.to_string()
}

// ---- requests ----

///|
fn google_request(text : String, target : String) -> Request {
  {
    verb: "POST",
    url: "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=" +
      url_encode(target) +
      "&dt=t",
    headers: "Content-Type: application/x-www-form-urlencoded;charset=UTF-8",
    body: "q=" + url_encode(text),
    timeout: 8000,
    stream: false,
  }
}

///|
/// MyMemory takes at most 500 bytes of words; None where `text` is longer.
fn mymemory_request(text : String, target : String) -> Request? {
  if @utf8.encode(text).length() > 450 {
    return None
  }
  // (it names no language by itself: the words' own guessed, as it needs one)
  let source = if han_share(text) >= 0.5 { "zh-CN" } else { "en" }
  let t = if target.to_lower().has_prefix("zh") { "zh-CN" } else { target }
  Some({
    verb: "GET",
    url: "https://api.mymemory.translated.net/get?q=" +
      url_encode(text) +
      "&langpair=" +
      url_encode(source + "|" + t),
    headers: "",
    body: "",
    timeout: 8000,
    stream: false,
  })
}

///|
fn trim_slash(s : String) -> String {
  s.trim(chars=" /").to_owned()
}

///|
fn llm_prompt(target : String) -> String {
  "You are a translation engine. Translate the user's message into \{lang_en(target)}. " +
  "Output only the translation, keeping the original line breaks, lists and code as they are. " +
  "Do not explain, do not add quotes or notes."
}

///|
fn llm_request(l : Llm, key : String, text : String, target : String, stream? : Bool = false) -> Request {
  let body = "{\"model\":\{jq(l.model)},\"stream\":\{if stream { "true" } else { "false" }},\"messages\":[" +
    "{\"role\":\"system\",\"content\":\{jq(llm_prompt(target))}}," +
    "{\"role\":\"user\",\"content\":\{jq(text)}}]}"
  {
    verb: "POST",
    url: trim_slash(l.base_url) + "/chat/completions",
    headers: "Content-Type: application/json\r\nAuthorization: Bearer " + key,
    body,
    timeout: 30000,
    stream,
  }
}

///|
/// The request for service `p`, or why there is none (no key).
fn request_for(
  c : Config,
  p : String,
  text : String,
  target : String,
  stream? : Bool = false,
) -> Result[Request, String] {
  if is_llm(p) {
    let l = llm_of(c, p)
    let key = api_key(l)
    if key == "" {
      return Err(
        "没有 \{provider_name(p)} 的 API key：设置环境变量 \{l.key_env}，或在配置文件 \{p}.api_key 里填写。",
      )
    }
    Ok(llm_request(l, key, text, target, stream~))
  } else if p == "mymemory" {
    match mymemory_request(text, target) {
      Some(r) => Ok(r)
      None => Err("MyMemory 只能翻译 450 字节以内的短文本。")
    }
  } else if p == "google" {
    Ok(google_request(text, target))
  } else {
    Err("配置里的 provider「\{p}」不认识：可选 google、openai、deepseek。")
  }
}

// ---- answers ----

///|
fn parse_google(body : String) -> Answer {
  guard json_of(body) is Some(Array(a)) && a.length() > 0 else {
    return Failed("Google 翻译返回的内容看不懂。")
  }
  let sb = StringBuilder()
  match a[0] {
    Array(segs) =>
      for seg in segs {
        match seg {
          Array(s) if s.length() > 0 =>
            match s[0] {
              String(t) => sb.write_string(t)
              _ => ()
            }
          _ => ()
        }
      }
    _ => ()
  }
  let src = if a.length() > 2 {
    match a[2] {
      String(l) => l
      _ => ""
    }
  } else {
    ""
  }
  let out = sb.to_string()
  if out.trim(chars=" \n").to_owned() == "" {
    Failed("Google 翻译没有给出译文。")
  } else {
    Done(out, src)
  }
}

///|
fn parse_mymemory(body : String) -> Answer {
  guard json_of(body) is Some(Object(o)) else { return Failed("MyMemory 返回的内容看不懂。") }
  let status = jint(o, "responseStatus", 0)
  match o.get("responseData") {
    Some(Object(d)) if status == 200 => {
      let t = jtext(d, "translatedText", "")
      if t == "" || t.has_prefix("MYMEMORY WARNING") || t.has_prefix("QUERY LENGTH LIMIT") {
        Failed("MyMemory 没有给出译文（可能是今天的免费额度用完了）。")
      } else {
        Done(t, "")
      }
    }
    _ => Failed("MyMemory 没有给出译文（状态 \{status}）。")
  }
}

///|
fn parse_llm(p : String, body : String) -> Answer {
  guard json_of(body) is Some(Object(o)) else {
    return Failed("\{provider_name(p)} 返回的内容看不懂。")
  }
  match o.get("choices") {
    Some(Array(cs)) if cs.length() > 0 =>
      match cs[0] {
        Object(c) =>
          match c.get("message") {
            Some(Object(m)) => {
              let t = jtext(m, "content", "").trim(chars=" \n").to_owned()
              if t == "" {
                Failed("\{provider_name(p)} 没有给出译文。")
              } else {
                Done(t, "")
              }
            }
            _ => Failed("\{provider_name(p)} 没有给出译文。")
          }
        _ => Failed("\{provider_name(p)} 没有给出译文。")
      }
    _ => Failed("\{provider_name(p)} 没有给出译文。")
  }
}

///|
/// An answer read: a translation, or what went wrong as the person is told it (never the service's own words, which
/// may quote a key back).
fn read_answer(p : String, status : Int, err : String, body : String) -> Answer {
  if status == 0 {
    return Failed(
      match err {
        "timeout" => "连接 \{provider_name(p)} 超时：检查网络或代理。"
        "dns" => "找不到 \{provider_name(p)} 的服务器：检查网络。"
        "connect" => "连不上 \{provider_name(p)}：检查网络或代理。"
        "tls" => "和 \{provider_name(p)} 的安全连接没有建立（TLS）。"
        _ => "网络错误（\{err}）：没有连上 \{provider_name(p)}。"
      },
    )
  }
  if status == 401 || status == 403 {
    return Failed("\{provider_name(p)} 拒绝了请求（\{status}）：检查 API key 是否有效、有没有权限。")
  }
  if status == 402 {
    return Failed("\{provider_name(p)} 账户余额不足（402）。")
  }
  if status == 429 {
    return Failed("\{provider_name(p)} 说请求太频繁或额度用完了（429），稍后再试。")
  }
  if status >= 500 {
    return Failed("\{provider_name(p)} 暂时不可用（\{status}），稍后再试。")
  }
  if status != 200 {
    return Failed("\{provider_name(p)} 返回了 \{status}。")
  }
  match p {
    "google" => parse_google(body)
    "mymemory" => parse_mymemory(body)
    _ => parse_llm(p, body)
  }
}

///|
/// Whether a failure of service `p` is one the fallback is asked after (no answer, or a limit): not a key's.
fn falls_back(c : Config, p : String, status : Int) -> Bool {
  p == "google" && c.fallback == "mymemory" && (status == 0 || status == 429 || status >= 500)
}

// ---- an answer read as it comes ----

///|
/// A stream of server-sent events (the chat completions' with "stream": true) read piece by piece: what is read kept as
/// bytes till its line ends (a line is whole UTF-8 only then), each `data:` line's choices[0].delta.content taken.
struct Sse {
  pending : Array[Byte]
  mut done : Bool
  /// The lines read, in case the service answered whole after all (not as events): read as a whole answer then.
  lines : StringBuilder
}

///|
fn Sse::new() -> Sse {
  { pending: [], done: false, lines: StringBuilder() }
}

///|
/// The words the lines `chunk` completes add.
fn Sse::feed(self : Sse, chunk : Bytes) -> String {
  for i in 0..<chunk.length() {
    self.pending.push(chunk[i])
  }
  let mut last = -1
  for i in 0..<self.pending.length() {
    if self.pending[i].to_int() == 10 {
      last = i
    }
  }
  if last < 0 {
    return ""
  }
  let head : Array[Byte] = []
  for i in 0..<(last + 1) {
    head.push(self.pending[i])
  }
  let rest : Array[Byte] = []
  for i in (last + 1)..<self.pending.length() {
    rest.push(self.pending[i])
  }
  self.pending.clear()
  for b in rest {
    self.pending.push(b)
  }
  let text = @utf8.decode_lossy(Bytes::from_array(head)[:])
  self.lines.write_string(text)
  let out = StringBuilder()
  for part in text.split("\n") {
    let line = part.trim(chars=" \r").to_owned()
    if !line.has_prefix("data:") {
      continue
    }
    let data = drop_chars(line, 5).trim(chars=" ").to_owned()
    if data == "[DONE]" {
      self.done = true
      continue
    }
    match json_of(data) {
      Some(Object(o)) =>
        match o.get("choices") {
          Some(Array(cs)) if cs.length() > 0 =>
            match cs[0] {
              Object(c) =>
                match c.get("delta") {
                  Some(Object(d)) =>
                    match d.get("content") {
                      Some(String(t)) => out.write_string(t)
                      _ => ()
                    }
                  _ => ()
                }
              _ => ()
            }
          _ => ()
        }
      _ => ()
    }
  }
  out.to_string()
}

///|
/// `s` without its first `n` characters.
fn drop_chars(s : String, n : Int) -> String {
  let sb = StringBuilder()
  let mut i = 0
  for c in s {
    if i >= n {
      sb.write_char(c)
    }
    i = i + 1
  }
  sb.to_string()
}
