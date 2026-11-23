// The popup: what Bob shows by the pointer once a translation is there (never a progress bar: nothing shows until there
// is something to read). A window of mbui's beside the first, made see-through (patches/mbui-clear-window.patch) and
// then what it is by wb_popup_own: no frame, not on the taskbar, over the others, never taking the keyboard from the
// program the words were read in. In it one card, drawn here with superellipse corners (mbui's own), a hairline edge
// and a soft shadow in the margin round it: the words read (muted), the translation, a note where the words were cut,
// and a foot with the languages and the service, and 复制. It can be dragged by any part of it but its button.
//
// It comes in rising a few points as it turns opaque (170 ms, ease-out) once its window is uncovered with its first
// frame drawn, and goes fading (110 ms) as Escape or a click outside closes it, its window hidden after.
//
// Its size is the card's, laid out at its width (View::laid_size, in points) before it is placed; where it goes is
// worked out here (place_popup: under the pointer, kept inside the work area of the pointer's monitor at that
// monitor's scale), and the window put there by wb_popup_place with the shadow's margin round the card.

///|
let pop_src : @signals.Signal[String] = @signals.signal("")

///|
let pop_text : @signals.Signal[String] = @signals.signal("")

///|
let pop_meta : @signals.Signal[String] = @signals.signal("")

///|
let pop_note : @signals.Signal[String] = @signals.signal("")

///|
/// 0 a translation, 1 a word of Bob's own (nothing selected…), 2 what went wrong.
let pop_kind : @signals.Signal[Int] = @signals.signal(0)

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
let halo : (Double, Double, Double, Double) = (26.0, 20.0, 26.0, 32.0)

///|
let card_ground : Int64 = 0x2C2F37FFL

///|
let card_edge : Int64 = 0xFFFFFF2EL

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
let theme_kept : @ui.Theme = @ui.Theme::dark()

///|
fn popup_window(root : @view.View) -> Unit {
  root.box(fn(room) {
    room.over(Is(true)).padding(Is(halo)).lines_up(Is(Some(Start))).lies_along(Is(Start)) |> ignore
    room.box(fn(card) { card_of(card) }) |> ignore
  })
  |> ignore
  wb_post_built()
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
      card.at_moment(card.cause_at() + 120.0, fn() { if pop_anim.untracked().1 == 2 { wb_popup_hide() } }, later=true)
      |> ignore
    } else {
      shown.put(0.0)
    }
  })
  card
  .width(Is(Some(card_w)))
  .shrink(Is(0.0))
  .padding(Is((17.0, 14.0, 17.0, 12.0)))
  .gap(Is(7.0))
  .radius(Is(16.0))
  .ground(Is(card_ground))
  .edge(Is((1.0, card_edge)))
  .shadow(Is((12.0, 5.0, 0x00000075L)))
  .alpha(By(fn() { shown.shown(card) }))
  .drawn_off(By(fn() { (0.0, 8.0 * (1.0 - shown.shown(card))) }))
  .on_drag(fn(d) {
    match d.kind {
      Down => wb_drag_begin()
      Moved => wb_drag_move()
      _ => ()
    }
  })
  |> ignore
  card_words(card)
}

///|
fn card_words(card : @view.View) -> Unit {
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
  card.box(fn(t) {
    t
    .words(By(fn() { pop_text.get() }), look={
      ..@view.words_plain,
      size: 15.0,
      line: 23.0,
      max_lines: 20,
    })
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
  card.box(fn(foot) {
    foot
    .row(Is(true))
    .lines_up(Is(Some(Middle)))
    .gap(Is(8.0))
    .min_height(Is(Some(22.0)))
    |> ignore
    foot.box(fn(m) {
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
    copy_button(foot)
  })
  |> ignore
}

///|
fn copy_button(parent : @view.View) -> Unit {
  parent.box(fn(b) {
    b
    .laid_nowhere(By(fn() { pop_kind.get() != 0 }))
    .height(Is(Some(22.0)))
    .padding(Is((9.0, 0.0, 9.0, 0.0)))
    .radius(Is(6.0))
    .shrink(Is(0.0))
    .lines_up(Is(Some(Middle)))
    .lies_along(Is(Middle))
    .presses(Is(true))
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
  if y + ph > b {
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
  wb_next_clear()
  let wid = @ui.window_open_here("popup")
  if wid > 0 && wb_popup_own(wid) == 1 {
    popup_owned.val = true
  }
}

///|
/// The popup shown for the pointer at (ax, ay), at the size its card is laid out at now: its card placed by
/// place_popup, its window that and the shadow's margin round it.
fn popup_show(ax : Int, ay : Int) -> Unit {
  own_popup()
  let (w, h) = match pop_card.val {
    Some(c) => c.laid_size()
    None => (card_w, 120.0)
  }
  let m = numbers_of(text_of(wb_monitor_at(ax, ay)))
  if m.length() < 5 {
    return
  }
  let (x, y, pw, ph) = place_popup(ax, ay, w, h, m[0], m[1], m[2], m[3], m[4])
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
  wb_popup_place(x - l, y - t, pw + l + r, ph + t + b, l, t, r, b)
  @hostapi.request_frame()
  log("popup: card \{w.round().to_int()}x\{h.round().to_int()} pt at dpi \{m[4]}, placed \{x},\{y} \{pw}x\{ph}; \{text_of(wb_popup_state())}")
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
fn show_card(kind : Int, src : String, text : String, meta : String, note : String) -> Unit {
  pop_kind.set(kind)
  pop_src.set(src)
  pop_text.set(text)
  pop_meta.set(meta)
  pop_note.set(note)
  pop_copied.set(false)
  pop_full.val = if kind == 0 { text } else { "" }
}
