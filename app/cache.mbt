// Translations kept on this computer (%APPDATA%\WindowsBob\cache.json, the settings' `cache`): the same words asked
// again of the same service, model, endpoint and language are shown at once, not sent again. At most `most` are kept,
// the least recently used let go first. The icon's 清空翻译缓存 deletes them all. They hold the words read and their
// translations, in that file alone (README).

///|
#derive(Eq, Debug)
struct CacheItem {
  text : String
  src : String
  mut used : Int
}

///|
struct Cache {
  items : Map[String, CacheItem]
  mut clock : Int
  most : Int
}

///|
fn Cache::new(most : Int) -> Cache {
  { items: Map([]), clock: 0, most }
}

///|
/// What a translation is kept by: the service, its model and endpoint (for the services that have them), the language
/// asked for, and the words.
fn cache_key(c : Config, p : String, target : String, text : String) -> String {
  let (model, endpoint) = if is_llm(p) {
    let l = llm_of(c, p)
    (l.model, trim_slash(l.base_url))
  } else {
    ("", "")
  }
  [p, model, endpoint, target, text].join("\u{1}")
}

///|
fn Cache::get(self : Cache, key : String) -> CacheItem? {
  match self.items.get(key) {
    Some(item) => {
      self.clock = self.clock + 1
      item.used = self.clock
      Some(item)
    }
    None => None
  }
}

///|
fn Cache::put(self : Cache, key : String, text : String, src : String) -> Unit {
  self.clock = self.clock + 1
  self.items.set(key, { text, src, used: self.clock })
  while self.items.length() > self.most {
    let mut oldest = ""
    let mut at = 0x7FFFFFFF
    for k, v in self.items {
      if v.used < at {
        at = v.used
        oldest = k
      }
    }
    self.items.remove(oldest)
  }
}

///|
fn Cache::clear(self : Cache) -> Unit {
  self.items.clear()
  self.clock = 0
}

///|
/// The cache as its file has it: {"v":1,"items":[[key, translation, language, used], …]}.
fn Cache::to_text(self : Cache) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"v\":1,\"items\":[")
  let mut first = true
  for k, v in self.items {
    if !first {
      sb.write_string(",\n")
    }
    first = false
    sb.write_string("[\{jq(k)},\{jq(v.text)},\{jq(v.src)},\{v.used}]")
  }
  sb.write_string("]}\n")
  sb.to_string()
}

///|
fn Cache::read(self : Cache, text : String) -> Unit {
  guard json_of(text) is Some(Object(o)) else { return }
  guard o.get("items") is Some(Array(items)) else { return }
  for it in items {
    match it {
      Array([String(k), String(t), String(l), Number(u, ..)]) => {
        let used = u.to_int()
        self.items.set(k, { text: t, src: l, used })
        if used > self.clock {
          self.clock = used
        }
      }
      _ => ()
    }
  }
  // (a file kept longer than `most` allows, by an older run: trimmed as the next is put)
}

///|
let cache : Cache = Cache::new(300)

///|
fn cache_path() -> String {
  data_file("cache.json")
}

///|
fn cache_load() -> Unit {
  if !config.val.cache {
    return
  }
  cache.read(text_of(wb_read_file(cstr(cache_path()))))
}

///|
fn cache_save() -> Unit {
  if wb_write_file(cstr(cache_path()), @utf8.encode(cache.to_text())) != 1 {
    log("cache: not written")
  }
}

///|
fn cache_clear() -> Unit {
  cache.clear()
  wb_delete_file(cstr(cache_path())) |> ignore
}
