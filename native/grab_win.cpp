// The words selected in the program in front, read on a thread of their own as the shortcut is pressed (platform_win.c
// translate_asked), then told the app: {"do":"grabbed","id":N,"how":H,"x":X,"y":Y,"ms":T,"app":"…","cls":"…"} with
// the words (UTF-8) beside. How:
//   "uia"        UI Automation: the focused element's (or its nearest ancestor's) TextPattern selection. Nothing is
//                pressed, the clipboard is not touched (Word, Chrome's pages, Windows Terminal, Notepad, most of WinUI).
//   "clipboard"  else Ctrl+C sent to the program, the clipboard read, then what it held before put back as it was (every
//                format that is memory; the restore marked so Windows' clipboard history does not keep it twice). Put
//                back only where nothing newer was copied meanwhile. Never in a terminal (Ctrl+C there may stop what
//                runs), never while a modifier is still held. Also where UI Automation read more than a line in a
//                program whose copies carry HTML (a browser, Word: rich_app), for its shape (lists, headings, code):
//                the HTML it copied after the words, "html" saying how many of the bytes beside are it. Copied in
//                any other program but a code editor, its HTML is taken too where it puts some.
//   "password"   the focused element is a password field: nothing read.
//   "none"       nothing selected, or nothing could be read ("why" says: "elevated" when the program runs as
//                administrator, which a normal run may not read from nor send keys to).
//   "busy"       a reading was already under way.
// (not WIN32_LEAN_AND_MEAN: UI Automation's headers need COM's, which it leaves out)
#include <windows.h>
#include <ole2.h>
#include <uiautomation.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "oleaut32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "advapi32.lib")

extern "C" {
void gl_tell(const char *json, const uint8_t *bytes, size_t n);
char *gl_utf8_n(const wchar_t *w, int n, int *len);
double gl_now_ms(void);
}

// (at most this many UTF-16 units read: the app cuts what it translates far shorter, and says so)
#define GRAB_MOST 100000

struct WBuf {
  wchar_t *p;
  size_t n, cap;
};

static void wput(WBuf *b, const wchar_t *s, size_t n) {
  if (!n) return;
  if (b->n + n > GRAB_MOST) n = GRAB_MOST > b->n ? GRAB_MOST - b->n : 0;
  if (!n) return;
  if (b->n + n + 1 > b->cap) {
    size_t cap = (b->n + n + 1) * 2;
    wchar_t *p = (wchar_t *)realloc(b->p, cap * sizeof(wchar_t));
    if (!p) return;
    b->p = p;
    b->cap = cap;
  }
  memcpy(b->p + b->n, s, n * sizeof(wchar_t));
  b->n += n;
  b->p[b->n] = 0;
}

static int has_words(const WBuf *b) {
  for (size_t i = 0; i < b->n; i++)
    if (!iswspace(b->p[i])) return 1;
  return 0;
}

// ---- UI Automation ----

// The selection of a text control inside window `fg` (its first few with a TextPattern, as found): where the focus
// is on none, as in Windows Terminal, whose focused element is the window's and its text control one inside it.
static int uia_inside(IUIAutomation *uia, HWND fg, WBuf *out) {
  IUIAutomationElement *root = NULL;
  if (!fg || FAILED(uia->ElementFromHandle(fg, &root)) || !root) return 0;
  VARIANT yes;
  VariantInit(&yes);
  yes.vt = VT_BOOL;
  yes.boolVal = VARIANT_TRUE;
  IUIAutomationCondition *cond = NULL;
  IUIAutomationElementArray *found = NULL;
  int any = 0;
  if (SUCCEEDED(uia->CreatePropertyCondition(UIA_IsTextPatternAvailablePropertyId, yes, &cond)) && cond &&
      SUCCEEDED(root->FindAll(TreeScope_Descendants, cond, &found)) && found) {
    int n = 0;
    found->get_Length(&n);
    for (int i = 0; i < n && i < 8 && !has_words(out); i++) {
      IUIAutomationElement *el = NULL;
      if (FAILED(found->GetElement(i, &el)) || !el) continue;
      IUIAutomationTextPattern *tp = NULL;
      if (SUCCEEDED(el->GetCurrentPatternAs(UIA_TextPatternId, __uuidof(IUIAutomationTextPattern), (void **)&tp)) && tp) {
        any = 1;
        IUIAutomationTextRangeArray *ranges = NULL;
        if (SUCCEEDED(tp->GetSelection(&ranges)) && ranges) {
          int rn = 0;
          ranges->get_Length(&rn);
          for (int k = 0; k < rn && out->n < GRAB_MOST; k++) {
            IUIAutomationTextRange *r = NULL;
            if (SUCCEEDED(ranges->GetElement(k, &r)) && r) {
              BSTR t = NULL;
              if (SUCCEEDED(r->GetText((int)(GRAB_MOST - out->n), &t)) && t) {
                UINT tl = SysStringLen(t);
                if (out->n && tl) wput(out, L"\n", 1);
                wput(out, t, tl);
                SysFreeString(t);
              }
              r->Release();
            }
          }
          ranges->Release();
        }
        tp->Release();
      }
      el->Release();
    }
    found->Release();
  }
  if (cond) cond->Release();
  root->Release();
  return any;
}

// 1: a TextPattern found (its selection in `out`, maybe nothing), 0: none, -1: a password field. `inside`: where none
// is found from the focus up, the text controls inside window `fg` are looked through (terminals).
static int uia_read(WBuf *out, HWND fg, int inside) {
  IUIAutomation *uia = NULL;
  HRESULT hr = CoCreateInstance(__uuidof(CUIAutomation8), NULL, CLSCTX_INPROC_SERVER, __uuidof(IUIAutomation), (void **)&uia);
  if (FAILED(hr) || !uia) hr = CoCreateInstance(__uuidof(CUIAutomation), NULL, CLSCTX_INPROC_SERVER, __uuidof(IUIAutomation), (void **)&uia);
  if (FAILED(hr) || !uia) return 0;
  // (a program that does not answer is given up on quickly, not waited for)
  IUIAutomation2 *u2 = NULL;
  if (SUCCEEDED(uia->QueryInterface(__uuidof(IUIAutomation2), (void **)&u2)) && u2) {
    u2->put_ConnectionTimeout(1500);
    u2->put_TransactionTimeout(1200);
    u2->Release();
  }
  int found = 0;
  IUIAutomationElement *el = NULL;
  if (SUCCEEDED(uia->GetFocusedElement(&el)) && el) {
    VARIANT v;
    VariantInit(&v);
    if (SUCCEEDED(el->GetCurrentPropertyValue(UIA_IsPasswordPropertyId, &v)) && v.vt == VT_BOOL && v.boolVal == VARIANT_TRUE)
      found = -1;
    VariantClear(&v);
    IUIAutomationTreeWalker *walker = NULL;
    uia->get_ControlViewWalker(&walker);
    for (int depth = 0; found == 0 && el && depth < 6; depth++) {
      IUIAutomationTextPattern *tp = NULL;
      if (SUCCEEDED(el->GetCurrentPatternAs(UIA_TextPatternId, __uuidof(IUIAutomationTextPattern), (void **)&tp)) && tp) {
        found = 1;
        IUIAutomationTextRangeArray *ranges = NULL;
        if (SUCCEEDED(tp->GetSelection(&ranges)) && ranges) {
          int n = 0;
          ranges->get_Length(&n);
          for (int i = 0; i < n && out->n < GRAB_MOST; i++) {
            IUIAutomationTextRange *r = NULL;
            if (SUCCEEDED(ranges->GetElement(i, &r)) && r) {
              BSTR s = NULL;
              if (SUCCEEDED(r->GetText((int)(GRAB_MOST - out->n), &s)) && s) {
                UINT sl = SysStringLen(s);
                if (out->n && sl) wput(out, L"\n", 1);
                wput(out, s, sl);
                SysFreeString(s);
              }
              r->Release();
            }
          }
          ranges->Release();
        }
        tp->Release();
        break;
      }
      if (!walker) break;
      IUIAutomationElement *parent = NULL;
      walker->GetParentElement(el, &parent);
      el->Release();
      el = parent;
    }
    if (walker) walker->Release();
    if (el) el->Release();
  }
  if (found == 0 && inside) found = uia_inside(uia, fg, out);
  uia->Release();
  return found;
}

// ---- the clipboard, borrowed and given back ----

struct Saved {
  UINT fmt;
  HGLOBAL h;
};
#define SAVED_MOST 64

static int open_clip(HWND h) {
  for (int i = 0; i < 50; i++) {
    if (OpenClipboard(h)) return 1;
    Sleep(10);
  }
  return 0;
}

// (formats whose data is not memory, or not the system's to copy: left out; CF_DIB stands for CF_BITMAP)
static int not_memory(UINT f) {
  return f == CF_BITMAP || f == CF_METAFILEPICT || f == CF_PALETTE || f == CF_ENHMETAFILE || f == CF_OWNERDISPLAY ||
         f == CF_DSPBITMAP || f == CF_DSPMETAFILEPICT || f == CF_DSPENHMETAFILE ||
         (f >= CF_PRIVATEFIRST && f <= CF_PRIVATELAST) || (f >= CF_GDIOBJFIRST && f <= CF_GDIOBJLAST);
}

static void saved_free(Saved *s, int n) {
  for (int i = 0; i < n; i++)
    if (s[i].h) GlobalFree(s[i].h);
}

// (the most kept to give back: a 4K screenshot is ~33 MB a bitmap)
#define SAVED_BYTES_MOST (256u * 1024u * 1024u)

// What the clipboard holds now, copied: how many formats; -1 it could not be opened, -2 it holds too much to keep.
// Of the formats the system makes from one another (CF_DIB and CF_DIBV5; CF_UNICODETEXT, CF_TEXT and CF_OEMTEXT) only
// the first listed, the one the program put, is kept: the others are made from it again as it is put back.
static int clip_save(HWND h, Saved *out) {
  if (!open_clip(h)) return -1;
  int n = 0;
  SIZE_T total = 0;
  int ok = 1;
  int had_dib = 0, had_text = 0;
  for (UINT f = EnumClipboardFormats(0); f && n < SAVED_MOST; f = EnumClipboardFormats(f)) {
    if (not_memory(f)) continue;
    if (f == CF_DIB || f == CF_DIBV5) {
      if (had_dib) continue;
      had_dib = 1;
    }
    if (f == CF_UNICODETEXT || f == CF_TEXT || f == CF_OEMTEXT) {
      if (had_text) continue;
      had_text = 1;
    }
    HANDLE d = GetClipboardData(f);
    if (!d) continue;
    SIZE_T sz = GlobalSize(d);
    if (!sz) continue;
    total += sz;
    if (total > SAVED_BYTES_MOST) {
      ok = 0;
      break;
    }
    void *src = GlobalLock(d);
    if (!src) continue;
    HGLOBAL copy = GlobalAlloc(GMEM_MOVEABLE, sz);
    void *dst = copy ? GlobalLock(copy) : NULL;
    if (dst) {
      memcpy(dst, src, sz);
      GlobalUnlock(copy);
      out[n].fmt = f;
      out[n].h = copy;
      n++;
    } else if (copy) {
      GlobalFree(copy);
    }
    GlobalUnlock(d);
  }
  CloseClipboard();
  if (!ok) {
    saved_free(out, n);
    return -2;
  }
  return n;
}

// What was saved put back (its memory the clipboard's then), marked to stay out of the clipboard's history.
static void clip_restore(HWND h, Saved *s, int n) {
  if (!open_clip(h)) {
    saved_free(s, n);
    return;
  }
  EmptyClipboard();
  for (int i = 0; i < n; i++)
    if (!SetClipboardData(s[i].fmt, s[i].h)) GlobalFree(s[i].h);
  UINT ex = RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing");
  HGLOBAL mark = ex ? GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, 4) : NULL;
  if (mark && !SetClipboardData(ex, mark)) GlobalFree(mark);
  CloseClipboard();
}

static int modifiers_down(void) {
  return ((GetAsyncKeyState(VK_CONTROL) | GetAsyncKeyState(VK_MENU) | GetAsyncKeyState(VK_SHIFT) |
           GetAsyncKeyState(VK_LWIN) | GetAsyncKeyState(VK_RWIN)) & 0x8000) != 0;
}

static void key(INPUT *in, WORD vk, DWORD up) {
  memset(in, 0, sizeof *in);
  in->type = INPUT_KEYBOARD;
  in->ki.wVk = vk;
  in->ki.wScan = (WORD)MapVirtualKeyW(vk, MAPVK_VK_TO_VSC);
  in->ki.dwFlags = up;
}

// Ctrl+C sent to `fg`, the words it copied read (and, where `html` is given, what it copied as HTML: the clipboard's
// "HTML Format", UTF-8, malloc'd, its length in `hlen`), the clipboard given back: 1 read, 0 nothing copied, -1 not
// tried (`why` says).
static int grab_id;

static int clip_read(HWND fg, WBuf *out, const char **why, char **html = NULL, int *hlen = NULL) {
  for (int i = 0; i < 100 && modifiers_down(); i++) Sleep(10);
  if (modifiers_down()) {
    *why = "keys-held";
    return -1;
  }
  if (GetForegroundWindow() != fg) {
    *why = "focus-moved";
    return -1;
  }
  HWND own = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, GetModuleHandleW(NULL), NULL);
  Saved saved[SAVED_MOST];
  int n = clip_save(own, saved);
  if (n < 0) {
    if (own) DestroyWindow(own);
    *why = n == -2 ? "clipboard-too-big" : "clipboard-busy";
    return -1;
  }
  DWORD seq0 = GetClipboardSequenceNumber();
  INPUT in[4];
  key(&in[0], VK_CONTROL, 0);
  key(&in[1], 'C', 0);
  key(&in[2], 'C', KEYEVENTF_KEYUP);
  key(&in[3], VK_CONTROL, KEYEVENTF_KEYUP);
  SendInput(4, in, sizeof(INPUT));
  int changed = 0;
  for (int i = 0; i < 80; i++) {
    Sleep(10);
    if (GetClipboardSequenceNumber() != seq0) {
      changed = 1;
      break;
    }
    // (most programs copy within 100 ms: past 250 the app may show what it last showed, while this waits on)
    if (i == 25) {
      char slow[64];
      snprintf(slow, sizeof slow, "{\"do\":\"grab-slow\",\"id\":%d}", grab_id);
      gl_tell(slow, NULL, 0);
    }
  }
  if (!changed) {
    // (nothing copied: the clipboard is as it was, nothing to give back)
    saved_free(saved, n);
    if (own) DestroyWindow(own);
    *why = "nothing-copied";
    return 0;
  }
  // (the program may still be putting its other formats: what it holds read once it lets go of it)
  Sleep(40);
  int got = 0;
  if (open_clip(own)) {
    HANDLE d = GetClipboardData(CF_UNICODETEXT);
    const wchar_t *w = d ? (const wchar_t *)GlobalLock(d) : NULL;
    if (w) {
      size_t most = GlobalSize(d) / sizeof(wchar_t);
      size_t len = 0;
      while (len < most && w[len]) len++;
      wput(out, w, len);
      GlobalUnlock(d);
      got = 1;
    }
    if (got && html) {
      static UINT cf_html;
      if (!cf_html) cf_html = RegisterClipboardFormatW(L"HTML Format");
      HANDLE hd = cf_html ? GetClipboardData(cf_html) : NULL;
      const char *h = hd ? (const char *)GlobalLock(hd) : NULL;
      if (h) {
        size_t most = GlobalSize(hd);
        size_t len = 0;
        while (len < most && h[len]) len++;
        if (len > 0 && len < 64u * 1024 * 1024) {
          *html = (char *)malloc(len);
          if (*html) {
            memcpy(*html, h, len);
            *hlen = (int)len;
          }
        }
        GlobalUnlock(hd);
      }
    }
    CloseClipboard();
  }
  DWORD seq_read = GetClipboardSequenceNumber();
  // (given back only where nothing newer came meanwhile: a copy of the person's own is never undone)
  Sleep(20);
  if (GetClipboardSequenceNumber() == seq_read) clip_restore(own, saved, n);
  else saved_free(saved, n);
  if (own) DestroyWindow(own);
  if (!got) *why = "no-text";
  return got;
}

// ---- what is in front ----

static int is_terminal(const wchar_t *cls) {
  static const wchar_t *terms[] = {L"CASCADIA_HOSTING_WINDOW_CLASS", L"ConsoleWindowClass", L"PseudoConsoleWindow",
                                   L"mintty", L"VirtualConsoleClass", L"PuTTY", L"KiTTY", L"org.wezfurlong.wezterm",
                                   L"Alacritty", NULL};
  for (int i = 0; terms[i]; i++)
    if (!wcscmp(cls, terms[i])) return 1;
  return 0;
}

// Whether program `exe` (its file's name) copies what is selected as HTML too, its shape kept: browsers, Word.
static int rich_app(const wchar_t *exe) {
  static const wchar_t *apps[] = {L"chrome.exe", L"msedge.exe", L"firefox.exe", L"brave.exe", L"arc.exe",
                                  L"opera.exe", L"vivaldi.exe", L"winword.exe", L"outlook.exe", L"onenote.exe", NULL};
  for (int i = 0; apps[i]; i++)
    if (!_wcsicmp(exe, apps[i])) return 1;
  return 0;
}

// Whether program `exe` is a code editor: what it copies as HTML is its code coloured (a monospaced block of spans),
// not a shape of words; its words are taken alone.
static int code_editor(const wchar_t *exe) {
  static const wchar_t *apps[] = {L"code.exe", L"code - insiders.exe", L"cursor.exe", L"windsurf.exe", L"zed.exe",
                                  L"devenv.exe", L"idea64.exe", L"pycharm64.exe", L"webstorm64.exe", L"rider64.exe",
                                  L"clion64.exe", L"goland64.exe", L"sublime_text.exe", L"notepad++.exe", NULL};
  for (int i = 0; apps[i]; i++)
    if (!_wcsicmp(exe, apps[i])) return 1;
  return 0;
}

// Whether the words read hold more than one line (their ends' blanks not counted): a shape worth keeping.
static int many_lines(const WBuf *b) {
  size_t s = 0, e = b->n;
  while (s < e && iswspace(b->p[s])) s++;
  while (e > s && iswspace(b->p[e - 1])) e--;
  for (size_t i = s; i < e; i++)
    if (b->p[i] == L'\n' || b->p[i] == L'\r') return 1;
  return 0;
}

// Whether `pid` runs as administrator while this run does not (its token cannot be opened from here).
static int elevated(DWORD pid) {
  HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!p) return 0;
  HANDLE t = NULL;
  int e = 0;
  if (OpenProcessToken(p, TOKEN_QUERY, &t)) {
    TOKEN_ELEVATION te;
    DWORD sz = 0;
    if (GetTokenInformation(t, TokenElevation, &te, sizeof te, &sz)) e = te.TokenIsElevated ? 1 : 0;
    CloseHandle(t);
    // (both elevated: reading works, nothing to say)
    HANDLE mine = NULL;
    if (e && OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mine)) {
      if (GetTokenInformation(mine, TokenElevation, &te, sizeof te, &sz) && te.TokenIsElevated) e = 0;
      CloseHandle(mine);
    }
  } else if (GetLastError() == ERROR_ACCESS_DENIED) {
    e = 1;
  }
  CloseHandle(p);
  return e;
}

// `s` (UTF-16) into `out` as a JSON string's insides, ASCII kept, the rest as \u escapes.
static void json_put(char *out, size_t cap, const wchar_t *s) {
  size_t n = 0;
  for (; *s && n + 8 < cap; s++) {
    wchar_t c = *s;
    if (c == L'"' || c == L'\\') {
      out[n++] = '\\';
      out[n++] = (char)c;
    } else if (c >= 0x20 && c < 0x7f) {
      out[n++] = (char)c;
    } else {
      n += (size_t)snprintf(out + n, cap - n, "\\u%04x", (unsigned)c);
    }
  }
  out[n] = 0;
}

struct Grab {
  int id, x, y;
  HWND fg;
};

static volatile LONG grab_busy;

static DWORD WINAPI grab_main(void *arg) {
  Grab g = *(Grab *)arg;
  free(arg);
  grab_id = g.id;
  double t0 = gl_now_ms();
  CoInitializeEx(NULL, COINIT_MULTITHREADED);
  wchar_t cls[128] = {0}, exe[MAX_PATH] = {0};
  DWORD pid = 0;
  if (g.fg) {
    GetClassNameW(g.fg, cls, 128);
    GetWindowThreadProcessId(g.fg, &pid);
    HANDLE p = pid ? OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid) : NULL;
    if (p) {
      DWORD n = MAX_PATH;
      QueryFullProcessImageNameW(p, 0, exe, &n);
      CloseHandle(p);
    }
  }
  const wchar_t *base = wcsrchr(exe, L'\\');
  base = base ? base + 1 : exe;
  WBuf text = {NULL, 0, 0};
  const char *how = "none";
  const char *why = "";
  char *html = NULL;
  int hlen = 0;
  int rich = rich_app(base);
  // (copied in any other program but a code editor: its HTML taken where it puts some, a page of ours as a browser's)
  int html_too = !code_editor(base);
  int u = uia_read(&text, g.fg, is_terminal(cls));
  if (u < 0) {
    how = "password";
    text.n = 0;
  } else if (has_words(&text)) {
    how = "uia";
    // (more than a line in a browser or Word: copied too, for its shape; the words read kept where that fails)
    if (rich && many_lines(&text)) {
      WBuf copied = {NULL, 0, 0};
      const char *no = "";
      if (clip_read(g.fg, &copied, &no, &html, &hlen) > 0 && has_words(&copied)) {
        free(text.p);
        text = copied;
        how = "clipboard";
      } else {
        free(copied.p);
        free(html);
        html = NULL;
        hlen = 0;
      }
    }
  } else if (is_terminal(cls)) {
    text.n = 0;
    why = u ? "nothing-selected" : "terminal-without-uia";
  } else {
    text.n = 0;
    if (clip_read(g.fg, &text, &why, html_too ? &html : NULL, html_too ? &hlen : NULL) > 0 && has_words(&text)) how = "clipboard";
  }
  if (strcmp(how, "clipboard")) {
    free(html);
    html = NULL;
    hlen = 0;
  }
  if (!strcmp(how, "none") && pid && elevated(pid)) why = "elevated";
  CoUninitialize();
  int len = 0;
  char *u8 = text.n && strcmp(how, "password") ? gl_utf8_n(text.p, (int)text.n, &len) : NULL;
  // (what was copied as HTML after the words, where there is some)
  if (u8 && html && hlen > 0) {
    char *both = (char *)realloc(u8, (size_t)len + (size_t)hlen);
    if (both) {
      memcpy(both + len, html, (size_t)hlen);
      u8 = both;
    } else {
      hlen = 0;
    }
  } else {
    hlen = 0;
  }
  char app[200], cl[200], json[700];
  json_put(app, sizeof app, base);
  json_put(cl, sizeof cl, cls);
  snprintf(json, sizeof json,
           "{\"do\":\"grabbed\",\"id\":%d,\"how\":\"%s\",\"why\":\"%s\",\"x\":%d,\"y\":%d,\"ms\":%d,\"uia\":%d,\"html\":%d,\"app\":\"%s\",\"cls\":\"%s\"}",
           g.id, how, why, g.x, g.y, (int)(gl_now_ms() - t0), u, hlen, app, cl);
  gl_tell(json, (const uint8_t *)u8, u8 ? (size_t)len + (size_t)hlen : 0);
  free(u8);
  free(html);
  free(text.p);
  InterlockedExchange(&grab_busy, 0);
  return 0;
}

// The reading begun for shortcut press `id` (the pointer at x, y then): 0 where one is under way already.
extern "C" int gl_grab_begin(int id, int x, int y) {
  if (InterlockedCompareExchange(&grab_busy, 1, 0) != 0) return 0;
  Grab *g = (Grab *)malloc(sizeof(Grab));
  if (!g) {
    InterlockedExchange(&grab_busy, 0);
    return 0;
  }
  g->id = id;
  g->x = x;
  g->y = y;
  g->fg = GetForegroundWindow();
  HANDLE t = CreateThread(NULL, 0, grab_main, g, 0, NULL);
  if (!t) {
    free(g);
    InterlockedExchange(&grab_busy, 0);
    return 0;
  }
  CloseHandle(t);
  return 1;
}
