// `glance.exe --selftest`: the parts that are pure, checked on the machine they run on (the shortcut's parsing, the
// words cut and tidied, which language they go into, the services' requests and answers, the cache, the settings'
// file, where the popup goes on a monitor and at its scale). `glance.exe --smoke [service] <words>`: one real request to a
// service, its answer as the popup would show it.

///|
let failed : Ref[Int] = Ref(0)

///|
let passed : Ref[Int] = Ref(0)

///|
fn check(name : String, ok : Bool, got? : String = "") -> Unit {
  if ok {
    passed.val = passed.val + 1
    say("PASS \{name}")
  } else {
    failed.val = failed.val + 1
    say("FAIL \{name}" + (if got == "" { "" } else { ": got \{got}" }))
  }
}

///|
fn show_pair(p : (Int, Int)?) -> String {
  match p {
    Some((a, b)) => "Some(\{a}, \{b})"
    None => "None"
  }
}

///|
fn show_rect(r : (Int, Int, Int, Int)) -> String {
  let (x, y, w, h) = r
  "\{x},\{y},\{w},\{h}"
}

///|
fn show_answer(a : Answer) -> String {
  match a {
    Done(t, l) => "Done(\{t}, \{l})"
    Failed(w) => "Failed(\{w})"
  }
}

///|
/// The checks run: 0 all passed, 1 some failed.
fn selftest() -> Int {
  // the shortcut
  check("hotkey Ctrl+Alt+T", parse_hotkey("Ctrl+Alt+T") == Some((3, 0x54)), got=show_pair(parse_hotkey("Ctrl+Alt+T")))
  check("hotkey spaces and case", parse_hotkey(" ctrl + shift + f1 ") == Some((6, 0x70)))
  check("hotkey Alt+Space", parse_hotkey("Alt+Space") == Some((1, 0x20)))
  check("hotkey Win+Shift+;", parse_hotkey("Win+Shift+;") == Some((12, 0xBA)))
  check("hotkey F8 alone", parse_hotkey("F8") == Some((0, 0x77)))
  check("hotkey letter alone refused", parse_hotkey("T") == None)
  check("hotkey empty key refused", parse_hotkey("Ctrl+") == None)
  check("hotkey unknown key refused", parse_hotkey("Ctrl+Alt+Foo") == None)
  check("hotkey two keys refused", parse_hotkey("Ctrl+A+B") == None)
  check("hotkey shown", hotkey_text(3, 0x54) == "Ctrl+Alt+T", got=hotkey_text(3, 0x54))
  check("hotkey shown F12", hotkey_text(6, 0x7B) == "Ctrl+Shift+F12", got=hotkey_text(6, 0x7B))
  // the words
  check("clean CRLF and blanks", clean_text("  a\r\nb\r c \u{3000}") == "a\nb\n c")
  let (short, n1) = cut_text("abc", 5)
  check("cut short", short == "abc" && n1 == 3)
  let long = "a".repeat(4000)
  let (cut, n2) = cut_text(long, 3000)
  check("cut long", char_count(cut) == 3000 && n2 == 4000, got="\{char_count(cut)} of \{n2}")
  let (emoji, n3) = cut_text("😀😀😀", 2)
  check("cut keeps surrogate pairs whole", emoji == "😀😀" && n3 == 3, got="\{emoji} \{n3}")
  // a selection's shape: HTML copied, read as Markdown; the translation's Markdown read into blocks
  let cf = "Version:0.9\r\nStartHTML:0000000105\r\n<html><body>\r\n<!--StartFragment--><p>Hi</p><!--EndFragment-->\r\n</body></html>"
  check("html fragment", html_fragment(cf) == "<p>Hi</p>", got=html_fragment(cf))
  let gh = "<p>Working, on <code>x</code>:</p><ul>\n<li>macOS <strong>27</strong> boots.</li>\n<li>Runs in <code>/var/log</code>.</li></ul><p>What is <a href=\"x\">listed</a> in <code>docs/p.md</code>.</p>"
  let gh_md = html_to_md(gh)
  check(
    "html to markdown: paragraphs, list, code, bold, links' words",
    gh_md == "Working, on `x`:\n\n- macOS **27** boots.\n- Runs in `/var/log`.\n\nWhat is listed in `docs/p.md`.",
    got=gh_md,
  )
  let nested = html_to_md("<ol><li>a<ul><li>b</li></ul></li><li>c</li></ol>")
  check("html to markdown: nested and numbered", nested == "1. a\n  - b\n2. c", got=nested)
  let pre = html_to_md("<p>Run:</p><pre><code>x = 1\n  y</code></pre><h2>Next</h2>")
  check("html to markdown: code block, heading", pre == "Run:\n\n```\nx = 1\n  y\n```\n\n## Next", got=pre)
  let ent = html_to_md("<span>a &amp; b&nbsp;c &#x4E2D;&lt;</span><script>no()</script>")
  check("html to markdown: entities, scripts left out", ent == "a & b c 中<", got=ent)
  let loose = html_to_md("<ul><li><p>a</p></li><li><p>b</p></li></ul>")
  check("html to markdown: an item's paragraph on its line", loose == "- a\n\n- b", got=loose)
  let x_html = "<div><span>Theo Files Update:\n\nHe’s a   psychopath.\n\nGo ahead.</span></div>"
  let x_plain = "Theo Files Update:\r\n\r\n He’s a   psychopath.\r\n\r\n\r\nGo ahead. "
  let x_words = shaped_words(html_to_md(x_html), x_plain)
  check(
    "pre-wrap page: paragraphs kept from the plain words, tidied",
    x_words == "Theo Files Update:\n\nHe’s a psychopath.\n\nGo ahead.",
    got=x_words,
  )
  check("shaped markdown kept over plain words", shaped_words(gh_md, "a\nb\nc\nd\ne\nf\ng") == gh_md)
  check("no markdown: plain words as they are", shaped_words("", "  x\n    y") == "  x\n    y")
  let bs = md_blocks("Intro:\n\n- one `code`\n  more\n- **two**\n\n1. x\n```\nk = 1\n```")
  check(
    "markdown blocks: kinds and marks",
    bs.map(fn(b) { b.kind }) == [0, 1, 1, 1, 3] && bs.map(fn(b) { b.mark }) == ["", "•", "•", "1.", ""],
    got=bs.map(fn(b) { "\{b.kind}\{b.mark}" }).join(","),
  )
  check(
    "markdown blocks: an item's next line and its code",
    bs[1].segs == [
      { text: "one ", style: 0, src: 10 },
      { text: "code", style: 1, src: 15 },
      { text: "\n", style: 0, src: 20 },
      { text: "more", style: 0, src: 23 },
    ],
    got=bs[1].segs.map(fn(g) { "\{g.text}/\{g.style}/\{g.src}" }).join(","),
  )
  check("markdown blocks: bold, code block", bs[2].segs[0].style == 2 && bs[4].segs.length() == 1 && bs[4].segs[0].text == "k = 1")
  let open = md_blocks("- a `b")
  check("markdown blocks: code still open runs to the end", open[0].segs == [{ text: "a ", style: 0, src: 2 }, { text: "b", style: 1, src: 5 }])
  check("markdown as words", md_plain("# T\n\n- a\n  - b `c`") == "T\n• a\n  ◦ b c", got=md_plain("# T\n\n- a\n  - b `c`"))
  // which language
  let d = default_config()
  check("English into Chinese", choose_target(d, "Hello world, this is a test.") == "zh-CN")
  check("Chinese into English", choose_target(d, "你好，世界。这是一个测试。") == "en")
  check("Japanese into Chinese", choose_target(d, "これは日本語のテキストです。") == "zh-CN")
  check("mixed mostly English", choose_target(d, "Use the API 接口 for requests") == "zh-CN")
  check("lang names", lang_zh("en") == "英语" && lang_zh("zh-CN") == "中文" && lang_zh("ja") == "日语")
  // encoding
  check("url_encode", url_encode("a b&c/中~") == "a%20b%26c%2F%E4%B8%AD~", got=url_encode("a b&c/中~"))
  check("jq", jq("a\"b\\\n中\u{1}") == "\"a\\\"b\\\\\\n中\\u0001\"", got=jq("a\"b\\\n中\u{1}"))
  check("jq round trip", json_of(jq("x\"y\\z\n\t中")) == Some(Json::string("x\"y\\z\n\t中")))
  // Google
  let g = google_request("Hello world", "zh-CN")
  check(
    "google request",
    g.verb == "POST" &&
    g.url.has_prefix("https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN") &&
    g.body == "q=Hello%20world",
  )
  let gs = "[[[\"你好世界\",\"Hello world\",null,null,10]],null,\"en\",null,null,null,0.76,[],[[\"en\"],null,[0.76],[\"en\"]]]"
  check("google answer", parse_google(gs) == Done("你好世界", "en"), got=show_answer(parse_google(gs)))
  let g2 = "[[[\"第一句。\",\"First.\",null,null,10],[\"第二句。\",\"Second.\",null,null,10],[null,null,\"Dì èr\"]],null,\"en\"]"
  check("google answer in pieces", parse_google(g2) == Done("第一句。第二句。", "en"), got=show_answer(parse_google(g2)))
  check("google garbage", parse_google("<html>") is Failed(_))
  check("google empty", parse_google("[[],null,\"en\"]") is Failed(_))
  // MyMemory
  check("mymemory request", mymemory_request("Hello", "zh-CN") is Some({ verb: "GET", .. }))
  check("mymemory refuses long", mymemory_request("a".repeat(500), "zh-CN") is None)
  let mm = "{\"responseData\":{\"translatedText\":\"你好\",\"match\":1},\"responseStatus\":200}"
  check("mymemory answer", parse_mymemory(mm) == Done("你好", ""), got=show_answer(parse_mymemory(mm)))
  check("mymemory quota", parse_mymemory("{\"responseData\":{\"translatedText\":\"MYMEMORY WARNING: YOU USED ALL\"},\"responseStatus\":200}") is Failed(_))
  // the models
  let l = { ..d.openai, base_url: "https://api.example.com/v1/" }
  let r = llm_request(l, "sk-test", "Hello", "zh-CN")
  check("llm url", r.url == "https://api.example.com/v1/chat/completions", got=r.url)
  check("llm key in header only", r.headers.contains("Authorization: Bearer sk-test") && !r.body.contains("sk-test"))
  match json_of(r.body) {
    Some(Object(o)) =>
      check("llm body", jtext(o, "model", "") == "gpt-4o-mini" && o.get("messages") is Some(Array([_, _])))
    _ => check("llm body", false, got=r.body)
  }
  check("llm prompt target", llm_prompt("zh-CN").contains("Simplified Chinese"))
  check("openai no thinking field", !r.body.contains("thinking"))
  match json_of(llm_request(d.deepseek, "k", "x", "zh-CN", stream=true).body) {
    Some(Object(o)) =>
      check(
        "deepseek flash without thinking",
        jtext(o, "model", "") == "deepseek-flash" &&
        o.get("thinking") is Some(Object(t)) &&
        jtext(t, "type", "") == "disabled",
      )
    _ => check("deepseek flash without thinking", false)
  }
  check(
    "legacy deepseek-chat read as flash",
    parse_config("{\"deepseek\":{\"model\":\"deepseek-chat\"}}") is Ok({ deepseek: { model: "deepseek-flash", .. }, .. }),
  )
  let ls = "{\"id\":\"x\",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\" 你好 \"}}]}"
  check("llm answer", parse_llm("openai", ls) == Done("你好", ""), got=show_answer(parse_llm("openai", ls)))
  check("llm no choices", parse_llm("deepseek", "{\"choices\":[]}") is Failed(_))
  check("401 never quotes the body", read_answer("openai", 401, "", "{\"error\":{\"message\":\"Incorrect API key provided: sk-abc\"}}") is Failed(w) && !w.contains("sk-abc"))
  check("timeout said", read_answer("google", 0, "timeout", "") is Failed(w) && w.contains("超时"))
  check("429 falls back", falls_back(d, "google", 429) && falls_back(d, "google", 0) && !falls_back(d, "google", 400))
  check("no fallback when off", !falls_back({ ..d, fallback: "" }, "google", 0))
  check("no key, no request", request_for({ ..d, openai: { ..d.openai, key_env: "" } }, "openai", "x", "zh-CN") is Err(_))
  check("unknown service", request_for(d, "babelfish", "x", "zh-CN") is Err(_))
  // the cache
  let c = Cache::new(2)
  let k1 = cache_key(d, "google", "zh-CN", "a")
  check("cache key by language", k1 != cache_key(d, "google", "en", "a"))
  check("cache key by model", cache_key(d, "openai", "zh-CN", "a") != cache_key({ ..d, openai: { ..d.openai, model: "gpt-4.1" } }, "openai", "zh-CN", "a"))
  c.put("a", "A", "en")
  c.put("b", "B", "en")
  c.get("a") |> ignore
  c.put("c", "C", "en")
  check("cache lets the least used go", c.get("b") is None && c.get("a") is Some(_) && c.get("c") is Some(_))
  let c2 = Cache::new(5)
  c2.read(c.to_text())
  check("cache file round trip", c2.get("a") is Some({ text: "A", .. }) && c2.get("c") is Some(_) && c2.items.length() == 2)
  // the settings
  check("settings default round trip", parse_config(config_text(d)) == Ok(d))
  check("settings partial", parse_config("{\"hotkey\":\"Alt+Q\",\"cache\":false}") is Ok({ hotkey: "Alt+Q", cache: false, provider: "google", .. }))
  check("settings with BOM", parse_config("\u{FEFF}{\"provider\":\"DeepSeek\"}") is Ok({ provider: "deepseek", .. }))
  check("settings max_chars kept in range", parse_config("{\"max_chars\":5}") is Ok({ max_chars: 50, .. }))
  check("settings not JSON", parse_config("hotkey = x") is Err(_))
  // where the popup goes (left, top, right, bottom of the work area; dpi)
  let p1 = place_popup(100, 100, 380.0, 200.0, 0, 0, 1920, 1040, 96)
  check("place under the pointer", p1 == (84, 120, 380, 200), got=show_rect(p1))
  let p2 = place_popup(1900, 100, 380.0, 200.0, 0, 0, 1920, 1040, 96)
  check("place kept off the right edge", p2 == (1540, 120, 380, 200), got=show_rect(p2))
  let p3 = place_popup(100, 1000, 380.0, 200.0, 0, 0, 1920, 1040, 96)
  check("place above near the bottom", p3 == (84, 790, 380, 200), got=show_rect(p3))
  let p4 = place_popup(-10, 500, 380.0, 200.0, -2560, 0, 0, 1400, 144)
  check("place on a left monitor at 150%", p4 == (-570, 530, 570, 300), got=show_rect(p4))
  let p5 = place_popup(100, 50, 380.0, 2000.0, 0, 0, 1920, 1040, 96)
  check("place cut to the work area", p5 == (84, 0, 380, 1040), got=show_rect(p5))
  let p6 = place_popup(3000, -900, 380.0, 200.0, 2560, -1080, 4480, 0, 120)
  check("place on a monitor above at 125%", p6 == (2980, -875, 475, 250), got=show_rect(p6))
  let p7 = place_popup(100, 1000, 380.0, 120.0, 0, 0, 1920, 1040, 96, side=1)
  check("place kept under the pointer as it grows", p7 == (84, 920, 380, 120), got=show_rect(p7))
  let p8 = place_popup(100, 100, 380.0, 120.0, 0, 0, 1920, 1040, 96, side=2)
  check("place kept above the pointer", p8 == (84, 0, 380, 120), got=show_rect(p8))
  // an answer read as it comes
  let ev = "data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"，世界\"}}]}\n\ndata: [DONE]\n\n"
  let all = @utf8.encode(ev)
  // (cut inside 你's three bytes, and inside a line)
  let cut_at = 41
  let one = Bytes::makei(cut_at, fn(i) { all[i] })
  let two = Bytes::makei(all.length() - cut_at, fn(i) { all[cut_at + i] })
  let sse = Sse::new()
  let a1 = sse.feed(one)
  let a2 = sse.feed(two)
  check("sse pieces cut mid-character", a1 + a2 == "你好，世界" && sse.done, got="\{a1}|\{a2}|\{sse.done}")
  let sse2 = Sse::new()
  check("sse ignores other lines", sse2.feed(@utf8.encode(": keep-alive\n\nevent: x\ndata: {\"choices\":[]}\n")) == "")
  check("llm stream body", llm_request(d.openai, "k", "x", "zh-CN", stream=true).body.contains("\"stream\":true"))
  // a model's answer typed out as its pieces come
  check("pace: the first character at once", reveal_pace(3, 100.0, 16.0, 0.0, false, true).0 == 1)
  let (k1, c1) = reveal_pace(2, 100.0, 16.0, 0.0, false, false)
  check("pace: a piece spread over the time till the next", k1 == 0 && c1 > 0.2 && c1 < 0.4, got="\{k1} \{c1}")
  let slow = steps_to_type(2, 100.0, false)
  check("pace: two characters over about a piece's gap", slow >= 6 && slow <= 14, got="\{slow}")
  let at_end = steps_to_type(40, 200.0, true)
  let going = steps_to_type(40, 200.0, false)
  check("pace: all come, caught up sooner", at_end < going, got="\{at_end} \{going}")
  check("pace: never more than are behind", reveal_pace(3, 30.0, 50.0, 5.0, true, false) == (3, 0.0))
  let fp = fade_pieces("你好世界".to_array(), [0.0, 0.0, 300.0, 400.0], 410.0, 0xF7F8FAFFL)
  check(
    "fade: those in wholly in the paragraph's ink, the rest fading",
    fp.length() == 3 &&
    fp[0] == ("你好", 0L) &&
    fp[1].0 == "世" &&
    fp[2].0 == "界" &&
    (fp[2].1 & 0xFFL) < (fp[1].1 & 0xFFL) &&
    (fp[1].1 & 0xFFFFFF00L) == 0xF7F8FA00L,
    got=fp.map(fn(p) { "\{p.0}:\{p.1}" }).join(","),
  )
  check("fade: only those shown", fade_pieces("abc".to_array(), [0.0], 1000.0, 0xF7F8FAFFL) == [("a", 0L)])
  say("\{passed.val} passed, \{failed.val} failed")
  if failed.val == 0 {
    0
  } else {
    1
  }
}

///|
/// How many steps (16 ms apart) type out `behind` characters come in pieces `gap` ms apart (reveal_pace), none shown yet.
fn steps_to_type(behind : Int, gap : Double, ended : Bool) -> Int {
  let mut left = behind
  let mut credit = 0.0
  let mut steps = 0
  while left > 0 && steps < 1000 {
    let (k, c) = reveal_pace(left, gap, 16.0, credit, ended, false)
    left = left - k
    credit = c
    steps = steps + 1
  }
  steps
}

///|
/// One real request: `--smoke [google|mymemory|openai|deepseek] <words>`. 0 a translation came.
fn smoke(args : Array[String]) -> Int {
  let wrong = load_config()
  if wrong != "" {
    say("settings: \{wrong}")
  }
  let c = config.val
  let (p, words) = if args.length() > 2 {
    (args[1], args[2])
  } else if args.length() > 1 {
    (c.provider, args[1])
  } else {
    (c.provider, "Hello, world! This is Glance.")
  }
  let text = clean_text(words)
  let target = choose_target(c, text)
  match request_for(c, p, text, target) {
    Err(why) => {
      say("\{p}: \{why}")
      1
    }
    Ok(r) => {
      let got = text_of(gl_http_now(cstr(r.verb), cstr(r.url), cstr(r.headers), @utf8.encode(r.body), r.timeout))
      let hs = StringBuilder()
      let bs = StringBuilder()
      let mut in_body = false
      for ch in got {
        if in_body {
          bs.write_char(ch)
        } else if ch == '\n' {
          in_body = true
        } else {
          hs.write_char(ch)
        }
      }
      let head = hs.to_string()
      let body = bs.to_string()
      let parts = head.split(" ").map(fn(s) { s.to_owned() }).collect()
      let status = if parts.length() > 0 { @string.parse_int(parts[0]) catch { _ => 0 } } else { 0 }
      let err = if parts.length() > 1 { parts[1] } else { "" }
      let ms = if parts.length() > 2 { parts[2] } else { "?" }
      match read_answer(p, status, if err == "-" { "" } else { err }, body) {
        Done(t, src) => {
          say("\{provider_name(p)}: \{status} in \{ms} ms, \{lang_zh(src)} → \{lang_zh(target)}")
          say(t)
          0
        }
        Failed(why) => {
          say("\{provider_name(p)}: \{status} \{err} in \{ms} ms: \{why}")
          1
        }
      }
    }
  }
}
