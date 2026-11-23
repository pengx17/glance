// What Glance asks of the system, and nothing of its UI: one set of calls, answered on Windows by platform_win.c
// (the run, the icon, the shortcut, the popup's window, files), grab_win.cpp (the selection read) and http_win.c (the
// translation services). Text crosses as UTF-8 (paths and names ending in a NUL: cstr); what happens outside the frames
// comes on the channel "gl" (main.mbt).

///|
/// `s` as the native side reads a path or a name: UTF-8 ending in a NUL.
fn cstr(s : String) -> Bytes {
  @utf8.encode(s + "\u{0}")
}

///|
/// UTF-8 bytes as a string.
fn text_of(b : Bytes) -> String {
  @utf8.decode_lossy(b[:])
}

///|
/// The run begun: 1 it is the one run; 0 another runs, told `again` (0 say so, 1 open the settings, 2 quit, 3
/// translate the selection) or handed `text` (UTF-8, empty: none) to translate: this one ends.
#borrow(text)
extern "C" fn gl_start(again : Int, text : Bytes) -> Int = "gl_start"

///|
/// The run's arguments after the program's name, one a line.
extern "C" fn gl_args() -> Bytes = "gl_args"

///|
/// The run ended, its icon taken away first.
extern "C" fn gl_quit() -> Unit = "gl_quit"

///|
/// The run ended with `code` (the command line's: --selftest).
extern "C" fn gl_exit(code : Int) -> Unit = "gl_exit"

///|
/// Text on the console (--selftest, --smoke).
#borrow(text)
extern "C" fn gl_print(text : Bytes) -> Unit = "gl_print"

///|
fn say(line : String) -> Unit {
  gl_print(@utf8.encode(line + "\n"))
}

///|
/// A line in the log (glance.log in the data folder). Never what was read or translated, never a key.
#borrow(line)
extern "C" fn gl_log(line : Bytes) -> Unit = "gl_log"

///|
fn log(line : String) -> Unit {
  gl_log(@utf8.encode(line))
}

///|
/// The folder of the settings, the cache and the log (%APPDATA%\Glance), made.
extern "C" fn gl_data_dir() -> Bytes = "gl_data_dir"

///|
fn data_file(name : String) -> String {
  text_of(gl_data_dir()) + "\\" + name
}

///|
#borrow(path)
extern "C" fn gl_read_file(path : Bytes) -> Bytes = "gl_read_file"

///|
/// `data` written to `path` whole: 1 when it is there.
#borrow(path, data)
extern "C" fn gl_write_file(path : Bytes, data : Bytes) -> Int = "gl_write_file"

///|
#borrow(path)
extern "C" fn gl_delete_file(path : Bytes) -> Int = "gl_delete_file"

///|
/// An environment variable (the run's, else the person's own as set since): "" none.
#borrow(name)
extern "C" fn gl_env(name : Bytes) -> Bytes = "gl_env"

///|
/// A file opened in Notepad.
#borrow(path)
extern "C" fn gl_edit_file(path : Bytes) -> Unit = "gl_edit_file"

///|
/// A folder or a link opened.
#borrow(what)
extern "C" fn gl_open(what : Bytes) -> Unit = "gl_open"

///|
/// The icon's menu: "key\twords\tflags" lines (c checked, g greyed, d bold), "-" a separator; each item's key is told
/// back as it is chosen.
#borrow(lines)
extern "C" fn gl_set_menu(lines : Bytes) -> Unit = "gl_set_menu"

///|
#borrow(text)
extern "C" fn gl_tray_tip(text : Bytes) -> Unit = "gl_tray_tip"

///|
/// A note from the icon (the system's notification); clicked, it opens the settings.
#borrow(title, text)
extern "C" fn gl_tray_note(title : Bytes, text : Bytes) -> Unit = "gl_tray_note"

///|
fn note(title : String, text : String) -> Unit {
  gl_tray_note(cstr(title), cstr(text))
}

///|
extern "C" fn gl_tray_on() -> Int = "gl_tray_on"

///|
/// The global shortcut set to `mods` (Alt 1, Ctrl 2, Shift 4, Win 8) with `vk` (0: none): 1 it is ours, 0 another
/// program has it.
extern "C" fn gl_hotkey(mods : Int, vk : Int) -> Int = "gl_hotkey"

///|
/// The next window opened (@ui.window_open_here) see-through where nothing is drawn.
extern "C" fn gl_next_clear() -> Unit = "gl_next_clear"

///|
/// Window `wid` (see-through) made the popup (no frame, not on the taskbar, over the others, never activated) and
/// hidden, window 0 hidden for good: 1 done.
extern "C" fn gl_popup_own(wid : Int) -> Int = "gl_popup_own"

///|
/// {"do":"built"} told back on "gl" (the popup's card made, as its window's first frame is drawn).
extern "C" fn gl_post_built() -> Unit = "gl_post_built"

///|
/// The popup hidden (its going over).
extern "C" fn gl_popup_hide() -> Unit = "gl_popup_hide"

///|
/// The popup dragged: the press (where the pointer and the window are kept) and each move (the window following).
extern "C" fn gl_drag_begin() -> Unit = "gl_drag_begin"

///|
extern "C" fn gl_drag_move() -> Unit = "gl_drag_move"

///|
/// The work area of the monitor nearest (x, y) (the screen's pixels): "left,top,right,bottom,dpi".
extern "C" fn gl_monitor_at(x : Int, y : Int) -> Bytes = "gl_monitor_at"

///|
/// The popup's window at x, y, w by h (the screen's pixels), its card inset by l, t, r, b in it (the shadow's margin),
/// shown without taking the keyboard: told back {"do":"shown"} as it is uncovered.
extern "C" fn gl_popup_place(
  x : Int,
  y : Int,
  w : Int,
  h : Int,
  l : Int,
  t : Int,
  r : Int,
  b : Int,
) -> Unit = "gl_popup_place"

///|
/// How the popup's window stands now: "visible V cloaked C rect x,y,w,h" (the log's).
extern "C" fn gl_popup_state() -> Bytes = "gl_popup_state"

///|
/// The hooks that close the popup (Escape, a click outside it) on, as the shortcut puts them.
extern "C" fn gl_session_begin() -> Unit = "gl_session_begin"

///|
/// The clipboard's text ("" none).
extern "C" fn gl_clipboard_text() -> Bytes = "gl_clipboard_text"

///|
/// Words to translate told back on "gl" as {"do":"text"} (a run started with --text): between frames, once the popup
/// is made.
#borrow(text)
extern "C" fn gl_post_text(text : Bytes) -> Unit = "gl_post_text"

///|
/// {"do":"ready"} told back on "gl": between the first frames, once mbui's window is there.
extern "C" fn gl_post_ready() -> Unit = "gl_post_ready"

///|
/// The pointer on the screen: "x,y" (pixels).
extern "C" fn gl_cursor() -> Bytes = "gl_cursor"

///|
/// An HTTPS request begun (`headers`: lines with CRLF between), its answer told on "gl" as {"do":"http","id":id,...};
/// `stream` 1: an answer of 200 told in pieces as it comes ({"do":"http-chunk"}), the last with no body.
#borrow(verb, url, headers, body)
extern "C" fn gl_http(
  id : Int,
  verb : Bytes,
  url : Bytes,
  headers : Bytes,
  body : Bytes,
  timeout_ms : Int,
  stream : Int,
) -> Unit = "gl_http"

///|
/// The same, waited for: "status err ms\n" then the body.
#borrow(verb, url, headers, body)
extern "C" fn gl_http_now(
  verb : Bytes,
  url : Bytes,
  headers : Bytes,
  body : Bytes,
  timeout_ms : Int,
) -> Bytes = "gl_http_now"

///|
extern "C" fn gl_autostart() -> Int = "gl_autostart"

///|
extern "C" fn gl_set_autostart(on : Int) -> Int = "gl_set_autostart"

///|
extern "C" fn gl_now_ms() -> Double = "gl_now_ms"

///|
/// A comma-separated line's numbers.
fn numbers_of(s : String) -> Array[Int] {
  let out : Array[Int] = []
  for part in s.split(",") {
    let t = part.trim(chars=" ").to_owned()
    out.push(@string.parse_int(t) catch { _ => 0 })
  }
  out
}

///|
/// `s` read as JSON (None: it is not).
fn json_of(s : String) -> Json? {
  try Some(@json.parse(s)) catch {
    _ => None
  }
}

///|
fn jtext(o : Map[String, Json], k : String, or : String) -> String {
  match o.get(k) {
    Some(String(s)) => s
    _ => or
  }
}

///|
fn jint(o : Map[String, Json], k : String, or : Int) -> Int {
  match o.get(k) {
    Some(Number(v, ..)) => v.to_int()
    _ => or
  }
}

///|
fn jbool(o : Map[String, Json], k : String, or : Bool) -> Bool {
  match o.get(k) {
    Some(True) => true
    Some(False) => false
    _ => or
  }
}

///|
/// `s` as a JSON string, quoted (what our own JSON is written with: the request bodies, the settings, the cache).
fn jq(s : String) -> String {
  let sb = StringBuilder()
  sb.write_char('"')
  for c in s {
    let n = c.to_int()
    if c == '"' {
      sb.write_string("\\\"")
    } else if c == '\\' {
      sb.write_string("\\\\")
    } else if c == '\n' {
      sb.write_string("\\n")
    } else if c == '\r' {
      sb.write_string("\\r")
    } else if c == '\t' {
      sb.write_string("\\t")
    } else if n < 0x20 {
      sb.write_string("\\u00")
      sb.write_char(hex_digit(n >> 4))
      sb.write_char(hex_digit(n & 15))
    } else {
      sb.write_char(c)
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
fn hex_digit(n : Int) -> Char {
  let d = "0123456789ABCDEF"
  d.code_unit_at(n & 15).to_int().unsafe_to_char()
}

///|
/// `s` percent-encoded as a URL's query takes it (UTF-8; letters, digits and -_.~ as they are).
fn url_encode(s : String) -> String {
  let sb = StringBuilder()
  let b = @utf8.encode(s)
  for i in 0..<b.length() {
    let n = b[i].to_int()
    let plain = (n >= 0x30 && n <= 0x39) ||
      (n >= 0x41 && n <= 0x5A) ||
      (n >= 0x61 && n <= 0x7A) ||
      n == 0x2D ||
      n == 0x5F ||
      n == 0x2E ||
      n == 0x7E
    if plain {
      sb.write_char(n.unsafe_to_char())
    } else {
      sb.write_char('%')
      sb.write_char(hex_digit(n >> 4))
      sb.write_char(hex_digit(n & 15))
    }
  }
  sb.to_string()
}
