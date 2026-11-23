// The popup: what Glance shows by the pointer, put up the moment the shortcut is pressed (a thin caret in it till
// something comes), the words read filled in as they are read and the translation as it comes (a model's typed out as
// its pieces come). A window of mbui's beside the first, made see-through (patches/mbui-clear-window.patch) and then
// what it is by gl_popup_own: no frame, not on the taskbar, over the others, never taking the keyboard from the program
// the words were read in, the system's acrylic behind it with the system's rounded corners, edge and shadow. In it one
// card: a head with the languages and the service, and 复制 once the translation is all there; the words read (muted);
// a note where they were cut; the translation. It can be dragged by any part of it but its button.
//
// Its content comes in rising a few points as it turns opaque (170 ms, ease-out) as its window is shown, and goes
// fading (110 ms) as Escape or a click outside closes it, its window hidden after.
//
// A model's answer comes in pieces of a character or two, unevenly: it is typed out at the pace the pieces come
// (reveal_pace), each character fading in as it is typed (fade_pieces), so it flows rather than jumps; the head stays
// as it is, so the card grows only at its foot, a line at a time, and its window grows to it smoothly (gl_popup_place).
//
// Its size is the card's, laid out at its width (View::laid_size, in points) each time what it shows changes; where it
// goes is worked out here (place_popup: under the pointer, kept inside the work area of the pointer's monitor at that
// monitor's scale, kept on the side it was first put on as it grows), and the window put there by gl_popup_place.

///|
let pop_src : @signals.Signal[String] = @signals.signal("")

///|
let pop_meta : @signals.Signal[String] = @signals.signal("")

///|
let pop_note : @signals.Signal[String] = @signals.signal("")

///|
/// 0 a translation, 1 a word of Glance's own (nothing selected…), 2 what went wrong, 3 a translation on its way (what has
/// come of it so far typed out; a caret while nothing has).
let pop_kind : @signals.Signal[Int] = @signals.signal(0)

///|
/// The caret's blink while nothing has come yet: bright or dim, turned every 530 ms (card_words).
let caret_on : @signals.Signal[Bool] = @signals.signal(true)

// ---- the translation typed out ----

///|
/// What has come of the translation (all of it, for one shown whole), and the moment each of its characters shown so
/// far was shown (as many as are shown: those after them are still to be typed).
let rv_to : Ref[Array[Char]] = Ref([])

///|
let rv_at : Ref[Array[Double]] = Ref([])

///|
/// The moment the characters are drawn as of (the latest step's).
let rv_now : Ref[Double] = Ref(0.0)

///|
/// Told each time what is shown of the translation changes: its words are made again from the above.
let rv_rev : @signals.Signal[Int] = @signals.signal(0)

///|
/// Whether any of the translation shows.
let rv_any : @signals.Signal[Bool] = @signals.signal(false)

///|
/// Whether all of it has come and shows, faded in (its 复制 comes then).
let rv_done : @signals.Signal[Bool] = @signals.signal(true)

///|
/// Typed out (a model's answer as it comes), not shown whole; and whether all of it has come.
let rv_typed : Ref[Bool] = Ref(false)

///|
let rv_ended : Ref[Bool] = Ref(true)

///|
/// How long apart its pieces come (ms, a running mean), and when the last came: the pace it is typed at.
let rv_gap : Ref[Double] = Ref(100.0)

///|
let rv_came_at : Ref[Double] = Ref(-1.0)

///|
/// What of a character the steps so far have typed beyond those shown, and the moment of the last step; whether a step
/// is asked for.
let rv_credit : Ref[Double] = Ref(0.0)

///|
let rv_step_at : Ref[Double] = Ref(0.0)

///|
let rv_stepping : Ref[Bool] = Ref(false)

///|
/// How long a character takes to fade in as it is typed; how often a step types.
let fade_ms : Double = 220.0

///|
let step_ms : Double = 16.0

///|
/// How many characters a step `dt` ms after the last types where `behind` have come and are not shown yet, their
/// pieces coming every `gap` ms (a running mean): enough to be through them about as the next piece comes (sooner
/// where all have come, `ended`), what is short of a character kept (`credit`) for the next step; the first at once.
/// The count and the credit left.
fn reveal_pace(behind : Int, gap : Double, dt : Double, credit : Double, ended : Bool, first : Bool) -> (Int, Double) {
  if behind <= 0 {
    return (0, 0.0)
  }
  let horizon = if ended {
    if gap < 120.0 {
      gap
    } else {
      120.0
    }
  } else {
    gap * 1.15
  }
  let mut c = credit + behind.to_double() / horizon * dt
  if first && c < 1.0 {
    c = 1.0
  }
  let mut k = c.to_int()
  if k > behind {
    k = behind
  }
  (k, if k == behind { 0.0 } else { c - k.to_double() })
}

///|
/// What the translation's characters `chars` shown at moments `at` look like at moment `now`: its pieces of one ink,
/// those faded in wholly in the paragraph's (0), those still fading in `base` at what alpha they have reached
/// (ease-out, in 16 steps). Only those shown (as many as `at`).
fn fade_pieces(chars : Array[Char], at : Array[Double], now : Double, base : Int64) -> Array[(String, Int64)] {
  let out : Array[(String, Int64)] = []
  let n = if at.length() < chars.length() { at.length() } else { chars.length() }
  let piece = StringBuilder()
  let mut ink = -1L
  for i in 0..<n {
    let k = (now - at[i]) / fade_ms
    let a = if k >= 1.0 {
      16
    } else if k <= 0.0 {
      0
    } else {
      (16.0 * (1.0 - (1.0 - k) * (1.0 - k))).to_int()
    }
    let this = if a >= 16 {
      0L
    } else {
      (base & 0xFFFFFF00L) | (a * 16).to_int64()
    }
    if this != ink && i > 0 {
      out.push((piece.to_string(), ink))
      piece.reset()
    }
    ink = this
    piece.write_char(chars[i])
  }
  if n > 0 {
    out.push((piece.to_string(), ink))
  }
  out
}

///|
/// The translation's words as they are drawn now (fade_pieces).
fn reveal_runs() -> Array[@text.Run] {
  fade_pieces(rv_to.val, rv_at.val, rv_now.val, ink_main).map(fn(p) { @view.words_run(p.0, ink=p.1) })
}

///|
/// What shows of the translation set to `text`: whole at once, or `typed` out from what shows of it already where
/// `text` still starts with that (a model's answer grown by a piece), `ended` once all of it has come.
fn reveal_set(text : String, typed~ : Bool, ended~ : Bool) -> Unit {
  let to = text.to_array()
  let card = pop_card.val
  let now = match card {
    Some(c) => c.cause_at()
    None => 0.0
  }
  rv_now.val = now
  if !typed || card is None {
    rv_typed.val = false
    rv_ended.val = true
    rv_to.val = to
    rv_at.val = Array::make(to.length(), -1.0e9)
    rv_credit.val = 0.0
    rv_any.set(to.length() > 0)
    rv_done.set(true)
    rv_rev.set(rv_rev.untracked() + 1)
    return
  }
  let old = rv_to.val
  let shown = rv_at.val.length()
  let mut keeps = rv_typed.val && shown <= to.length()
  if keeps {
    for i in 0..<shown {
      if old[i] != to[i] {
        keeps = false
        break
      }
    }
  }
  if !keeps {
    rv_at.val = []
    rv_credit.val = 0.0
    rv_came_at.val = -1.0
    rv_gap.val = 100.0
  }
  if !keeps || to.length() > old.length() {
    if rv_came_at.val >= 0.0 {
      let g = rv_gap.val * 0.6 + (now - rv_came_at.val) * 0.4
      rv_gap.val = if g < 30.0 {
        30.0
      } else if g > 260.0 {
        260.0
      } else {
        g
      }
    }
    rv_came_at.val = now
  }
  rv_typed.val = true
  rv_ended.val = ended
  rv_to.val = to
  rv_any.set(rv_at.val.length() > 0)
  rv_done.set(false)
  rv_rev.set(rv_rev.untracked() + 1)
  reveal_go(now)
}

///|
fn reveal_go(now : Double) -> Unit {
  guard !rv_stepping.val else { return }
  guard pop_card.val is Some(c) else { return }
  rv_stepping.val = true
  rv_step_at.val = now
  c.at_moment(now + step_ms, reveal_step, later=true) |> ignore
}

///|
/// A step of the typing: what reveal_pace says typed, those fading go on fading; asked again till all that has come
/// shows faded in; the window grown to the card where it grew.
fn reveal_step() -> Unit {
  rv_stepping.val = false
  guard rv_typed.val else { return }
  guard pop_card.val is Some(c) else { return }
  let now = c.cause_at()
  let dt = now - rv_step_at.val
  rv_step_at.val = now
  rv_now.val = now
  let total = rv_to.val.length()
  let n = rv_at.val.length()
  let (k, credit) = reveal_pace(total - n, rv_gap.val, if dt > 50.0 { 50.0 } else { dt }, rv_credit.val, rv_ended.val, n == 0)
  rv_credit.val = credit
  for _ in 0..<k {
    rv_at.val.push(now)
  }
  let shown = rv_at.val.length()
  let fading = shown > 0 && now - rv_at.val[shown - 1] < fade_ms
  rv_any.set(shown > 0)
  rv_rev.set(rv_rev.untracked() + 1)
  if shown < total || fading {
    rv_stepping.val = true
    c.at_moment(now + step_ms, reveal_step, later=true) |> ignore
  } else if rv_ended.val {
    rv_done.set(true)
  }
  popup_refit()
}

///|
let pop_copied : @signals.Signal[Bool] = @signals.signal(false)

///|
/// The translation as it is copied (whole: the popup may cut it short).
let pop_full : Ref[String] = Ref("")

///|
let pop_card : Ref[@view.View?] = Ref(None)

///|
let card_w : Double = 380.0

///|
/// The shadow's margin round the card (points: left, top, right, bottom), the window's beyond the card.
let halo : (Double, Double, Double, Double) = (0.0, 0.0, 0.0, 0.0)


///|
let ink_main : Int64 = 0xF7F8FAFFL

///|
let ink_soft : Int64 = 0xD9DDE4FFL

///|
let ink_muted : Int64 = 0xAAB0BBFFL

///|
let ink_faint : Int64 = 0x949BA7FFL

///|
let ink_warn : Int64 = 0xF2C47CFFL

///|
let ink_error : Int64 = 0xFF9E95FFL

///|
/// The card coming or going: (a count, so each asking is a change; 0 out of sight, 1 coming in, 2 going).
let pop_anim : @signals.Signal[(Int, Int)] = @signals.signal((0, 0))

///|
fn pop_animate(kind : Int) -> Unit {
  let (n, _) = pop_anim.untracked()
  pop_anim.set((n + 1, kind))
}

///|
/// Whether the popup is up as the app sees it (placed, not closed since).
let pop_up : Ref[Bool] = Ref(false)

///|
/// Which side of the pointer the popup up now was put on: 1 under it, 2 above it.
let placed_side : Ref[Int] = Ref(1)

///|
let theme_kept : @ui.Theme = @ui.Theme::dark()

///|
fn popup_window(root : @view.View) -> Unit {
  root.box(fn(room) {
    room.over(Is(true)).padding(Is(halo)).lines_up(Is(Some(Start))).lies_along(Is(Start)) |> ignore
    room.box(fn(card) { card_of(card) }) |> ignore
  })
  |> ignore
  gl_post_built()
}

///|
fn card_of(card : @view.View) -> Unit {
  pop_card.val = Some(card)
  let shown = @motion.NodeWay::new(0.0)
  card.reacts(fn() { pop_anim.get() }, at_start=false, fn(a) {
    let (_, kind) = a
    if kind == 1 {
      shown.go(card, 1.0, @motion.tween(170.0, ease=Out))
    } else if kind == 2 {
      shown.go(card, 0.0, @motion.tween(110.0, ease=Out))
      card.at_moment(card.cause_at() + 120.0, fn() { if pop_anim.untracked().1 == 2 { gl_popup_hide() } }, later=true)
      |> ignore
    } else {
      shown.put(0.0)
    }
  })
  card
  .width(Is(Some(card_w)))
  .shrink(Is(0.0))
  .padding(Is((16.0, 10.0, 16.0, 14.0)))
  .gap(Is(6.0))
  .alpha(By(fn() { shown.shown(card) }))
  .drawn_off(By(fn() { (0.0, 8.0 * (1.0 - shown.shown(card))) }))
  .on_drag(fn(d) {
    match d.kind {
      Down => gl_drag_begin()
      Moved => gl_drag_move()
      _ => ()
    }
  })
  |> ignore
  card_words(card)
}

///|
/// The card's parts, top down: its head (the languages and the service; 复制), the words read, the note where they were
/// cut, then the translation (a caret where nothing of it has come yet). All that changes in height as a translation
/// comes is at its foot, so the card grows there alone.
fn card_words(card : @view.View) -> Unit {
  card.box(fn(head) {
    head
    .row(Is(true))
    .lines_up(Is(Some(Middle)))
    .gap(Is(8.0))
    .min_height(Is(Some(24.0)))
    |> ignore
    head.box(fn(m) {
      m
      .grow(Is(1.0))
      .shrink(Is(1.0))
      .min_width(Is(Some(0.0)))
      .words(By(fn() { pop_meta.get() }), look={
        ..@view.words_plain,
        size: 11.0,
        line: 15.0,
        wrap: false,
      })
      .ink(Is(ink_faint))
      |> ignore
    })
    |> ignore
    copy_button(head)
  })
  |> ignore
  card.box(fn(s) {
    s
    .laid_nowhere(By(fn() { pop_src.get() == "" }))
    .words(By(fn() { pop_src.get() }), look={
      ..@view.words_plain,
      size: 12.0,
      line: 17.0,
      max_lines: 2,
    })
    .ink(Is(ink_muted))
    |> ignore
  })
  |> ignore
  card.box(fn(n) {
    n
    .laid_nowhere(By(fn() { pop_note.get() == "" }))
    .words(By(fn() { pop_note.get() }), look={
      ..@view.words_plain,
      size: 11.5,
      line: 16.0,
    })
    .ink(Is(ink_warn))
    |> ignore
  })
  |> ignore
  card.box(fn(c) {
    // (nothing come yet: a thin caret, breathing, a line tall, where the first character will be)
    let glow = @motion.NodeWay::new(1.0)
    let waiting = fn() { pop_kind.get() == 3 && !rv_any.get() }
    c.reacts(fn() { (waiting(), caret_on.get()) }, fn(v) {
      let (on, bright) = v
      if on {
        glow.go(c, if bright { 1.0 } else { 0.2 }, @motion.tween(420.0, ease=InOut))
        c.at_moment(c.cause_at() + 530.0, fn() { caret_on.set(!caret_on.untracked()) }, later=true) |> ignore
      } else {
        glow.put(1.0)
      }
    })
    c
    .laid_nowhere(By(fn() { !waiting() }))
    .row(Is(true))
    .lines_up(Is(Some(Middle)))
    .height(Is(Some(23.0)))
    |> ignore
    c.box(fn(bar) {
      bar
      .width(Is(Some(2.0)))
      .height(Is(Some(16.0)))
      .radius(Is(1.0))
      .ground(Is(ink_soft))
      .alpha(By(fn() { glow.shown(c) }))
      |> ignore
    })
    |> ignore
  })
  |> ignore
  card.box(fn(t) {
    t
    .laid_nowhere(By(fn() { !rv_any.get() }))
    .words_runs(
      By(fn() {
        rv_rev.get() |> ignore
        reveal_runs()
      }),
      look={ ..@view.words_plain, size: 15.0, line: 23.0, max_lines: 20 },
    )
    .ink(By(fn() {
      match pop_kind.get() {
        2 => ink_error
        1 => ink_soft
        _ => ink_main
      }
    }))
    |> ignore
  })
  |> ignore
}

///|
/// 复制, in the card's head: there once the translation is all there and faded in, coming in as it is; not there (seen
/// or pressed) before.
fn copy_button(parent : @view.View) -> Unit {
  parent.box(fn(b) {
    let seen = @motion.NodeWay::new(0.0)
    let ready = fn() { pop_kind.get() == 0 && rv_done.get() }
    b.reacts(ready, fn(on) { if on { seen.go(b, 1.0, @motion.tween(180.0, ease=Out)) } else { seen.put(0.0) } })
    b
    .height(Is(Some(22.0)))
    .padding(Is((9.0, 0.0, 9.0, 0.0)))
    .radius(Is(6.0))
    .shrink(Is(0.0))
    .lines_up(Is(Some(Middle)))
    .lies_along(Is(Middle))
    .presses(By(ready))
    .alpha(By(fn() { seen.shown(b) }))
    .cursor(Is(Some(Hand)))
    .says(By(fn() { Some(@view.said(Button, label="复制译文")) }))
    .on_press(copy_translation)
    .ground(By(fn() {
      if b.pressed() {
        0x555A67FFL
      } else if b.pointed() {
        0x494E5AFFL
      } else {
        0x3C404AFFL
      }
    }))
    |> ignore
    b.box(fn(w) {
      w
      .words(By(fn() { if pop_copied.get() { "已复制" } else { "复制" } }), look={
        ..@view.words_plain,
        size: 11.5,
        weight: 500,
        line: 15.0,
        wrap: false,
      })
      .ink(By(fn() { if b.pointed() { ink_main } else { ink_soft } }))
      |> ignore
    })
    |> ignore
  })
  |> ignore
}

///|
fn copy_translation() -> Unit {
  if pop_full.val != "" {
    @ui.clipboard_set(pop_full.val)
    pop_copied.set(true)
    log("copied: \{char_count(pop_full.val)} chars")
  }
}

///|
/// Where the popup goes for a pointer at (ax, ay) and a card w by h points, on a monitor whose work area is l, t, r, b
/// at `dpi`: its rectangle in the screen's pixels. Under the pointer and a little to its left, else above it where
/// there is no room below; never past an edge of the work area (a card taller than it is cut to it).
fn place_popup(
  ax : Int,
  ay : Int,
  w : Double,
  h : Double,
  l : Int,
  t : Int,
  r : Int,
  b : Int,
  dpi : Int,
  side? : Int = 0,
) -> (Int, Int, Int, Int) {
  let k = (if dpi > 0 { dpi } else { 96 }).to_double() / 96.0
  let mut pw = (w * k).ceil().to_int()
  let mut ph = (h * k).ceil().to_int()
  if pw > r - l {
    pw = r - l
  }
  if ph > b - t {
    ph = b - t
  }
  let below = (20.0 * k).round().to_int()
  let above = (10.0 * k).round().to_int()
  let mut x = ax - (16.0 * k).round().to_int()
  let mut y = ay + below
  // (`side`: 1 kept under the pointer, 2 kept above it, as it was first put, so a card growing as its words come does
  // not jump to the other side; 0 under it where there is room)
  if side == 2 || (side == 0 && y + ph > b) {
    y = ay - above - ph
  }
  if y < t {
    y = t
  }
  if y + ph > b {
    y = b - ph
  }
  if x + pw > r {
    x = r - pw
  }
  if x < l {
    x = l
  }
  (x, y, pw, ph)
}

///|
/// Whether the popup's window is made (as the run's first message between frames comes: window 0 is there then).
let popup_owned : Ref[Bool] = Ref(false)

///|
fn own_popup() -> Unit {
  if popup_owned.val {
    return
  }
  gl_next_clear()
  let wid = @ui.window_open_here("popup")
  if wid <= 0 {
    return
  }
  let own = gl_popup_own(wid)
  if own > 0 {
    popup_owned.val = true
    log("popup: \{if own == 1 { "acrylic behind it" } else { "no acrylic (plain)" }}")
  }
}

///|
/// Where the pointer was for the popup up now, and the card's size it was last placed at (points).
let placed_at : Ref[(Int, Int)] = Ref((0, 0))

///|
let placed_size : Ref[(Double, Double)] = Ref((0.0, 0.0))

///|
/// The popup shown for the pointer at (ax, ay), at the size its card is laid out at now: its card placed by
/// place_popup, its window that and the shadow's margin round it.
fn popup_show(ax : Int, ay : Int) -> Unit {
  own_popup()
  let (w, h) = match pop_card.val {
    Some(c) => c.laid_size()
    None => (card_w, 120.0)
  }
  placed_at.val = (ax, ay)
  placed_size.val = (w, h)
  let m = numbers_of(text_of(gl_monitor_at(ax, ay)))
  if m.length() < 5 {
    return
  }
  // (up already, as its words come: kept on the side of the pointer it was first put on)
  let side = if pop_up.val { placed_side.val } else { 0 }
  let (x, y, pw, ph) = place_popup(ax, ay, w, h, m[0], m[1], m[2], m[3], m[4], side~)
  if side == 0 {
    placed_side.val = if y >= ay { 1 } else { 2 }
  }
  let k = (if m[4] > 0 { m[4] } else { 96 }).to_double() / 96.0
  let (hl, ht, hr, hb) = halo
  let l = (hl * k).round().to_int()
  let t = (ht * k).round().to_int()
  let r = (hr * k).round().to_int()
  let b = (hb * k).round().to_int()
  // (out of sight till its window is uncovered, {"do":"shown"}: it comes in from there; already up, it stays)
  if pop_up.val {
    pop_animate(1)
  } else {
    pop_animate(0)
  }
  pop_up.val = true
  gl_popup_place(x - l, y - t, pw + l + r, ph + t + b, l, t, r, b)
  @hostapi.request_frame()
  log("popup: card \{w.round().to_int()}x\{h.round().to_int()} pt at dpi \{m[4]}, placed \{x},\{y} \{pw}x\{ph}; \{text_of(gl_popup_state())}")
}

///|
/// The popup's window uncovered (its first frame drawn): the card comes in.
fn popup_shown() -> Unit {
  if pop_up.val {
    pop_animate(1)
  }
}

///|
/// The popup closed (Escape, a click outside it): the card goes, its window hidden after (card_of).
fn popup_gone() -> Unit {
  pop_up.val = false
  pop_animate(2)
}

///|
/// The popup up now placed again where its card has grown or shrunk since it was placed (a line more typed out).
fn popup_refit() -> Unit {
  guard pop_up.val else { return }
  guard pop_card.val is Some(c) else { return }
  if c.laid_size() != placed_size.val {
    popup_show(placed_at.val.0, placed_at.val.1)
  }
}

///|
/// What the card shows: its kind (pop_kind), the words read, the translation or what Glance says, the head, the note.
/// The translation shown whole, or `typed` out from what shows of it (a model's answer as it comes: reveal_set),
/// `ended` once all of it has come.
fn show_card(
  kind : Int,
  src : String,
  text : String,
  meta : String,
  note : String,
  typed? : Bool = false,
  ended? : Bool = true,
) -> Unit {
  pop_kind.set(kind)
  pop_src.set(src)
  pop_meta.set(meta)
  pop_note.set(note)
  pop_copied.set(false)
  pop_full.val = if kind == 0 { text } else { "" }
  reveal_set(text, typed~, ended~)
}
