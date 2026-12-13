// Glance's Windows side (platform.mbt says what each call is), PinShot's way (its app/platform_win.c): what is the
// system's and nothing of the UI. The one run per person, the notification area's icon and its menu, the global
// shortcut, the popup (mbui's window 0: no frame, not on the taskbar, over the others, never taking the keyboard), the
// hooks that close it (Escape, a click outside it), the settings' files, the log, starting with Windows.
//
// What happens outside the frames (the shortcut, the icon's menu, the popup dismissed, a selection read, an HTTP answer)
// is told the app on its channel "gl" (mb_post: @ui.on_message_said) as JSON, with bytes beside where there are some.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <windowsx.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shellscalingapi.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "comctl32.lib")
#pragma comment(lib, "shcore.lib")

// (mbui's Windows host, linked in the same program)
extern void mb_post(const char *channel, const char *json, size_t len, const uint8_t *bytes, size_t blen);
extern void *mb_app_hwnd_of(int wid);

// (grab_win.cpp: the selection read on a thread of its own)
int gl_grab_begin(int id, int x, int y);

// ---- small things (also grab_win.cpp's and http_win.c's) ----

void gl_tell(const char *json, const uint8_t *bytes, size_t n) { mb_post("gl", json, strlen(json), bytes, n); }

static moonbit_bytes_t gl_bytes(const void *p, size_t n) {
  moonbit_bytes_t b = moonbit_make_bytes((int32_t)n, 0);
  if (n > 0 && p) memcpy(b, p, n);
  return b;
}

static moonbit_bytes_t gl_text(const char *s) { return gl_bytes(s, strlen(s)); }

// UTF-8 (`n` bytes, or up to a NUL where n < 0) as UTF-16, malloc'd.
wchar_t *gl_wide_n(const char *utf8, int n) {
  int w = MultiByteToWideChar(CP_UTF8, 0, utf8, n, NULL, 0);
  wchar_t *out = (wchar_t *)malloc(sizeof(wchar_t) * (size_t)(w + 1));
  if (!out) return NULL;
  if (w > 0) MultiByteToWideChar(CP_UTF8, 0, utf8, n, out, w);
  out[w > 0 ? w : 0] = 0;
  return out;
}

// A MoonBit Bytes (UTF-8, a NUL at its end or not) as UTF-16, malloc'd.
static wchar_t *gl_wide_of(moonbit_bytes_t b) {
  int n = (int)Moonbit_array_length(b);
  while (n > 0 && b[n - 1] == 0) n--;
  return gl_wide_n((const char *)b, n);
}

// UTF-16 as UTF-8, malloc'd (its length in *len).
char *gl_utf8_n(const wchar_t *w, int n, int *len) {
  int u = WideCharToMultiByte(CP_UTF8, 0, w, n, NULL, 0, NULL, NULL);
  char *out = (char *)malloc((size_t)u + 1);
  if (!out) return NULL;
  if (u > 0) WideCharToMultiByte(CP_UTF8, 0, w, n, out, u, NULL, NULL);
  if (n < 0 && u > 0) u--;  // (the NUL counted)
  out[u > 0 ? u : 0] = 0;
  if (len) *len = u > 0 ? u : 0;
  return out;
}

static moonbit_bytes_t gl_utf8_bytes(const wchar_t *w) {
  int n = 0;
  char *u = gl_utf8_n(w, -1, &n);
  moonbit_bytes_t b = gl_bytes(u, u ? (size_t)n : 0);
  free(u);
  return b;
}

double gl_now_ms(void) {
  static LARGE_INTEGER f;
  LARGE_INTEGER t;
  if (!f.QuadPart) QueryPerformanceFrequency(&f);
  QueryPerformanceCounter(&t);
  return (double)t.QuadPart * 1000.0 / (double)f.QuadPart;
}

// ---- one run, the icon, the shortcut ----

#define GL_CLASS gl_class()

// A test run (GLANCE_TEST_ID, with GLANCE_DATA_DIR): beside the person's own Glance, by a name of its own; no icon, no
// shortcut, the Run key left alone.
static const wchar_t *test_id(void) {
  static wchar_t id[40];
  static int read;
  if (!read) {
    read = 1;
    DWORD n = GetEnvironmentVariableW(L"GLANCE_TEST_ID", id, 40);
    if (n == 0 || n >= 40) id[0] = 0;
  }
  return id;
}

// A test run's windows kept off the screens (GLANCE_TEST_OFFSCREEN): drawn, photographed with PrintWindow, never seen.
static int test_offscreen(void) {
  static int v = -1;
  if (v < 0) {
    wchar_t b[8];
    v = *test_id() && GetEnvironmentVariableW(L"GLANCE_TEST_OFFSCREEN", b, 8) > 0 ? 1 : 0;
  }
  return v;
}

static const wchar_t *gl_class(void) {
  static wchar_t c[64];
  if (!c[0]) _snwprintf(c, 63, *test_id() ? L"Glance.Tray.%ls" : L"Glance.Tray", test_id());
  return c;
}
#define WM_GL_TRAY (WM_APP + 60)
#define WM_GL_AGAIN (WM_APP + 61)
#define WM_GL_DISMISS (WM_APP + 62)
#define WM_GL_HIDE (WM_APP + 63)
#define GL_HIDE_TIMER 22  // (the popup hidden here where the app's going did not hide it in time)
#define GL_GROW_TIMER 23  // (the popup's window on its way to the size its card grew to: grow_step)
#define GL_HOTKEY_ID 1
#define GL_TEXT_COPY 0x424F4254  // WM_COPYDATA's mark: text to translate, from `glance.exe --text`

static HWND tray_hwnd;
static NOTIFYICONDATAW tray;
static int tray_on;
static UINT taskbar_created;
static HANDLE one_run;
static int hotkey_on;
static int grab_seq;

static HICON own_icon(int size) {
  HICON i = (HICON)LoadImageW(GetModuleHandleW(NULL), MAKEINTRESOURCEW(1), IMAGE_ICON, size, size, LR_DEFAULTCOLOR);
  return i ? i : LoadIcon(NULL, IDI_APPLICATION);
}

static wchar_t tray_tip[128] = L"Glance";

static void tray_put(void) {
  if (*test_id()) return;
  if (tray.hIcon) DestroyIcon(tray.hIcon);
  memset(&tray, 0, sizeof tray);
  tray.cbSize = sizeof tray;
  tray.hWnd = tray_hwnd;
  tray.uID = 1;
  tray.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  tray.uCallbackMessage = WM_GL_TRAY;
  tray.hIcon = own_icon(GetSystemMetricsForDpi(SM_CXSMICON, GetDpiForWindow(tray_hwnd)));
  lstrcpynW(tray.szTip, tray_tip, 128);
  if (Shell_NotifyIconW(NIM_ADD, &tray)) {
    tray.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &tray);
    tray_on = 1;
  }
}

static void tray_gone(void) {
  if (tray_hwnd && tray_on) Shell_NotifyIconW(NIM_DELETE, &tray);
  tray_on = 0;
  if (tray.hIcon) {
    DestroyIcon(tray.hIcon);
    tray.hIcon = NULL;
  }
}

// The icon's tooltip (UTF-8).
void gl_tray_tip(moonbit_bytes_t text) {
  wchar_t *w = gl_wide_of(text);
  if (!w) return;
  lstrcpynW(tray_tip, w, 128);
  free(w);
  if (!tray_on) return;
  tray.uFlags = NIF_TIP | NIF_SHOWTIP;
  lstrcpynW(tray.szTip, tray_tip, 128);
  Shell_NotifyIconW(NIM_MODIFY, &tray);
}

// The icon's menu: "key\twords\tflags" lines (flags: c checked, g greyed, d the default, bold), "-" a separator.
#define MENU_MOST 24
static wchar_t *menu_words[MENU_MOST];
static char menu_keys[MENU_MOST][32];
static char menu_flags[MENU_MOST][8];
static int menu_n;

void gl_set_menu(moonbit_bytes_t lines) {
  for (int i = 0; i < menu_n; i++) free(menu_words[i]);
  menu_n = 0;
  int n = (int)Moonbit_array_length(lines);
  const char *s = (const char *)lines;
  int at = 0;
  while (at < n && menu_n < MENU_MOST) {
    int end = at;
    while (end < n && s[end] != '\n') end++;
    int t1 = at;
    while (t1 < end && s[t1] != '\t') t1++;
    int t2 = t1 < end ? t1 + 1 : end;
    while (t2 < end && s[t2] != '\t') t2++;
    int kl = t1 - at < 31 ? t1 - at : 31;
    memcpy(menu_keys[menu_n], s + at, (size_t)kl);
    menu_keys[menu_n][kl] = 0;
    menu_words[menu_n] = t1 < end ? gl_wide_n(s + t1 + 1, t2 - t1 - 1) : gl_wide_n("", 0);
    int fl = t2 < end ? end - t2 - 1 : 0;
    if (fl > 7) fl = 7;
    if (fl > 0) memcpy(menu_flags[menu_n], s + t2 + 1, (size_t)fl);
    menu_flags[menu_n][fl > 0 ? fl : 0] = 0;
    menu_n++;
    at = end + 1;
  }
}

static void tray_menu(int x, int y) {
  HMENU m = CreatePopupMenu();
  for (int i = 0; i < menu_n; i++) {
    if (!strcmp(menu_keys[i], "-")) {
      AppendMenuW(m, MF_SEPARATOR, 0, NULL);
      continue;
    }
    UINT f = MF_STRING;
    if (strchr(menu_flags[i], 'c')) f |= MF_CHECKED;
    if (strchr(menu_flags[i], 'g')) f |= MF_GRAYED;
    AppendMenuW(m, f, (UINT_PTR)(i + 1), menu_words[i]);
    if (strchr(menu_flags[i], 'd')) SetMenuDefaultItem(m, (UINT)(i + 1), FALSE);
  }
  SetForegroundWindow(tray_hwnd);
  int chose = (int)TrackPopupMenuEx(m, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, x, y, tray_hwnd, NULL);
  PostMessageW(tray_hwnd, WM_NULL, 0, 0);
  DestroyMenu(m);
  if (chose > 0 && chose <= menu_n) {
    char json[96];
    snprintf(json, sizeof json, "{\"do\":\"menu\",\"item\":\"%s\"}", menu_keys[chose - 1]);
    gl_tell(json, NULL, 0);
  }
}

// ---- the hooks that close the popup ----
//
// From the shortcut until the popup is gone (gl_session_end), Escape pressed anywhere or a press of a mouse button
// outside the popup closes it. Watched by low-level hooks on a thread of their own (a hook on mbui's thread would wait
// on its frames and be dropped by Windows past its timeout), never swallowed: the key and the click go on to where they
// were going.

// Whether the popup is up (placed, not hidden since): not IsWindowVisible's, as mbui shows window 0 itself as it starts
// (cloaked, held for its first frame), after the app has hidden it.
static int popup_up;

static HANDLE hook_thread;
static DWORD hook_thread_id;
static volatile LONG session_on;

// The popup: a window of mbui's beside the first (made see-through by mb_app_next_clear, gl_popup_own), the first kept
// hidden; its card drawn by the app with a margin round it for its shadow (popup_inset, pixels: left, top, right,
// bottom), which is not the card.
static int popup_wid;
static int popup_inset[4];
static int popup_leaving;  // closed, its going under way (the app hides it at its end): placed again, it comes in anew
static int popup_dragged;  // moved by hand since it was shown: placed again (grown), it stays where it was put
static HWND popup_hwnd(void) { return popup_wid > 0 ? (HWND)mb_app_hwnd_of(popup_wid) : NULL; }

// Whether the screen's point `pt` is on the card (not its shadow's margin).
static int on_card(POINT pt) {
  HWND p = popup_hwnd();
  RECT r;
  if (!p || !popup_up || !GetWindowRect(p, &r)) return 0;
  r.left += popup_inset[0];
  r.top += popup_inset[1];
  r.right -= popup_inset[2];
  r.bottom -= popup_inset[3];
  return PtInRect(&r, pt);
}

static LRESULT CALLBACK mouse_ll(int code, WPARAM wp, LPARAM lp) {
  if (code == HC_ACTION && session_on &&
      (wp == WM_LBUTTONDOWN || wp == WM_RBUTTONDOWN || wp == WM_MBUTTONDOWN || wp == WM_XBUTTONDOWN)) {
    const MSLLHOOKSTRUCT *m = (const MSLLHOOKSTRUCT *)lp;
    if (!on_card(m->pt)) PostMessageW(tray_hwnd, WM_GL_DISMISS, 0, 0);
  }
  return CallNextHookEx(NULL, code, wp, lp);
}

static LRESULT CALLBACK key_ll(int code, WPARAM wp, LPARAM lp) {
  if (code == HC_ACTION && session_on && (wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN)) {
    const KBDLLHOOKSTRUCT *k = (const KBDLLHOOKSTRUCT *)lp;
    if (k->vkCode == VK_ESCAPE) PostMessageW(tray_hwnd, WM_GL_DISMISS, 1, 0);
  }
  return CallNextHookEx(NULL, code, wp, lp);
}

static DWORD WINAPI hook_main(void *arg) {
  // (its message queue made before it says it is ready: a WM_QUIT posted from then on is never lost)
  MSG first;
  PeekMessageW(&first, NULL, WM_USER, WM_USER, PM_NOREMOVE);
  SetEvent((HANDLE)arg);
  HHOOK mh = SetWindowsHookExW(WH_MOUSE_LL, mouse_ll, GetModuleHandleW(NULL), 0);
  HHOOK kh = SetWindowsHookExW(WH_KEYBOARD_LL, key_ll, GetModuleHandleW(NULL), 0);
  MSG m;
  while (GetMessageW(&m, NULL, 0, 0) > 0) {
    TranslateMessage(&m);
    DispatchMessageW(&m);
  }
  if (mh) UnhookWindowsHookEx(mh);
  if (kh) UnhookWindowsHookEx(kh);
  return 0;
}

static void hooks_on(void) {
  InterlockedExchange(&session_on, 1);
  if (hook_thread) return;
  HANDLE ready = CreateEventW(NULL, TRUE, FALSE, NULL);
  hook_thread = CreateThread(NULL, 0, hook_main, ready, 0, &hook_thread_id);
  if (hook_thread && ready) WaitForSingleObject(ready, 1000);
  if (ready) CloseHandle(ready);
}

static void hooks_off(void) {
  InterlockedExchange(&session_on, 0);
  if (!hook_thread) return;
  PostThreadMessageW(hook_thread_id, WM_QUIT, 0, 0);
  WaitForSingleObject(hook_thread, 500);
  CloseHandle(hook_thread);
  hook_thread = NULL;
  hook_thread_id = 0;
}

// ---- the popup shown and hidden ----
//
// How it comes in and goes is the app's (its card's alpha and place, mbui's motion): here it is only shown, the app told
// {"do":"shown"} (its coming in begins then), and hidden once the app is through with its going.

// The popup's window grown (or shrunk) to its card's new size over GROW_MS, eased out, rather than at once: a line typed
// out more, the card a line taller, its window following smoothly. What the card draws is laid out at its new size
// from the first (top down, so the window's foot uncovers it as it comes); its window's steps are ours, on a timer of
// the icon's window (the app's thread), each a SetWindowPos that never activates it.
#define GROW_MS 150.0
static int grow_on;
static RECT grow_from, grow_to;
static LARGE_INTEGER grow_t0, grow_freq;

static void grow_put(const RECT *r) {
  HWND hw = popup_hwnd();
  if (hw) SetWindowPos(hw, NULL, r->left, r->top, r->right - r->left, r->bottom - r->top, SWP_NOACTIVATE | SWP_NOZORDER);
}

// Its way given up: at its end (`at_end`: the window put where it was going), or where it is.
static void grow_stop(int at_end) {
  if (!grow_on) return;
  grow_on = 0;
  if (tray_hwnd) KillTimer(tray_hwnd, GL_GROW_TIMER);
  if (at_end) grow_put(&grow_to);
}

static void grow_step(void) {
  if (!grow_on) return;
  LARGE_INTEGER now;
  QueryPerformanceCounter(&now);
  double k = (double)(now.QuadPart - grow_t0.QuadPart) * 1000.0 / (double)grow_freq.QuadPart / GROW_MS;
  if (k >= 1.0) {
    grow_stop(1);
    return;
  }
  double e = 1.0 - (1.0 - k) * (1.0 - k) * (1.0 - k);
  RECT r;
  r.left = grow_from.left + (LONG)((grow_to.left - grow_from.left) * e + (grow_to.left >= grow_from.left ? 0.5 : -0.5));
  r.top = grow_from.top + (LONG)((grow_to.top - grow_from.top) * e + (grow_to.top >= grow_from.top ? 0.5 : -0.5));
  r.right = grow_from.right + (LONG)((grow_to.right - grow_from.right) * e + (grow_to.right >= grow_from.right ? 0.5 : -0.5));
  r.bottom = grow_from.bottom + (LONG)((grow_to.bottom - grow_from.bottom) * e + (grow_to.bottom >= grow_from.bottom ? 0.5 : -0.5));
  grow_put(&r);
}

// The window on its way from where it is to `to`.
static void grow_start(const RECT *to) {
  HWND hw = popup_hwnd();
  RECT now;
  if (!hw || !tray_hwnd || !GetWindowRect(hw, &now)) return;
  if (!grow_freq.QuadPart) QueryPerformanceFrequency(&grow_freq);
  grow_from = now;
  grow_to = *to;
  QueryPerformanceCounter(&grow_t0);
  grow_on = 1;
  SetTimer(tray_hwnd, GL_GROW_TIMER, USER_TIMER_MINIMUM, NULL);
}

static void popup_hide_now(void) {
  HWND h = popup_hwnd();
  grow_stop(0);
  popup_up = 0;
  popup_leaving = 0;
  if (tray_hwnd) KillTimer(tray_hwnd, GL_HIDE_TIMER);
  if (h) ShowWindow(h, SW_HIDE);
}

// The popup hidden (its going over).
void gl_popup_hide(void) { popup_hide_now(); }

// The session over: the popup hidden, the hooks let go.
void gl_session_end(void) {
  popup_hide_now();
  hooks_off();
}

// A session begun by the app itself (a text from the menu or from `--text`): the hooks on as the shortcut puts them.
void gl_session_begin(void) { hooks_on(); }

// Something that starts a translation: the selection read on its own thread (grab_win.cpp), the app told
// {"do":"grabbed",...} when it is.
static void translate_asked(void) {
  POINT p;
  GetCursorPos(&p);
  grab_seq++;
  hooks_on();
  // (the popup put up at once, before anything is read: {"do":"hotkey"}; what is read follows as {"do":"grabbed"})
  {
    char json[128];
    snprintf(json, sizeof json, "{\"do\":\"hotkey\",\"id\":%d,\"x\":%ld,\"y\":%ld}", grab_seq, p.x, p.y);
    gl_tell(json, NULL, 0);
  }
  if (!gl_grab_begin(grab_seq, p.x, p.y)) {
    char json[160];
    snprintf(json, sizeof json, "{\"do\":\"grabbed\",\"id\":%d,\"how\":\"busy\",\"x\":%ld,\"y\":%ld}", grab_seq, p.x, p.y);
    gl_tell(json, NULL, 0);
  }
}

void gl_quit(void);

static LRESULT CALLBACK tray_proc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
  if (taskbar_created && msg == taskbar_created) {
    tray_put();
    return 0;
  }
  switch (msg) {
    case WM_HOTKEY:
      if (wp == GL_HOTKEY_ID) translate_asked();
      return 0;
    case WM_GL_AGAIN:  // started again: as its arguments say (gl_start)
      if (wp == 1) gl_tell("{\"do\":\"menu\",\"item\":\"settings\"}", NULL, 0);
      else if (wp == 2) gl_tell("{\"do\":\"menu\",\"item\":\"quit\"}", NULL, 0);
      else if (wp == 3) translate_asked();
      else gl_tell("{\"do\":\"again\"}", NULL, 0);
      return 0;
    case WM_COPYDATA: {
      const COPYDATASTRUCT *cd = (const COPYDATASTRUCT *)lp;
      if (cd && cd->dwData == GL_TEXT_COPY && cd->lpData) {
        POINT p;
        GetCursorPos(&p);
        char json[128];
        snprintf(json, sizeof json, "{\"do\":\"text\",\"x\":%ld,\"y\":%ld}", p.x, p.y);
        gl_tell(json, (const uint8_t *)cd->lpData, cd->cbData);
        return TRUE;
      }
      return FALSE;
    }
    case WM_GL_DISMISS:
      if (!session_on) return 0;
      hooks_off();
      popup_leaving = 1;
      SetTimer(h, GL_HIDE_TIMER, 400, NULL);
      {
        char json[96];
        snprintf(json, sizeof json, "{\"do\":\"dismissed\",\"by\":\"%s\",\"seq\":%d}", wp == 1 ? "escape" : "click", grab_seq);
        gl_tell(json, NULL, 0);
      }
      return 0;
    case WM_GL_HIDE: {
      HWND first = (HWND)mb_app_hwnd_of(0);
      if (first) ShowWindow(first, SW_HIDE);
      return 0;
    }
    case WM_TIMER:
      if (wp == GL_HIDE_TIMER) {
        KillTimer(h, GL_HIDE_TIMER);
        if (!session_on) popup_hide_now();
      } else if (wp == GL_GROW_TIMER) {
        grow_step();
      }
      return 0;
    case WM_GL_TRAY:
      switch (LOWORD(lp)) {
        case NIN_SELECT:
        case NIN_KEYSELECT:
        case WM_CONTEXTMENU: tray_menu(GET_X_LPARAM(wp), GET_Y_LPARAM(wp)); break;
        case NIN_BALLOONUSERCLICK: gl_tell("{\"do\":\"menu\",\"item\":\"settings\"}", NULL, 0); break;
      }
      return 0;
    case WM_QUERYENDSESSION:
      return TRUE;
    case WM_ENDSESSION:
      if (wp) gl_quit();
      return 0;
  }
  return DefWindowProcW(h, msg, wp, lp);
}

static void tray_window_made(void) {
  if (tray_hwnd) return;
  WNDCLASSEXW wc = {sizeof wc};
  wc.lpfnWndProc = tray_proc;
  wc.hInstance = GetModuleHandleW(NULL);
  wc.lpszClassName = GL_CLASS;
  RegisterClassExW(&wc);
  // (a top-level window never shown, not HWND_MESSAGE's: Explorer's TaskbarCreated is broadcast to top-level ones)
  tray_hwnd = CreateWindowExW(WS_EX_TOOLWINDOW, GL_CLASS, L"Glance", WS_POPUP, 0, 0, 0, 0, NULL, NULL, wc.hInstance, NULL);
}

// The run begun: 1 it is the one run (its icon put), 0 another runs already, told `again` (0 say it runs, 1 open the
// settings, 2 quit, 3 translate the selection) or handed `text` to translate: this one ends.
int32_t gl_start(int32_t again, moonbit_bytes_t text) {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  wchar_t run_name[96];
  _snwprintf(run_name, 95, *test_id() ? L"Local\\Glance.OneRun.%ls" : L"Local\\Glance.OneRun", test_id());
  run_name[95] = 0;
  one_run = CreateMutexW(NULL, TRUE, run_name);
  if (one_run && GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND other = FindWindowW(GL_CLASS, NULL);
    if (other) {
      DWORD pid = 0;
      GetWindowThreadProcessId(other, &pid);
      AllowSetForegroundWindow(pid);
      int n = (int)Moonbit_array_length(text);
      if (n > 0) {
        COPYDATASTRUCT cd = {GL_TEXT_COPY, (DWORD)n, text};
        SendMessageW(other, WM_COPYDATA, 0, (LPARAM)&cd);
      } else {
        PostMessageW(other, WM_GL_AGAIN, (WPARAM)again, 0);
      }
    }
    return 0;
  }
  tray_window_made();
  taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
  ChangeWindowMessageFilterEx(tray_hwnd, taskbar_created, MSGFLT_ALLOW, NULL);
  ChangeWindowMessageFilterEx(tray_hwnd, WM_COPYDATA, MSGFLT_ALLOW, NULL);
  tray_put();
  atexit(tray_gone);
  return 1;
}

int32_t gl_tray_on(void) { return tray_on; }

// The global shortcut set to `mods` (Alt 1, Ctrl 2, Shift 4, Win 8) with `vk` (0: none): 1 it is ours, 0 another
// program (or the system) has it.
int32_t gl_hotkey(int32_t mods, int32_t vk) {
  if (!tray_hwnd) return 0;
  if (hotkey_on) UnregisterHotKey(tray_hwnd, GL_HOTKEY_ID);
  hotkey_on = 0;
  if (vk == 0 || *test_id()) return 1;
  hotkey_on = RegisterHotKey(tray_hwnd, GL_HOTKEY_ID, (UINT)mods | MOD_NOREPEAT, (UINT)vk) ? 1 : 0;
  return hotkey_on;
}

// A note from the icon (the system's notification).
void gl_tray_note(moonbit_bytes_t title, moonbit_bytes_t text) {
  if (!tray_on) return;
  NOTIFYICONDATAW n = tray;
  n.uFlags = NIF_INFO;
  n.dwInfoFlags = NIIF_INFO;
  wchar_t *t = gl_wide_of(title), *b = gl_wide_of(text);
  if (t) lstrcpynW(n.szInfoTitle, t, 64);
  if (b) lstrcpynW(n.szInfo, b, 256);
  free(t);
  free(b);
  Shell_NotifyIconW(NIM_MODIFY, &n);
}

// ---- the popup: what it is, where it goes ----

static LRESULT CALLBACK popup_proc(HWND h, UINT msg, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR data) {
  (void)id;
  (void)data;
  switch (msg) {
    case WM_MOUSEACTIVATE:
      // (a click in it never takes the keyboard from the program the words were read in)
      return MA_NOACTIVATE;
    case WM_MOUSEWHEEL: {
      // Invar's host scrolls a notch 3 lines of 33pt, a browser page's step, too far for a card 300pt tall. A mouse's
      // notch is a whole multiple of WHEEL_DELTA; a precision touchpad's finer steps are passed on as they are.
      short d = GET_WHEEL_DELTA_WPARAM(wp);
      if (d != 0 && d % WHEEL_DELTA == 0) wp = MAKEWPARAM(GET_KEYSTATE_WPARAM(wp), (WORD)(short)(d / 2));
      break;
    }
    case WM_DPICHANGED:
      // (moved onto a monitor of another scale: the place given kept, the app lays itself out at the new scale)
      InvalidateRect(h, NULL, FALSE);
      return 0;
    case WM_CLOSE:
      hooks_off();
      popup_leaving = 1;
      if (tray_hwnd) SetTimer(tray_hwnd, GL_HIDE_TIMER, 400, NULL);
      {
        char json[96];
        snprintf(json, sizeof json, "{\"do\":\"dismissed\",\"by\":\"close\",\"seq\":%d}", grab_seq);
        gl_tell(json, NULL, 0);
      }
      return 0;
    case WM_QUERYENDSESSION:
      return TRUE;
    case WM_ENDSESSION:
      if (wp) gl_quit();
      return 0;
    case WM_NCDESTROY:
      RemoveWindowSubclass(h, popup_proc, 1);
      break;
  }
  return DefSubclassProc(h, msg, wp, lp);
}

// The app's windows made what they are: window 0 (mbui's first, which the app draws nothing in) hidden for good, not
// on the taskbar; window `wid` (made see-through: mb_app_next_clear) the popup: over the others, never activated
// (WS_EX_NOACTIVATE), not on the taskbar nor in Alt+Tab, no corners, edge or shadow of DWM's (the card draws its own),
// hidden till it is placed. 1 done.
extern void mb_app_next_clear(void);
void gl_next_clear(void) { mb_app_next_clear(); }

// The system's acrylic behind window `h`, tinted `abgr` (AABBGGRR): user32's SetWindowCompositionAttribute, which
// Windows' own flyouts are made with (not in its headers). Drawn whether or not the window is active, as a popup that
// never takes the keyboard needs: DWM's documented backdrop (DWMWA_SYSTEMBACKDROP_TYPE) goes plain while it is inactive.
typedef struct {
  int state;
  int flags;
  DWORD tint;
  int animation;
} AccentPolicy;
typedef struct {
  int attribute;
  void *data;
  SIZE_T size;
} CompositionData;
typedef BOOL(WINAPI *SetCompositionFn)(HWND, CompositionData *);

static int acrylic_behind(HWND h, DWORD abgr) {
  SetCompositionFn set = (SetCompositionFn)(void *)GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetWindowCompositionAttribute");
  if (!set) return 0;
  AccentPolicy a = {4 /* ACCENT_ENABLE_ACRYLICBLURBEHIND */, 0, abgr, 0};
  CompositionData d = {19 /* WCA_ACCENT_POLICY */, &a, sizeof a};
  return set(h, &d) ? 1 : 0;
}

int32_t gl_popup_own(int32_t wid) {
  HWND first = (HWND)mb_app_hwnd_of(0);
  if (first) {
    LONG_PTR ex0 = GetWindowLongPtrW(first, GWL_EXSTYLE);
    SetWindowLongPtrW(first, GWL_EXSTYLE, (ex0 & ~(LONG_PTR)WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW);
    ShowWindow(first, SW_HIDE);
    if (tray_hwnd) PostMessageW(tray_hwnd, WM_GL_HIDE, 0, 0);
  }
  HWND h = (HWND)mb_app_hwnd_of(wid);
  if (!h) return 0;
  popup_wid = wid;
  LONG_PTR ex = GetWindowLongPtrW(h, GWL_EXSTYLE);
  ex &= ~(LONG_PTR)WS_EX_APPWINDOW;
  ex |= WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST;
  SetWindowLongPtrW(h, GWL_EXSTYLE, ex);
  // (the system's: its rounded corners, its hairline edge and shadow, its acrylic behind what the card draws)
  DWM_WINDOW_CORNER_PREFERENCE corner = DWMWCP_ROUND;
  DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof corner);
  BOOL dark = TRUE;
  DwmSetWindowAttribute(h, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark, sizeof dark);
  enum DWMNCRENDERINGPOLICY policy = DWMNCRP_ENABLED;
  DwmSetWindowAttribute(h, DWMWA_NCRENDERING_POLICY, &policy, sizeof policy);
  MARGINS m = {1, 1, 1, 1};
  DwmExtendFrameIntoClientArea(h, &m);
  int acr = acrylic_behind(h, 0xC4332E2Bu);
  SetWindowSubclass(h, popup_proc, 1, 0);
  // (its first frame drawn out of the screens' reach, its card made and laid out with it, so the first popup is
  // measured as every other is; hidden once that frame is drawn: {"do":"built"}, gl_popup_hide)
  SetWindowPos(h, HWND_TOPMOST, -32000, -32000, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  return acr ? 1 : 2;
}

// The popup's card made (its first frame): told back as {"do":"built"}, between frames.
void gl_post_built(void) { gl_tell("{\"do\":\"built\"}", NULL, 0); }

// The monitor nearest (x, y) (the screen's pixels): "left,top,right,bottom,dpi" of its work area.
moonbit_bytes_t gl_monitor_at(int32_t x, int32_t y) {
  POINT p = {x, y};
  HMONITOR mon = MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {sizeof mi};
  GetMonitorInfoW(mon, &mi);
  UINT dx = 96, dy = 96;
  if (FAILED(GetDpiForMonitor(mon, MDT_EFFECTIVE_DPI, &dx, &dy))) dx = 96;
  char s[96];
  snprintf(s, sizeof s, "%ld,%ld,%ld,%ld,%u", mi.rcWork.left, mi.rcWork.top, mi.rcWork.right, mi.rcWork.bottom, dx);
  return gl_text(s);
}

// The popup's window at x, y, w by h (the screen's pixels), its card inset by l, t, r, b within it (the shadow's margin),
// over the others, shown without the keyboard (placed again as its card grows: only moved where it changed).
void gl_popup_place(int32_t x, int32_t y, int32_t w, int32_t h, int32_t l, int32_t t, int32_t r, int32_t b) {
  HWND hw = popup_hwnd();
  if (!hw) return;
  if (test_offscreen()) {
    x = -32000;
    y = -32000;
  }
  int was = popup_up && !popup_leaving;
  popup_leaving = 0;
  if (tray_hwnd) KillTimer(tray_hwnd, GL_HIDE_TIMER);
  popup_inset[0] = l;
  popup_inset[1] = t;
  popup_inset[2] = r;
  popup_inset[3] = b;
  if (!was) {
    // (coming in: there at once, where it is put)
    grow_stop(0);
    popup_dragged = 0;
    SetWindowPos(hw, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
  } else {
    // (up: grown to its new size from where it is, or where it is going; moved by hand, it stays where it was put)
    RECT at;
    if (grow_on) at = grow_to;
    else if (!GetWindowRect(hw, &at)) at.left = at.top = at.right = at.bottom = 0;
    RECT to = {x, y, x + w, y + h};
    if (popup_dragged) {
      to.left = at.left;
      to.top = at.top;
      to.right = at.left + w;
      to.bottom = at.top + h;
    }
    if (!EqualRect(&to, &at)) grow_start(&to);
  }
  popup_up = 1;
  // (what it showed last is its card faded to nothing, or nothing yet: shown at once, the card coming in from there)
  if (!was) gl_tell("{\"do\":\"shown\"}", NULL, 0);
}

// How the popup stands: "visible V cloaked C rect x,y,w,h" (for the log).
moonbit_bytes_t gl_popup_state(void) {
  HWND h = popup_hwnd();
  RECT r = {0};
  int cloaked = 0;
  if (h) {
    GetWindowRect(h, &r);
    DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof cloaked);
  }
  char s[160];
  snprintf(s, sizeof s, "hwnd %p visible %d cloaked %d rect %ld,%ld,%ldx%ld", (void *)h, h ? IsWindowVisible(h) : -1, cloaked,
           r.left, r.top, r.right - r.left, r.bottom - r.top);
  return gl_text(s);
}

// ---- the popup dragged ----
//
// A press on the card (not on its button) and the pointer moved: the window follows the pointer, by our own SetWindowPos
// (not the system's move loop, which would activate it and take the keyboard from the program the words were read in).

static POINT drag_from;
static RECT drag_rect;

void gl_drag_begin(void) {
  HWND h = popup_hwnd();
  if (!h) return;
  // (growing: put at the size it was growing to, then moved from there)
  grow_stop(1);
  GetCursorPos(&drag_from);
  GetWindowRect(h, &drag_rect);
}

void gl_drag_move(void) {
  HWND h = popup_hwnd();
  if (!h) return;
  POINT p;
  GetCursorPos(&p);
  if (p.x != drag_from.x || p.y != drag_from.y) popup_dragged = 1;
  // (grown meanwhile, a line more typed out: at that size at once, moved by hand)
  grow_stop(1);
  SetWindowPos(h, NULL, drag_rect.left + (p.x - drag_from.x), drag_rect.top + (p.y - drag_from.y), 0, 0,
               SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

// ---- files, the log, the environment ----

static wchar_t data_dir[MAX_PATH * 2];

// The folder of the settings, the cache and the log (%APPDATA%\Glance, or GLANCE_DATA_DIR), made.
moonbit_bytes_t gl_data_dir(void) {
  if (!data_dir[0]) {
    DWORD n = GetEnvironmentVariableW(L"GLANCE_DATA_DIR", data_dir, MAX_PATH);
    if (!n || n >= MAX_PATH) {
      data_dir[0] = 0;
      wchar_t *p = NULL;
      if (SUCCEEDED(SHGetKnownFolderPath(&FOLDERID_RoamingAppData, 0, NULL, &p))) {
        _snwprintf(data_dir, MAX_PATH * 2 - 1, L"%ls\\Glance", p);
        CoTaskMemFree(p);
      }
    }
    if (data_dir[0]) CreateDirectoryW(data_dir, NULL);
  }
  return gl_utf8_bytes(data_dir);
}

moonbit_bytes_t gl_read_file(moonbit_bytes_t path) {
  wchar_t *w = gl_wide_of(path);
  if (!w) return moonbit_make_bytes(0, 0);
  HANDLE f = CreateFileW(w, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
  free(w);
  if (f == INVALID_HANDLE_VALUE) return moonbit_make_bytes(0, 0);
  LARGE_INTEGER sz;
  if (!GetFileSizeEx(f, &sz) || sz.QuadPart > 64 * 1024 * 1024) {
    CloseHandle(f);
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t b = moonbit_make_bytes((int32_t)sz.QuadPart, 0);
  DWORD got = 0;
  ReadFile(f, b, (DWORD)sz.QuadPart, &got, NULL);
  CloseHandle(f);
  return b;
}

// `data` written to `path` whole, through a temporary file renamed over it: 1 when it is there.
int32_t gl_write_file(moonbit_bytes_t path, moonbit_bytes_t data) {
  wchar_t *w = gl_wide_of(path);
  if (!w) return 0;
  size_t wl = wcslen(w);
  wchar_t *tmp = (wchar_t *)malloc((wl + 8) * sizeof(wchar_t));
  if (!tmp) {
    free(w);
    return 0;
  }
  _snwprintf(tmp, wl + 8, L"%ls.tmp", w);
  tmp[wl + 4] = 0;
  HANDLE f = CreateFileW(tmp, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
  int ok = 0;
  if (f != INVALID_HANDLE_VALUE) {
    DWORD put = 0;
    DWORD n = (DWORD)Moonbit_array_length(data);
    ok = WriteFile(f, data, n, &put, NULL) && put == n;
    CloseHandle(f);
    if (ok) ok = MoveFileExW(tmp, w, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) ? 1 : 0;
    if (!ok) DeleteFileW(tmp);
  }
  free(tmp);
  free(w);
  return ok;
}

int32_t gl_delete_file(moonbit_bytes_t path) {
  wchar_t *w = gl_wide_of(path);
  if (!w) return 0;
  int ok = DeleteFileW(w) ? 1 : 0;
  free(w);
  return ok;
}

// A line in the log (glance.log in the data folder), its local time before it; begun anew past 1 MB. The app never
// writes what was read or translated there, nor a key: only what happened and how long it took.
void gl_log(moonbit_bytes_t line) {
  static wchar_t path[MAX_PATH * 2];
  if (!path[0]) {
    moonbit_bytes_t d = gl_data_dir();
    (void)d;
    if (!data_dir[0]) return;
    _snwprintf(path, MAX_PATH * 2 - 1, L"%ls\\glance.log", data_dir);
  }
  static HANDLE f = INVALID_HANDLE_VALUE;
  static LONGLONG size = -1;
  if (f != INVALID_HANDLE_VALUE && size > 1024 * 1024) {
    CloseHandle(f);
    f = INVALID_HANDLE_VALUE;
    DeleteFileW(path);
  }
  if (f == INVALID_HANDLE_VALUE) {
    f = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_ALWAYS, 0,
                    NULL);
    if (f == INVALID_HANDLE_VALUE) return;
    LARGE_INTEGER sz;
    size = GetFileSizeEx(f, &sz) ? sz.QuadPart : 0;
  }
  SYSTEMTIME t;
  GetLocalTime(&t);
  int ll = (int)Moonbit_array_length(line);
  while (ll > 0 && line[ll - 1] == 0) ll--;
  char head[48];
  int n = snprintf(head, sizeof head, "%04d-%02d-%02d %02d:%02d:%02d.%03d ", t.wYear, t.wMonth, t.wDay, t.wHour,
                   t.wMinute, t.wSecond, t.wMilliseconds);
  DWORD put = 0;
  WriteFile(f, head, (DWORD)n, &put, NULL);
  size += put;
  WriteFile(f, line, (DWORD)ll, &put, NULL);
  size += put;
  WriteFile(f, "\r\n", 2, &put, NULL);
  size += put;
}

// An environment variable: the run's own, else the person's as set since (HKCU\Environment: `setx` takes effect without
// starting Glance again). "" where there is none.
moonbit_bytes_t gl_env(moonbit_bytes_t name) {
  wchar_t *w = gl_wide_of(name);
  if (!w || !w[0]) {
    free(w);
    return moonbit_make_bytes(0, 0);
  }
  wchar_t buf[2048];
  DWORD n = GetEnvironmentVariableW(w, buf, 2048);
  if (n > 0 && n < 2048) {
    free(w);
    return gl_utf8_bytes(buf);
  }
  DWORD type = 0, size = sizeof buf - sizeof(wchar_t);
  LONG r = RegGetValueW(HKEY_CURRENT_USER, L"Environment", w, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND, &type,
                        buf, &size);
  free(w);
  if (r != ERROR_SUCCESS) return moonbit_make_bytes(0, 0);
  buf[size / sizeof(wchar_t) < 2047 ? size / sizeof(wchar_t) : 2047] = 0;
  return gl_utf8_bytes(buf);
}

// A file opened in Notepad (the settings: plain JSON).
void gl_edit_file(moonbit_bytes_t path) {
  wchar_t *w = gl_wide_of(path);
  if (!w) return;
  size_t n = wcslen(w) + 3;
  wchar_t *q = (wchar_t *)malloc(n * sizeof(wchar_t));
  if (q) {
    _snwprintf(q, n, L"\"%ls\"", w);
    q[n - 1] = 0;
    ShellExecuteW(NULL, L"open", L"notepad.exe", q, NULL, SW_SHOWNORMAL);
    free(q);
  }
  free(w);
}

// A folder shown in Explorer, or a link opened in the browser.
void gl_open(moonbit_bytes_t what) {
  wchar_t *w = gl_wide_of(what);
  if (!w) return;
  ShellExecuteW(NULL, L"open", w, NULL, NULL, SW_SHOWNORMAL);
  free(w);
}

// The run's arguments after the program's name, one a line (UTF-8).
moonbit_bytes_t gl_args(void) {
  int argc = 0;
  LPWSTR *argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) return moonbit_make_bytes(0, 0);
  size_t total = 1;
  for (int i = 1; i < argc; i++) total += wcslen(argv[i]) * 3 + 1;
  char *out = (char *)malloc(total);
  size_t len = 0;
  for (int i = 1; out && i < argc; i++) {
    int n = WideCharToMultiByte(CP_UTF8, 0, argv[i], -1, out + len, (int)(total - len), NULL, NULL);
    if (n > 0) len += (size_t)n - 1;
    out[len++] = '\n';
  }
  LocalFree(argv);
  moonbit_bytes_t b = gl_bytes(out, out ? len : 0);
  free(out);
  return b;
}

// Text written to the console (or the file it was redirected to), as is: for --selftest and --smoke.
void gl_print(moonbit_bytes_t text) {
  static int attached;
  if (!attached) {
    attached = 1;
    if (GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) == FILE_TYPE_UNKNOWN) AttachConsole(ATTACH_PARENT_PROCESS);
  }
  HANDLE o = GetStdHandle(STD_OUTPUT_HANDLE);
  if (!o || o == INVALID_HANDLE_VALUE) return;
  int n = (int)Moonbit_array_length(text);
  while (n > 0 && text[n - 1] == 0) n--;
  DWORD put = 0;
  if (GetFileType(o) == FILE_TYPE_CHAR) {
    wchar_t *w = gl_wide_n((const char *)text, n);
    if (w) {
      WriteConsoleW(o, w, (DWORD)wcslen(w), &put, NULL);
      free(w);
    }
  } else {
    WriteFile(o, text, (DWORD)n, &put, NULL);
  }
}

// The clipboard's text (UTF-8, "" none): the icon's 翻译剪贴板, asked by the person.
moonbit_bytes_t gl_clipboard_text(void) {
  moonbit_bytes_t out = NULL;
  for (int i = 0; i < 20 && !OpenClipboard(tray_hwnd); i++) Sleep(10);
  HANDLE d = GetClipboardData(CF_UNICODETEXT);
  const wchar_t *w = d ? (const wchar_t *)GlobalLock(d) : NULL;
  if (w) {
    out = gl_utf8_bytes(w);
    GlobalUnlock(d);
  }
  CloseClipboard();
  return out ? out : moonbit_make_bytes(0, 0);
}

// Words to translate, told back as a second run's are (WM_COPYDATA): {"do":"text","x":…,"y":…} with them beside.
void gl_post_text(moonbit_bytes_t text) {
  POINT p;
  GetCursorPos(&p);
  char json[128];
  snprintf(json, sizeof json, "{\"do\":\"text\",\"x\":%ld,\"y\":%ld}", p.x, p.y);
  gl_tell(json, (const uint8_t *)text, (size_t)Moonbit_array_length(text));
}

void gl_post_ready(void) { gl_tell("{\"do\":\"ready\"}", NULL, 0); }
void gl_post_settings(void) { gl_tell("{\"do\":\"menu\",\"item\":\"settings\"}", NULL, 0); }

// The pointer on the screen: "x,y" (pixels).
moonbit_bytes_t gl_cursor(void) {
  POINT p;
  GetCursorPos(&p);
  char s[48];
  snprintf(s, sizeof s, "%ld,%ld", p.x, p.y);
  return gl_text(s);
}

// ---- starting with Windows (HKCU's Run, the value Glance alone) ----

#define RUN_KEY L"Software\\Microsoft\\Windows\\CurrentVersion\\Run"

int32_t gl_autostart(void) {
  HKEY k;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, RUN_KEY, 0, KEY_READ, &k) != ERROR_SUCCESS) return 0;
  DWORD type = 0, size = 0;
  LONG r = RegQueryValueExW(k, L"Glance", NULL, &type, NULL, &size);
  RegCloseKey(k);
  return r == ERROR_SUCCESS && size > 0;
}

int32_t gl_set_autostart(int32_t on) {
  if (*test_id()) return 1;
  HKEY k;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, RUN_KEY, 0, KEY_SET_VALUE, &k) != ERROR_SUCCESS) return 0;
  LONG r;
  if (on) {
    wchar_t exe[MAX_PATH], v[MAX_PATH + 4];
    GetModuleFileNameW(NULL, exe, MAX_PATH);
    _snwprintf(v, MAX_PATH + 3, L"\"%ls\"", exe);
    v[MAX_PATH + 3] = 0;
    r = RegSetValueExW(k, L"Glance", 0, REG_SZ, (const BYTE *)v, (DWORD)((wcslen(v) + 1) * sizeof(wchar_t)));
  } else {
    r = RegDeleteValueW(k, L"Glance");
    if (r == ERROR_FILE_NOT_FOUND) r = ERROR_SUCCESS;
  }
  RegCloseKey(k);
  return r == ERROR_SUCCESS;
}

// ---- the end ----

void gl_exit(int32_t code) {
  fflush(stdout);
  ExitProcess((UINT)code);
}

void gl_quit(void) {
  hooks_off();
  if (hotkey_on && tray_hwnd) UnregisterHotKey(tray_hwnd, GL_HOTKEY_ID);
  tray_gone();
  fflush(stdout);
  TerminateProcess(GetCurrentProcess(), 0);
  ExitProcess(0);
}

// ---- the settings window ----

// Window `wid` (a window of the app's with the system's frame) put in the middle of the work area of the monitor the
// pointer is on, `w` by `h` points of page inside its frame, its title bar dark, brought to the front.
void gl_window_center(int32_t wid, int32_t w, int32_t h) {
  HWND hw = (HWND)mb_app_hwnd_of(wid);
  if (!hw) return;
  POINT p;
  GetCursorPos(&p);
  HMONITOR mon = MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {sizeof mi};
  GetMonitorInfoW(mon, &mi);
  UINT dx = 96, dy = 96;
  if (FAILED(GetDpiForMonitor(mon, MDT_EFFECTIVE_DPI, &dx, &dy))) dx = 96;
  BOOL dark = TRUE;
  DwmSetWindowAttribute(hw, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark, sizeof dark);
  RECT r = {0, 0, MulDiv(w, (int)dx, 96), MulDiv(h, (int)dx, 96)};
  AdjustWindowRectExForDpi(&r, (DWORD)GetWindowLongPtrW(hw, GWL_STYLE), FALSE, (DWORD)GetWindowLongPtrW(hw, GWL_EXSTYLE), dx);
  int ww = r.right - r.left, wh = r.bottom - r.top;
  RECT a = mi.rcWork;
  if (wh > a.bottom - a.top - 24) wh = a.bottom - a.top - 24;
  int x = a.left + ((a.right - a.left) - ww) / 2, y = a.top + ((a.bottom - a.top) - wh) / 2;
  if (*test_id()) {
    if (test_offscreen()) x = y = -32000;
    SetWindowPos(hw, NULL, x, y, ww, wh, SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    return;
  }
  SetWindowPos(hw, NULL, x, y, ww, wh, SWP_NOZORDER | SWP_SHOWWINDOW);
  SetForegroundWindow(hw);
}

int32_t gl_test_run(void) { return *test_id() ? 1 : 0; }

// The next window opened not taking the keyboard as it shows (a test run's).
extern void mb_app_next_clear_ex(int clear, int no_activate);
void gl_next_quiet(void) { mb_app_next_clear_ex(0, 1); }

// Window `wid` brought to the front (open already): 1 it is there.
int32_t gl_window_front(int32_t wid) {
  HWND hw = (HWND)mb_app_hwnd_of(wid);
  if (!hw || !IsWindow(hw)) return 0;
  if (IsIconic(hw)) ShowWindow(hw, SW_RESTORE);
  SetForegroundWindow(hw);
  return 1;
}

// A shortcut recorded for the settings: the next key pressed while one of this run's windows is in front, with the
// modifiers held, told as {"do":"key-pressed","how":"key"|"cancel"|"clear","mods":…,"vk":…} (Esc alone cancels,
// Backspace or Delete alone clears); the keys are kept from the program in front, so the shortcut in use now is not
// set off as it is pressed again. Any other program coming to the front cancels it.
static HHOOK key_hook;
static int key_mods;

static void key_record_end(const char *how, int mods, int vk) {
  if (key_hook) {
    UnhookWindowsHookEx(key_hook);
    key_hook = NULL;
  }
  key_mods = 0;
  char json[96];
  snprintf(json, sizeof json, "{\"do\":\"key-pressed\",\"how\":\"%s\",\"mods\":%d,\"vk\":%d}", how, mods, vk);
  gl_tell(json, NULL, 0);
}

static int key_mod_of(DWORD vk) {
  switch (vk) {
    case VK_MENU: case VK_LMENU: case VK_RMENU: return MOD_ALT;
    case VK_CONTROL: case VK_LCONTROL: case VK_RCONTROL: return MOD_CONTROL;
    case VK_SHIFT: case VK_LSHIFT: case VK_RSHIFT: return MOD_SHIFT;
    case VK_LWIN: case VK_RWIN: return MOD_WIN;
  }
  return 0;
}

static LRESULT CALLBACK key_hook_proc(int code, WPARAM wp, LPARAM lp) {
  if (code != HC_ACTION || !key_hook) return CallNextHookEx(NULL, code, wp, lp);
  const KBDLLHOOKSTRUCT *k = (const KBDLLHOOKSTRUCT *)lp;
  if (k->flags & LLKHF_INJECTED) return CallNextHookEx(NULL, code, wp, lp);
  DWORD pid = 0;
  GetWindowThreadProcessId(GetForegroundWindow(), &pid);
  if (pid != GetCurrentProcessId()) {
    key_record_end("cancel", 0, 0);
    return CallNextHookEx(NULL, code, wp, lp);
  }
  int down = wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN;
  int mod = key_mod_of(k->vkCode);
  if (mod) {
    if (down) key_mods |= mod;
    else key_mods &= ~mod;
    return 1;
  }
  if (!down) return 1;
  int vk = (int)k->vkCode;
  if (vk == VK_ESCAPE && key_mods == 0) key_record_end("cancel", 0, 0);
  else if ((vk == VK_BACK || vk == VK_DELETE) && key_mods == 0) key_record_end("clear", 0, 0);
  else key_record_end("key", key_mods, vk);
  return 1;
}

int32_t gl_key_record(int32_t on) {
  if (!on) {
    if (key_hook) UnhookWindowsHookEx(key_hook);
    key_hook = NULL;
    key_mods = 0;
    return 1;
  }
  if (key_hook) return 1;
  key_mods = 0;
  if (GetAsyncKeyState(VK_MENU) & 0x8000) key_mods |= MOD_ALT;
  if (GetAsyncKeyState(VK_CONTROL) & 0x8000) key_mods |= MOD_CONTROL;
  if (GetAsyncKeyState(VK_SHIFT) & 0x8000) key_mods |= MOD_SHIFT;
  if ((GetAsyncKeyState(VK_LWIN) | GetAsyncKeyState(VK_RWIN)) & 0x8000) key_mods |= MOD_WIN;
  key_hook = SetWindowsHookExW(WH_KEYBOARD_LL, key_hook_proc, GetModuleHandleW(NULL), 0);
  return key_hook ? 1 : 0;
}
