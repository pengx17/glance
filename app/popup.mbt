// The popup: what Bob shows by the pointer once a translation is there (never a progress bar: nothing shows until there
// is something to read). mbui's window 0, made what it is by wb_popup_own as its tree is first built: no frame, not on
// the taskbar, over the others, never taking the keyboard from the program the words were read in. One card, dark as
// PinShot's panels are: the words read (one line, muted), the translation, a note where the words were cut, and a foot
// with the languages and the service, and 复制.
//
// Its size is the card's, laid out at its width (View::laid_size, in points) before it is placed; where it goes is
// worked out here (place_popup: under the pointer, kept inside the work area of the pointer's monitor at that
// monitor's scale), and the window put there by wb_popup_place.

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
let ground : Int64 = 0x1C1E23FFL

///|
let ink_main : Int64 = 0xF3F5F8FFL

///|
let ink_soft : Int64 = 0xC5CAD3FFL

///|
let ink_muted : Int64 = 0x8C929EFFL

///|
let ink_faint : Int64 = 0x6E7480FFL

///|
let ink_warn : Int64 = 0xE5B567FFL

///|
let ink_error : Int64 = 0xFF8F87FFL

///|
let theme_kept : @ui.Theme = @ui.Theme::dark()

///|
fn popup_window(root : @view.View) -> Unit {
  root.box(fn(bg) { bg.over(Is(true)).ground(Is(ground)) |> ignore }) |> ignore
  root.box(fn(card) {
    pop_card.val = Some(card)
    card
    .width(Is(Some(card_w)))
    .shrink(Is(0.0))
    .padding(Is((16.0, 13.0, 16.0, 11.0)))
    .gap(Is(7.0))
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
        0x3B3F49FFL
      } else if b.pointed() {
        0x2F323AFFL
      } else {
        0x26292FFFL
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
/// Whether window 0 has been made the popup (wb_popup_own: it is made as the run's frames begin, after the tree).
let popup_owned : Ref[Bool] = Ref(false)

///|
fn own_popup() -> Unit {
  if !popup_owned.val && wb_popup_own() == 1 {
    popup_owned.val = true
  }
}

///|
/// The popup shown for the pointer at (ax, ay), at the size its card is laid out at now.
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
  wb_popup_place(x, y, pw, ph)
  @hostapi.request_frame()
  log("popup: card \{w.round().to_int()}x\{h.round().to_int()} pt at dpi \{m[4]}, placed \{x},\{y} \{pw}x\{ph}; \{text_of(wb_popup_state())}")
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
