// Words with their shape: a selection copied as HTML from a page (a browser's, Word's) read as Markdown, so its
// paragraphs, lists, headings and code reach the model, which is asked to keep them (translate.mbt's llm_prompt); and
// the translation, Markdown, read into blocks the popup lays out one by one (popup.mbt): paragraphs, list items with
// their marks hanging, headings, code blocks; `code` and **bold** within them. Each character the popup draws knows
// where it is in the text (its `src`), so the typing (popup.mbt's reveal_*) shows and fades it in at its turn.

// ---- HTML in, Markdown out ----

///|
/// The fragment of what a program copied as HTML (the clipboard's "HTML Format": a header, then a document marking
/// its fragment with <!--StartFragment--> and <!--EndFragment-->); "" where there is none.
fn html_fragment(html : String) -> String {
  let cs = html.to_array()
  let open = "<!--StartFragment-->".to_array()
  let close = "<!--EndFragment-->".to_array()
  let from = match find_chars(cs, open, 0) {
    Some(i) => i + open.length()
    None => return ""
  }
  let upto = match find_chars(cs, close, from) {
    Some(j) => j
    None => cs.length()
  }
  let sb = StringBuilder()
  for i in from..<upto {
    sb.write_char(cs[i])
  }
  sb.to_string()
}

///|
/// Where `w` is first in `cs` at or after `from`.
fn find_chars(cs : Array[Char], w : Array[Char], from : Int) -> Int? {
  let n = cs.length() - w.length()
  for i in from..=n {
    let mut same = true
    for k in 0..<w.length() {
      if cs[i + k] != w[k] {
        same = false
        break
      }
    }
    if same {
      return Some(i)
    }
  }
  None
}

///|
/// Markdown being written from HTML: what is written, how many line ends it ends with, a blank waiting to be written
/// before the next word, the lists it is in (numbered or not, the count so far), what it is inside of.
priv struct MdOut {
  out : StringBuilder
  mut ends : Int
  mut started : Bool
  mut blank : Bool
  lists : Array[(Bool, Int)]
  mut skip : Int
  mut pre : Int
  mut code : Int
  mut cells : Int
  mut marked : Bool
}

///|
fn MdOut::new() -> MdOut {
  {
    out: StringBuilder(),
    ends: 0,
    started: false,
    blank: false,
    lists: [],
    skip: 0,
    pre: 0,
    code: 0,
    cells: 0,
    marked: false,
  }
}

///|
/// At least `n` line ends before what comes next (none at the very start).
fn MdOut::block(self : MdOut, n : Int) -> Unit {
  self.blank = false
  // (an item's mark just written: what it holds begins on its line, a paragraph in it or not)
  if !self.started || self.marked {
    return
  }
  while self.ends < n {
    self.out.write_char('\n')
    self.ends = self.ends + 1
  }
}

///|
/// Words (or marks) written where a line has begun: inside a list, a line begun anew is indented under its item's words.
fn MdOut::put(self : MdOut, s : String) -> Unit {
  if self.ends > 0 && self.lists.length() > 0 {
    for _ in 0..<self.lists.length() {
      self.out.write_string("  ")
    }
  }
  self.out.write_string(s)
  self.ends = 0
  self.started = true
  self.marked = false
}

///|
fn MdOut::text(self : MdOut, c : Char) -> Unit {
  if self.skip > 0 {
    return
  }
  if self.pre > 0 {
    self.out.write_char(c)
    self.ends = if c == '\n' { self.ends + 1 } else { 0 }
    self.started = true
    return
  }
  if c == ' ' || c == '\n' || c == '\t' || c == '\r' || c == '\u{a0}' {
    if self.ends == 0 && self.started {
      self.blank = true
    }
    return
  }
  if self.blank {
    self.out.write_char(' ')
    self.blank = false
  }
  self.put(c.to_string())
}

///|
/// A mark within a line (`code`'s, **'s): the blank before it kept.
fn MdOut::mark(self : MdOut, m : String) -> Unit {
  if self.skip > 0 || self.pre > 0 {
    return
  }
  if self.blank {
    self.out.write_char(' ')
    self.blank = false
  }
  self.put(m)
}

///|
fn MdOut::tag(self : MdOut, name : String, closing : Bool) -> Unit {
  match name {
    "script" | "style" | "head" | "title" | "noscript" | "template" | "svg" =>
      self.skip = if closing { if self.skip > 0 { self.skip - 1 } else { 0 } } else { self.skip + 1 }
    _ if self.skip > 0 => ()
    "p" | "blockquote" | "table" => self.block(2)
    "div" | "section" | "article" | "header" | "footer" | "main" | "aside" | "nav" | "figure" | "figcaption" | "dl"
    | "dt" | "dd" | "address" | "details" | "summary" | "form" | "fieldset" => self.block(1)
    "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
      self.block(2)
      if !closing {
        let level = name.code_unit_at(1).to_int() - 0x30
        let sb = StringBuilder()
        for _ in 0..<level {
          sb.write_char('#')
        }
        sb.write_char(' ')
        self.put(sb.to_string())
      }
    }
    "ul" | "ol" =>
      if closing {
        if self.lists.length() > 0 {
          self.lists.pop() |> ignore
        }
        self.block(if self.lists.length() == 0 { 2 } else { 1 })
      } else {
        self.block(if self.lists.length() == 0 { 2 } else { 1 })
        self.lists.push((name == "ol", 0))
      }
    "li" =>
      if !closing {
        self.block(1)
        let depth = self.lists.length()
        let (ordered, n) = if depth > 0 { self.lists[depth - 1] } else { (false, 0) }
        if depth > 0 {
          self.lists[depth - 1] = (ordered, n + 1)
        }
        let sb = StringBuilder()
        for _ in 1..<depth {
          sb.write_string("  ")
        }
        sb.write_string(if ordered { "\{n + 1}. " } else { "- " })
        // (its mark at the line's own indent, not a continued item's)
        self.out.write_string(sb.to_string())
        self.ends = 0
        self.started = true
        self.marked = true
      }
    "br" => {
      self.blank = false
      self.out.write_char('\n')
      self.ends = self.ends + 1
    }
    "pre" =>
      if closing {
        if self.pre > 0 {
          self.pre = self.pre - 1
        }
        if self.ends == 0 {
          self.out.write_char('\n')
        }
        self.out.write_string("```")
        self.ends = 0
        self.block(2)
      } else {
        self.block(2)
        self.put("```\n")
        self.ends = 1
        self.pre = self.pre + 1
      }
    "code" | "kbd" | "samp" | "tt" =>
      if self.pre == 0 {
        if closing {
          if self.code > 0 {
            self.code = self.code - 1
            self.mark("`")
          }
        } else {
          self.code = self.code + 1
          self.mark("`")
        }
      }
    "strong" | "b" => if self.code == 0 { self.mark("**") }
    "tr" =>
      if !closing {
        self.block(1)
        self.cells = 0
      }
    "td" | "th" =>
      if !closing {
        if self.cells > 0 {
          self.mark(" | ")
        }
        self.cells = self.cells + 1
      }
    _ => ()
  }
}

///|
/// Markdown of the HTML `html` (a fragment as copied): its paragraphs, headings, lists (nested, numbered or not), code
/// (blocks and inline), bold, and tables' rows a line each; links as their words, pictures and scripts left out, its
/// blanks as a browser shows them.
fn html_to_md(html : String) -> String {
  let cs = html.to_array()
  let md = MdOut::new()
  let n = cs.length()
  let mut i = 0
  while i < n {
    let c = cs[i]
    if c == '<' {
      if i + 3 < n && cs[i + 1] == '!' && cs[i + 2] == '-' && cs[i + 3] == '-' {
        // (a comment, to its end)
        i = match find_chars(cs, "-->".to_array(), i + 4) {
          Some(j) => j + 3
          None => n
        }
        continue
      }
      let mut j = i + 1
      let mut quote = '\u{0}'
      while j < n && (quote != '\u{0}' || cs[j] != '>') {
        if quote != '\u{0}' {
          if cs[j] == quote {
            quote = '\u{0}'
          }
        } else if cs[j] == '"' || cs[j] == '\'' {
          quote = cs[j]
        }
        j = j + 1
      }
      let mut k = i + 1
      let closing = k < j && cs[k] == '/'
      if closing {
        k = k + 1
      }
      let name = StringBuilder()
      while k < j && (cs[k].is_ascii_alphabetic() || cs[k].is_ascii_digit()) {
        name.write_char(cs[k].to_ascii_lowercase())
        k = k + 1
      }
      md.tag(name.to_string(), closing)
      i = j + 1
    } else if c == '&' {
      let (ch, next) = entity_at(cs, i)
      md.text(ch)
      i = next
    } else {
      md.text(c)
      i = i + 1
    }
  }
  md_tidy(md.out.to_string())
}

///|
/// The character an entity at `cs[i]` ('&') stands for, and where what follows it begins; a lone '&' as itself.
fn entity_at(cs : Array[Char], i : Int) -> (Char, Int) {
  let n = cs.length()
  let mut j = i + 1
  while j < n && j - i <= 10 && cs[j] != ';' && cs[j] != '&' && cs[j] != '<' && cs[j] != ' ' {
    j = j + 1
  }
  if j >= n || cs[j] != ';' {
    return ('&', i + 1)
  }
  let sb = StringBuilder()
  for k in (i + 1)..<j {
    sb.write_char(cs[k])
  }
  let name = sb.to_string()
  let named = match name {
    "amp" => Some('&')
    "lt" => Some('<')
    "gt" => Some('>')
    "quot" => Some('"')
    "apos" => Some('\'')
    "nbsp" => Some(' ')
    "mdash" => Some('—')
    "ndash" => Some('–')
    "hellip" => Some('…')
    "lsquo" => Some('‘')
    "rsquo" => Some('’')
    "ldquo" => Some('“')
    "rdquo" => Some('”')
    "middot" => Some('·')
    "times" => Some('×')
    "rarr" => Some('→')
    "larr" => Some('←')
    "copy" => Some('©')
    "reg" => Some('®')
    "trade" => Some('™')
    "bull" => Some('•')
    _ => None
  }
  match named {
    Some(ch) => (ch, j + 1)
    None =>
      if name.length() > 1 && name.code_unit_at(0).to_int() == 0x23 {
        let hex = name.length() > 2 &&
          (name.code_unit_at(1).to_int() == 0x78 || name.code_unit_at(1).to_int() == 0x58)
        let mut v = 0
        let mut ok = true
        for k in (if hex { 2 } else { 1 })..<name.length() {
          let d = name.code_unit_at(k).to_int()
          let digit = if d >= 0x30 && d <= 0x39 {
            d - 0x30
          } else if hex && d >= 0x61 && d <= 0x66 {
            d - 0x61 + 10
          } else if hex && d >= 0x41 && d <= 0x46 {
            d - 0x41 + 10
          } else {
            ok = false
            0
          }
          v = v * (if hex { 16 } else { 10 }) + digit
          if v > 0x10FFFF {
            ok = false
          }
        }
        if ok && v > 0 && (v < 0xD800 || v > 0xDFFF) {
          (v.unsafe_to_char(), j + 1)
        } else {
          ('&', i + 1)
        }
      } else {
        ('&', i + 1)
      }
  }
}

///|
/// Markdown tidied: each line's blanks at its end gone, no more than one empty line together, none at either end.
fn md_tidy(s : String) -> String {
  let sb = StringBuilder()
  let mut empties = 0
  let mut any = false
  for line in s.split("\n") {
    let l = line.trim_end(chars=" \t").to_owned()
    if l == "" {
      empties = empties + 1
      continue
    }
    if any {
      sb.write_string(if empties > 0 { "\n\n" } else { "\n" })
    }
    sb.write_string(l)
    any = true
    empties = 0
  }
  sb.to_string()
}

///|
/// What a selection is sent as: its Markdown where that keeps its lines, else its words as copied, tidied. A page
/// whose lines are kept by its style (white-space: pre-wrap, as X's posts are) copies them as bare line ends in its
/// HTML, which a browser would show as blanks: there the words copied as plain text keep the paragraphs the Markdown
/// lost. Markdown with more shape than paragraphs (lists, headings, code) is kept as it is.
fn shaped_words(md : String, plain : String) -> String {
  if clean_text(md) == "" {
    return plain
  }
  let flat = plain_tidy(plain)
  if line_count(flat) > line_count(md) && !md_shaped(md) {
    flat
  } else {
    md
  }
}

///|
/// Words copied as plain text tidied to read well: each line's blanks at its ends gone and runs of blanks within it
/// one, no more than one empty line together, none at either end.
fn plain_tidy(s : String) -> String {
  let sb = StringBuilder()
  for c in s.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n") {
    let b = c == ' ' || c == '\t' || c == '\u{a0}' || c == '\u{3000}'
    sb.write_char(if b { ' ' } else { c })
  }
  let out = StringBuilder()
  for line in sb.to_string().split("\n") {
    let mut blank = false
    for c in line.trim(chars=" ") {
      if c == ' ' {
        blank = true
      } else {
        if blank {
          out.write_char(' ')
          blank = false
        }
        out.write_char(c)
      }
    }
    out.write_char('\n')
  }
  md_tidy(out.to_string())
}

///|
fn line_count(s : String) -> Int {
  let mut n = 0
  for line in s.split("\n") {
    if line.trim(chars=" \t") != "" {
      n = n + 1
    }
  }
  n
}

///|
/// Whether Markdown `md` has more shape than paragraphs: a list, a heading, a quote, code.
fn md_shaped(md : String) -> Bool {
  if md.contains("`") {
    return true
  }
  for line in md.split("\n") {
    let l = line.trim_start(chars=" ").to_owned()
    if l.has_prefix("- ") || l.has_prefix("#") || l.has_prefix("> ") {
      return true
    }
    let cs = l.to_array()
    let mut k = 0
    while k < cs.length() && cs[k].is_ascii_digit() {
      k = k + 1
    }
    if k > 0 && k + 1 < cs.length() && cs[k] == '.' && cs[k + 1] == ' ' {
      return true
    }
  }
  false
}

// ---- Markdown in, blocks out ----

///|
/// A stretch of a block's words in one style (0 plain, 1 code, 2 bold), and where its first character is in the text
/// (the rest follow it there one by one).
#derive(Eq, Debug)
struct MdSeg {
  text : String
  style : Int
  src : Int
}

///|
/// A block of the translation as the popup lays it out: what it is (0 a paragraph, 1 a list item, 2 a heading, 3 a
/// code block, 4 a quote), how deep (a list item's nesting), its mark (a list item's: "•", "1."), where its first
/// character is in the text (it shows once that does), and its words.
#derive(Eq, Debug)
struct MdBlock {
  kind : Int
  level : Int
  mark : String
  first : Int
  segs : Array[MdSeg]
}

///|
/// The blocks of Markdown `text`: lines read one by one, a blank line ending a paragraph or an item, a fence (```)
/// opening and closing a code block, "#"s a heading, "- ", "* ", "+ " or "1. " an item (its depth by its indent: two
/// blanks a level), "> " a quote; a line under a paragraph or an item, indented or not, its next line within it. Within
/// a block `code` and **bold**: one left open (its close still to come, as a model's answer comes) runs to the block's
/// end.
fn md_blocks(text : String) -> Array[MdBlock] {
  let cs = text.to_array()
  let n = cs.length()
  let blocks : Array[MdBlock] = []
  let mut fence = false
  let mut open = false
  let mut i = 0
  while i <= n {
    let mut e = i
    while e < n && cs[e] != '\n' {
      e = e + 1
    }
    // (the line is cs[i, e))
    let mut ind = 0
    let mut s = i
    while s < e && (cs[s] == ' ' || cs[s] == '\t') {
      ind = ind + (if cs[s] == '\t' { 2 } else { 1 })
      s = s + 1
    }
    let is_fence = e - s >= 3 && cs[s] == '`' && cs[s + 1] == '`' && cs[s + 2] == '`'
    if fence {
      if is_fence {
        fence = false
        open = false
      } else {
        let b = blocks[blocks.length() - 1]
        if b.segs.length() > 0 {
          b.segs.push({ text: "\n", style: 1, src: i - 1 })
        }
        // (its indent kept: it is code)
        if e > i {
          b.segs.push({ text: chars_text(cs, i, e), style: 1, src: i })
        }
      }
    } else if s == e {
      open = false
    } else if is_fence {
      blocks.push({ kind: 3, level: 0, mark: "", first: s, segs: [] })
      fence = true
      open = true
    } else {
      // (what kind of line: a heading's #s, an item's mark, a quote's >)
      let mut h = 0
      while s + h < e && cs[s + h] == '#' {
        h = h + 1
      }
      let heading = h >= 1 && h <= 6 && s + h < e && cs[s + h] == ' '
      let bullet = e - s >= 2 && (cs[s] == '-' || cs[s] == '*' || cs[s] == '+') && cs[s + 1] == ' '
      let mut d = 0
      while s + d < e && cs[s + d].is_ascii_digit() && d < 4 {
        d = d + 1
      }
      let numbered = d >= 1 && s + d + 1 < e && (cs[s + d] == '.' || cs[s + d] == ')') && cs[s + d + 1] == ' '
      let quote = cs[s] == '>'
      if heading {
        blocks.push({ kind: 2, level: h, mark: "", first: s + h + 1, segs: md_inline(cs, s + h + 1, e) })
        open = false
      } else if bullet || numbered {
        let level = ind / 2
        let mark = if numbered {
          chars_text(cs, s, s + d) + "."
        } else {
          match level {
            0 => "•"
            1 => "◦"
            _ => "▪"
          }
        }
        let from = if numbered { s + d + 2 } else { s + 2 }
        blocks.push({ kind: 1, level, mark, first: s, segs: md_inline(cs, from, e) })
        open = true
      } else if quote {
        let from = if s + 1 < e && cs[s + 1] == ' ' { s + 2 } else { s + 1 }
        if open && blocks.length() > 0 && blocks[blocks.length() - 1].kind == 4 {
          let b = blocks[blocks.length() - 1]
          b.segs.push({ text: "\n", style: 0, src: i - 1 })
          for g in md_inline(cs, from, e) {
            b.segs.push(g)
          }
        } else {
          blocks.push({ kind: 4, level: 0, mark: "", first: from, segs: md_inline(cs, from, e) })
        }
        open = true
      } else if open && blocks.length() > 0 && blocks[blocks.length() - 1].kind != 2 {
        // (the next line of a paragraph or an item: its line kept)
        let b = blocks[blocks.length() - 1]
        b.segs.push({ text: "\n", style: 0, src: i - 1 })
        for g in md_inline(cs, s, e) {
          b.segs.push(g)
        }
      } else {
        blocks.push({ kind: 0, level: 0, mark: "", first: s, segs: md_inline(cs, s, e) })
        open = true
      }
    }
    i = e + 1
  }
  blocks
}

///|
fn chars_text(cs : Array[Char], from : Int, upto : Int) -> String {
  let sb = StringBuilder()
  for k in from..<upto {
    sb.write_char(cs[k])
  }
  sb.to_string()
}

///|
/// The stretches of cs[from, upto) in their styles: `code` and **bold** (their marks not shown), the rest plain.
fn md_inline(cs : Array[Char], from : Int, upto : Int) -> Array[MdSeg] {
  let out : Array[MdSeg] = []
  let sb = StringBuilder()
  let mut start = from
  let mut code = false
  let mut bold = false
  let flush = fn(next : Int) {
    let t = sb.to_string()
    if t != "" {
      out.push({ text: t, style: if code { 1 } else if bold { 2 } else { 0 }, src: start })
    }
    sb.reset()
    start = next
  }
  let mut k = from
  while k < upto {
    let c = cs[k]
    if c == '`' {
      flush(k + 1)
      code = !code
      k = k + 1
    } else if !code && c == '*' && k + 1 < upto && cs[k + 1] == '*' {
      flush(k + 2)
      bold = !bold
      k = k + 2
    } else {
      if sb.is_empty() {
        start = k
      }
      sb.write_char(c)
      k = k + 1
    }
  }
  flush(upto)
  out
}

///|
/// Markdown `text` as words alone (the words read, shown muted over the translation): marks gone, a list's items each
/// on a line of its own after a bullet.
fn md_plain(text : String) -> String {
  let sb = StringBuilder()
  for b in md_blocks(text) {
    if !sb.is_empty() {
      sb.write_char('\n')
    }
    if b.kind == 1 {
      for _ in 0..<b.level {
        sb.write_string("  ")
      }
      sb.write_string(b.mark + " ")
    }
    for g in b.segs {
      sb.write_string(g.text)
    }
  }
  sb.to_string()
}
