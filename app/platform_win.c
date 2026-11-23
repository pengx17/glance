// Windows Bob's Windows side (platform.mbt says what each call is), PinShot's way (its app/platform_win.c): what is the
// system's and nothing of the UI. The one run per person, the notification area's icon and its menu, the global
// shortcut, the popup (mbui's window 0: no frame, not on the taskbar, over the others, never taking the keyboard), the
// hooks that close it (Escape, a click outside it), the settings' files, the log, starting with Windows.
//
// What happens outside the frames (the shortcut, the icon's menu, the popup dismissed, a selection read, an HTTP answer)
// is told the app on its channel "wb" (mb_post: @ui.on_message_said) as JSON, with bytes beside where there are some.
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
int wb_grab_begin(int id, int x, int y);

// ---- small things (also grab_win.cpp's and http_win.c's) ----

void wb_tell(const char *json, const uint8_t *bytes, size_t n) { mb_post("wb", json, strlen(json), bytes, n); }

static moonbit_bytes_t wb_bytes(const void *p, size_t n) {
  moonbit_bytes_t b = moonbit_make_bytes((int32_t)n, 0);
  if (n > 0 && p) memcpy(b, p, n);
  return b;
}

static moonbit_bytes_t wb_text(const char *s) { return wb_bytes(s, strlen(s)); }

// UTF-8 (`n` bytes, or up to a NUL where n < 0) as UTF-16, malloc'd.
wchar_t *wb_wide_n(const char *utf8, int n) {
  int w = MultiByteToWideChar(CP_UTF8, 0, utf8, n, NULL, 0);
  wchar_t *out = (wchar_t *)malloc(sizeof(wchar_t) * (size_t)(w + 1));
  if (!out) return NULL;
  if (w > 0) MultiByteToWideChar(CP_UTF8, 0, utf8, n, out, w);
  out[w > 0 ? w : 0] = 0;
  return out;
}

// A MoonBit Bytes (UTF-8, a NUL at its end or not) as UTF-16, malloc'd.
static wchar_t *wb_wide_of(moonbit_bytes_t b) {
  int n = (int)Moonbit_array_length(b);
  while (n > 0 && b[n - 1] == 0) n--;
  return wb_wide_n((const char *)b, n);
}

// UTF-16 as UTF-8, malloc'd (its length in *len).
char *wb_utf8_n(const wchar_t *w, int n, int *len) {
  int u = WideCharToMultiByte(CP_UTF8, 0, w, n, NULL, 0, NULL, NULL);
  char *out = (char *)malloc((size_t)u + 1);
  if (!out) return NULL;
  if (u > 0) WideCharToMultiByte(CP_UTF8, 0, w, n, out, u, NULL, NULL);
  if (n < 0 && u > 0) u--;  // (the NUL counted)
  out[u > 0 ? u : 0] = 0;
  if (len) *len = u > 0 ? u : 0;
  return out;
}

static moonbit_bytes_t wb_utf8_bytes(const wchar_t *w) {
  int n = 0;
  char *u = wb_utf8_n(w, -1, &n);
  moonbit_bytes_t b = wb_bytes(u, u ? (size_t)n : 0);
  free(u);
  return b;
}

double wb_now_ms(void) {
  static LARGE_INTEGER f;
  LARGE_INTEGER t;
  if (!f.QuadPart) QueryPerformanceFrequency(&f);
  QueryPerformanceCounter(&t);
  return (double)t.QuadPart * 1000.0 / (double)f.QuadPart;
}

// ---- one run, the icon, the shortcut ----

#define WB_CLASS L"WindowsBob.Tray"
#define WM_WB_TRAY (WM_APP + 60)
#define WM_WB_AGAIN (WM_APP + 61)
#define WM_WB_DISMISS (WM_APP + 62)
#define WM_WB_HIDE (WM_APP + 63)
#define WB_UNCLOAK_TIMER 21
#define WB_HIDE_TIMER 22  // (the popup hidden here where the app's going did not hide it in time)
#define WB_HOTKEY_ID 1
#define WB_TEXT_COPY 0x424F4254  // WM_COPYDATA's mark: text to translate, from `bob.exe --text`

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

static wchar_t tray_tip[128] = L"Windows Bob";

static void tray_put(void) {
  if (tray.hIcon) DestroyIcon(tray.hIcon);
  memset(&tray, 0, sizeof tray);
  tray.cbSize = sizeof tray;
  tray.hWnd = tray_hwnd;
  tray.uID = 1;
  tray.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  tray.uCallbackMessage = WM_WB_TRAY;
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
void wb_tray_tip(moonbit_bytes_t text) {
  wchar_t *w = wb_wide_of(text);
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

void wb_set_menu(moonbit_bytes_t lines) {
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
    menu_words[menu_n] = t1 < end ? wb_wide_n(s + t1 + 1, t2 - t1 - 1) : wb_wide_n("", 0);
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
    wb_tell(json, NULL, 0);
  }
}

// ---- the hooks that close the popup ----
//
// From the shortcut until the popup is gone (wb_session_end), Escape pressed anywhere or a press of a mouse button
// outside the popup closes it. Watched by low-level hooks on a thread of their own (a hook on mbui's thread would wait
// on its frames and be dropped by Windows past its timeout), never swallowed: the key and the click go on to where they
// were going.

// Whether the popup is up (placed, not hidden since): not IsWindowVisible's, as mbui shows window 0 itself as it starts
// (cloaked, held for its first frame), after the app has hidden it.
static int popup_up;

static HANDLE hook_thread;
static DWORD hook_thread_id;
static volatile LONG session_on;

// The popup: a window of mbui's beside the first (made see-through by mb_app_next_clear, wb_popup_own), the first kept
// hidden; its card drawn by the app with a margin round it for its shadow (popup_inset, pixels: left, top, right,
// bottom), which is not the card.
static int popup_wid;
static int popup_inset[4];
static int popup_leaving;  // closed, its going under way (the app hides it at its end): placed again, it comes in anew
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
    if (!on_card(m->pt)) PostMessageW(tray_hwnd, WM_WB_DISMISS, 0, 0);
  }
  return CallNextHookEx(NULL, code, wp, lp);
}

static LRESULT CALLBACK key_ll(int code, WPARAM wp, LPARAM lp) {
  if (code == HC_ACTION && session_on && (wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN)) {
    const KBDLLHOOKSTRUCT *k = (const KBDLLHOOKSTRUCT *)lp;
    if (k->vkCode == VK_ESCAPE) PostMessageW(tray_hwnd, WM_WB_DISMISS, 1, 0);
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
// How it comes in and goes is the app's (its card's alpha and place, mbui's motion): here it is only shown kept out of
// sight (DWM's cloak) till a frame of what it shows now is drawn, then uncovered and the app told {"do":"shown"} (its
// coming in begins then); hidden once the app is through with its going.

static void popup_hide_now(void) {
  HWND h = popup_hwnd();
  popup_up = 0;
  popup_leaving = 0;
  if (tray_hwnd) {
    KillTimer(tray_hwnd, WB_UNCLOAK_TIMER);
    KillTimer(tray_hwnd, WB_HIDE_TIMER);
  }
  if (h) ShowWindow(h, SW_HIDE);
}

// The popup hidden (its going over).
void wb_popup_hide(void) { popup_hide_now(); }

// The session over: the popup hidden, the hooks let go.
void wb_session_end(void) {
  popup_hide_now();
  hooks_off();
}

// A session begun by the app itself (a text from the menu or from `--text`): the hooks on as the shortcut puts them.
void wb_session_begin(void) { hooks_on(); }

// Something that starts a translation: the selection read on its own thread (grab_win.cpp), the app told
// {"do":"grabbed",...} when it is.
static void translate_asked(void) {
  POINT p;
  GetCursorPos(&p);
  grab_seq++;
  hooks_on();
  if (!wb_grab_begin(grab_seq, p.x, p.y)) {
    char json[160];
    snprintf(json, sizeof json, "{\"do\":\"grabbed\",\"id\":%d,\"how\":\"busy\",\"x\":%ld,\"y\":%ld}", grab_seq, p.x, p.y);
    wb_tell(json, NULL, 0);
  }
}

void wb_quit(void);

static LRESULT CALLBACK tray_proc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
  if (taskbar_created && msg == taskbar_created) {
    tray_put();
    return 0;
  }
  switch (msg) {
    case WM_HOTKEY:
      if (wp == WB_HOTKEY_ID) translate_asked();
      return 0;
    case WM_WB_AGAIN:  // started again: as its arguments say (wb_start)
      if (wp == 1) wb_tell("{\"do\":\"menu\",\"item\":\"config\"}", NULL, 0);
      else if (wp == 2) wb_tell("{\"do\":\"menu\",\"item\":\"quit\"}", NULL, 0);
      else if (wp == 3) translate_asked();
      else wb_tell("{\"do\":\"again\"}", NULL, 0);
      return 0;
    case WM_COPYDATA: {
      const COPYDATASTRUCT *cd = (const COPYDATASTRUCT *)lp;
      if (cd && cd->dwData == WB_TEXT_COPY && cd->lpData) {
        POINT p;
        GetCursorPos(&p);
        char json[128];
        snprintf(json, sizeof json, "{\"do\":\"text\",\"x\":%ld,\"y\":%ld}", p.x, p.y);
        wb_tell(json, (const uint8_t *)cd->lpData, cd->cbData);
        return TRUE;
      }
      return FALSE;
    }
    case WM_WB_DISMISS:
      if (!session_on) return 0;
      hooks_off();
      popup_leaving = 1;
      SetTimer(h, WB_HIDE_TIMER, 400, NULL);
      {
        char json[96];
        snprintf(json, sizeof json, "{\"do\":\"dismissed\",\"by\":\"%s\",\"seq\":%d}", wp == 1 ? "escape" : "click", grab_seq);
        wb_tell(json, NULL, 0);
      }
      return 0;
    case WM_WB_HIDE: {
      HWND first = (HWND)mb_app_hwnd_of(0);
      if (first) ShowWindow(first, SW_HIDE);
      return 0;
    }
    case WM_TIMER:
      if (wp == WB_HIDE_TIMER) {
        KillTimer(h, WB_HIDE_TIMER);
        if (!session_on) popup_hide_now();
      }
      if (wp == WB_UNCLOAK_TIMER) {
        KillTimer(h, WB_UNCLOAK_TIMER);
        HWND p = popup_hwnd();
        BOOL no = FALSE;
        if (p && popup_up) {
          DwmSetWindowAttribute(p, DWMWA_CLOAK, &no, sizeof no);
          wb_tell("{\"do\":\"shown\"}", NULL, 0);
        }
      }
      return 0;
    case WM_WB_TRAY:
      switch (LOWORD(lp)) {
        case NIN_SELECT:
        case NIN_KEYSELECT:
        case WM_CONTEXTMENU: tray_menu(GET_X_LPARAM(wp), GET_Y_LPARAM(wp)); break;
        case NIN_BALLOONUSERCLICK: wb_tell("{\"do\":\"menu\",\"item\":\"config\"}", NULL, 0); break;
      }
      return 0;
    case WM_QUERYENDSESSION:
      return TRUE;
    case WM_ENDSESSION:
      if (wp) wb_quit();
      return 0;
  }
  return DefWindowProcW(h, msg, wp, lp);
}

static void tray_window_made(void) {
  if (tray_hwnd) return;
  WNDCLASSEXW wc = {sizeof wc};
  wc.lpfnWndProc = tray_proc;
  wc.hInstance = GetModuleHandleW(NULL);
  wc.lpszClassName = WB_CLASS;
  RegisterClassExW(&wc);
  // (a top-level window never shown, not HWND_MESSAGE's: Explorer's TaskbarCreated is broadcast to top-level ones)
  tray_hwnd = CreateWindowExW(WS_EX_TOOLWINDOW, WB_CLASS, L"Windows Bob", WS_POPUP, 0, 0, 0, 0, NULL, NULL, wc.hInstance, NULL);
}

// The run begun: 1 it is the one run (its icon put), 0 another runs already, told `again` (0 say it runs, 1 open the
// settings, 2 quit, 3 translate the selection) or handed `text` to translate: this one ends.
int32_t wb_start(int32_t again, moonbit_bytes_t text) {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  one_run = CreateMutexW(NULL, TRUE, L"Local\\WindowsBob.OneRun");
  if (one_run && GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND other = FindWindowW(WB_CLASS, NULL);
    if (other) {
      DWORD pid = 0;
      GetWindowThreadProcessId(other, &pid);
      AllowSetForegroundWindow(pid);
      int n = (int)Moonbit_array_length(text);
      if (n > 0) {
        COPYDATASTRUCT cd = {WB_TEXT_COPY, (DWORD)n, text};
        SendMessageW(other, WM_COPYDATA, 0, (LPARAM)&cd);
      } else {
        PostMessageW(other, WM_WB_AGAIN, (WPARAM)again, 0);
      }
    }
    return 0;
  }
  tray_window_made();
  // (mbui's compiled shaders kept in %LOCALAPPDATA%\WindowsBob\shaders: the next start loads them, not compiles them)
  if (!_wgetenv(L"MBUI_SHADERS")) {
    wchar_t local[MAX_PATH] = {0}, dir[MAX_PATH * 2] = {0};
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    if (n > 0 && n < MAX_PATH - 40) {
      _snwprintf(dir, MAX_PATH * 2 - 1, L"%ls\\WindowsBob", local);
      CreateDirectoryW(dir, NULL);
      wcscat_s(dir, MAX_PATH * 2, L"\\shaders");
      CreateDirectoryW(dir, NULL);
      _wputenv_s(L"MBUI_SHADERS", dir);
    }
  }
  taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
  ChangeWindowMessageFilterEx(tray_hwnd, taskbar_created, MSGFLT_ALLOW, NULL);
  ChangeWindowMessageFilterEx(tray_hwnd, WM_COPYDATA, MSGFLT_ALLOW, NULL);
  tray_put();
  atexit(tray_gone);
  return 1;
}

int32_t wb_tray_on(void) { return tray_on; }

// The global shortcut set to `mods` (Alt 1, Ctrl 2, Shift 4, Win 8) with `vk` (0: none): 1 it is ours, 0 another
// program (or the system) has it.
int32_t wb_hotkey(int32_t mods, int32_t vk) {
  if (!tray_hwnd) return 0;
  if (hotkey_on) UnregisterHotKey(tray_hwnd, WB_HOTKEY_ID);
  hotkey_on = 0;
  if (vk == 0) return 1;
  hotkey_on = RegisterHotKey(tray_hwnd, WB_HOTKEY_ID, (UINT)mods | MOD_NOREPEAT, (UINT)vk) ? 1 : 0;
  return hotkey_on;
}

// A note from the icon (the system's notification).
void wb_tray_note(moonbit_bytes_t title, moonbit_bytes_t text) {
  if (!tray_on) return;
  NOTIFYICONDATAW n = tray;
  n.uFlags = NIF_INFO;
  n.dwInfoFlags = NIIF_INFO;
  wchar_t *t = wb_wide_of(title), *b = wb_wide_of(text);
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
    case WM_DPICHANGED:
      // (moved onto a monitor of another scale: the place given kept, the app lays itself out at the new scale)
      InvalidateRect(h, NULL, FALSE);
      return 0;
    case WM_CLOSE:
      hooks_off();
      popup_leaving = 1;
      if (tray_hwnd) SetTimer(tray_hwnd, WB_HIDE_TIMER, 400, NULL);
      {
        char json[96];
        snprintf(json, sizeof json, "{\"do\":\"dismissed\",\"by\":\"close\",\"seq\":%d}", grab_seq);
        wb_tell(json, NULL, 0);
      }
      return 0;
    case WM_QUERYENDSESSION:
      return TRUE;
    case WM_ENDSESSION:
      if (wp) wb_quit();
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
void wb_next_clear(void) { mb_app_next_clear(); }

int32_t wb_popup_own(int32_t wid) {
  HWND first = (HWND)mb_app_hwnd_of(0);
  if (first) {
    LONG_PTR ex0 = GetWindowLongPtrW(first, GWL_EXSTYLE);
    SetWindowLongPtrW(first, GWL_EXSTYLE, (ex0 & ~(LONG_PTR)WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW);
    ShowWindow(first, SW_HIDE);
    if (tray_hwnd) PostMessageW(tray_hwnd, WM_WB_HIDE, 0, 0);
  }
  HWND h = (HWND)mb_app_hwnd_of(wid);
  if (!h) return 0;
  popup_wid = wid;
  LONG_PTR ex = GetWindowLongPtrW(h, GWL_EXSTYLE);
  ex &= ~(LONG_PTR)WS_EX_APPWINDOW;
  ex |= WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST;
  SetWindowLongPtrW(h, GWL_EXSTYLE, ex);
  DWM_WINDOW_CORNER_PREFERENCE corner = DWMWCP_DONOTROUND;
  DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof corner);
  COLORREF no_border = 0xFFFFFFFEu;  // DWMWA_COLOR_NONE
  DwmSetWindowAttribute(h, 34 /* DWMWA_BORDER_COLOR */, &no_border, sizeof no_border);
  BOOL no = TRUE;
  DwmSetWindowAttribute(h, DWMWA_TRANSITIONS_FORCEDISABLED, &no, sizeof no);
  SetWindowSubclass(h, popup_proc, 1, 0);
  // (its first frame drawn out of the screens' reach, its card made and laid out with it, so the first popup is
  // measured as every other is; hidden once that frame is drawn: {"do":"built"}, wb_popup_hide)
  SetWindowPos(h, HWND_TOPMOST, -32000, -32000, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  return 1;
}

// The popup's card made (its first frame): told back as {"do":"built"}, between frames.
void wb_post_built(void) { wb_tell("{\"do\":\"built\"}", NULL, 0); }

// The monitor nearest (x, y) (the screen's pixels): "left,top,right,bottom,dpi" of its work area.
moonbit_bytes_t wb_monitor_at(int32_t x, int32_t y) {
  POINT p = {x, y};
  HMONITOR mon = MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {sizeof mi};
  GetMonitorInfoW(mon, &mi);
  UINT dx = 96, dy = 96;
  if (FAILED(GetDpiForMonitor(mon, MDT_EFFECTIVE_DPI, &dx, &dy))) dx = 96;
  char s[96];
  snprintf(s, sizeof s, "%ld,%ld,%ld,%ld,%u", mi.rcWork.left, mi.rcWork.top, mi.rcWork.right, mi.rcWork.bottom, dx);
  return wb_text(s);
}

// The popup's window at x, y, w by h (the screen's pixels), its card inset by l, t, r, b within it (the shadow's margin),
// over the others, shown without the keyboard: kept out of sight (DWM's cloak) for its first frames, so what it showed
// last time is never seen before what it shows now.
void wb_popup_place(int32_t x, int32_t y, int32_t w, int32_t h, int32_t l, int32_t t, int32_t r, int32_t b) {
  HWND hw = popup_hwnd();
  if (!hw) return;
  int was = popup_up && !popup_leaving;
  popup_leaving = 0;
  if (!was) {
    BOOL on = TRUE;
    DwmSetWindowAttribute(hw, DWMWA_CLOAK, &on, sizeof on);
  }
  if (tray_hwnd) KillTimer(tray_hwnd, WB_HIDE_TIMER);
  popup_inset[0] = l;
  popup_inset[1] = t;
  popup_inset[2] = r;
  popup_inset[3] = b;
  SetWindowPos(hw, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
  InvalidateRect(hw, NULL, FALSE);
  popup_up = 1;
  if (!was && tray_hwnd) SetTimer(tray_hwnd, WB_UNCLOAK_TIMER, 40, NULL);
}

// How the popup stands: "visible V cloaked C rect x,y,w,h" (for the log).
moonbit_bytes_t wb_popup_state(void) {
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
  return wb_text(s);
}

// ---- the popup dragged ----
//
// A press on the card (not on its button) and the pointer moved: the window follows the pointer, by our own SetWindowPos
// (not the system's move loop, which would activate it and take the keyboard from the program the words were read in).

static POINT drag_from;
static RECT drag_rect;

void wb_drag_begin(void) {
  HWND h = popup_hwnd();
  if (!h) return;
  GetCursorPos(&drag_from);
  GetWindowRect(h, &drag_rect);
}

void wb_drag_move(void) {
  HWND h = popup_hwnd();
  if (!h) return;
  POINT p;
  GetCursorPos(&p);
  SetWindowPos(h, NULL, drag_rect.left + (p.x - drag_from.x), drag_rect.top + (p.y - drag_from.y), 0, 0,
               SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

// ---- files, the log, the environment ----

static wchar_t data_dir[MAX_PATH * 2];

// The folder of the settings, the cache and the log (%APPDATA%\WindowsBob, or BOB_DATA_DIR), made.
moonbit_bytes_t wb_data_dir(void) {
  if (!data_dir[0]) {
    DWORD n = GetEnvironmentVariableW(L"BOB_DATA_DIR", data_dir, MAX_PATH);
    if (!n || n >= MAX_PATH) {
      data_dir[0] = 0;
      wchar_t *p = NULL;
      if (SUCCEEDED(SHGetKnownFolderPath(&FOLDERID_RoamingAppData, 0, NULL, &p))) {
        _snwprintf(data_dir, MAX_PATH * 2 - 1, L"%ls\\WindowsBob", p);
        CoTaskMemFree(p);
      }
    }
    if (data_dir[0]) CreateDirectoryW(data_dir, NULL);
  }
  return wb_utf8_bytes(data_dir);
}

moonbit_bytes_t wb_read_file(moonbit_bytes_t path) {
  wchar_t *w = wb_wide_of(path);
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
int32_t wb_write_file(moonbit_bytes_t path, moonbit_bytes_t data) {
  wchar_t *w = wb_wide_of(path);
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

int32_t wb_delete_file(moonbit_bytes_t path) {
  wchar_t *w = wb_wide_of(path);
  if (!w) return 0;
  int ok = DeleteFileW(w) ? 1 : 0;
  free(w);
  return ok;
}

// A line in the log (bob.log in the data folder), its local time before it; begun anew past 1 MB. The app never
// writes what was read or translated there, nor a key: only what happened and how long it took.
void wb_log(moonbit_bytes_t line) {
  static wchar_t path[MAX_PATH * 2];
  if (!path[0]) {
    moonbit_bytes_t d = wb_data_dir();
    (void)d;
    if (!data_dir[0]) return;
    _snwprintf(path, MAX_PATH * 2 - 1, L"%ls\\bob.log", data_dir);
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
// starting Bob again). "" where there is none.
moonbit_bytes_t wb_env(moonbit_bytes_t name) {
  wchar_t *w = wb_wide_of(name);
  if (!w || !w[0]) {
    free(w);
    return moonbit_make_bytes(0, 0);
  }
  wchar_t buf[2048];
  DWORD n = GetEnvironmentVariableW(w, buf, 2048);
  if (n > 0 && n < 2048) {
    free(w);
    return wb_utf8_bytes(buf);
  }
  DWORD type = 0, size = sizeof buf - sizeof(wchar_t);
  LONG r = RegGetValueW(HKEY_CURRENT_USER, L"Environment", w, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND, &type,
                        buf, &size);
  free(w);
  if (r != ERROR_SUCCESS) return moonbit_make_bytes(0, 0);
  buf[size / sizeof(wchar_t) < 2047 ? size / sizeof(wchar_t) : 2047] = 0;
  return wb_utf8_bytes(buf);
}

// A file opened in Notepad (the settings: plain JSON).
void wb_edit_file(moonbit_bytes_t path) {
  wchar_t *w = wb_wide_of(path);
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
void wb_open(moonbit_bytes_t what) {
  wchar_t *w = wb_wide_of(what);
  if (!w) return;
  ShellExecuteW(NULL, L"open", w, NULL, NULL, SW_SHOWNORMAL);
  free(w);
}

// The run's arguments after the program's name, one a line (UTF-8).
moonbit_bytes_t wb_args(void) {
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
  moonbit_bytes_t b = wb_bytes(out, out ? len : 0);
  free(out);
  return b;
}

// Text written to the console (or the file it was redirected to), as is: for --selftest and --smoke.
void wb_print(moonbit_bytes_t text) {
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
    wchar_t *w = wb_wide_n((const char *)text, n);
    if (w) {
      WriteConsoleW(o, w, (DWORD)wcslen(w), &put, NULL);
      free(w);
    }
  } else {
    WriteFile(o, text, (DWORD)n, &put, NULL);
  }
}

// The clipboard's text (UTF-8, "" none): the icon's 翻译剪贴板, asked by the person.
moonbit_bytes_t wb_clipboard_text(void) {
  moonbit_bytes_t out = NULL;
  for (int i = 0; i < 20 && !OpenClipboard(tray_hwnd); i++) Sleep(10);
  HANDLE d = GetClipboardData(CF_UNICODETEXT);
  const wchar_t *w = d ? (const wchar_t *)GlobalLock(d) : NULL;
  if (w) {
    out = wb_utf8_bytes(w);
    GlobalUnlock(d);
  }
  CloseClipboard();
  return out ? out : moonbit_make_bytes(0, 0);
}

// Words to translate, told back as a second run's are (WM_COPYDATA): {"do":"text","x":…,"y":…} with them beside.
void wb_post_text(moonbit_bytes_t text) {
  POINT p;
  GetCursorPos(&p);
  char json[128];
  snprintf(json, sizeof json, "{\"do\":\"text\",\"x\":%ld,\"y\":%ld}", p.x, p.y);
  wb_tell(json, (const uint8_t *)text, (size_t)Moonbit_array_length(text));
}

void wb_post_ready(void) { wb_tell("{\"do\":\"ready\"}", NULL, 0); }

// The pointer on the screen: "x,y" (pixels).
moonbit_bytes_t wb_cursor(void) {
  POINT p;
  GetCursorPos(&p);
  char s[48];
  snprintf(s, sizeof s, "%ld,%ld", p.x, p.y);
  return wb_text(s);
}

// ---- starting with Windows (HKCU's Run, the value WindowsBob alone) ----

#define RUN_KEY L"Software\\Microsoft\\Windows\\CurrentVersion\\Run"

int32_t wb_autostart(void) {
  HKEY k;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, RUN_KEY, 0, KEY_READ, &k) != ERROR_SUCCESS) return 0;
  DWORD type = 0, size = 0;
  LONG r = RegQueryValueExW(k, L"WindowsBob", NULL, &type, NULL, &size);
  RegCloseKey(k);
  return r == ERROR_SUCCESS && size > 0;
}

int32_t wb_set_autostart(int32_t on) {
  HKEY k;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, RUN_KEY, 0, KEY_SET_VALUE, &k) != ERROR_SUCCESS) return 0;
  LONG r;
  if (on) {
    wchar_t exe[MAX_PATH], v[MAX_PATH + 4];
    GetModuleFileNameW(NULL, exe, MAX_PATH);
    _snwprintf(v, MAX_PATH + 3, L"\"%ls\"", exe);
    v[MAX_PATH + 3] = 0;
    r = RegSetValueExW(k, L"WindowsBob", 0, REG_SZ, (const BYTE *)v, (DWORD)((wcslen(v) + 1) * sizeof(wchar_t)));
  } else {
    r = RegDeleteValueW(k, L"WindowsBob");
    if (r == ERROR_FILE_NOT_FOUND) r = ERROR_SUCCESS;
  }
  RegCloseKey(k);
  return r == ERROR_SUCCESS;
}

// ---- the end ----

void wb_exit(int32_t code) {
  fflush(stdout);
  ExitProcess((UINT)code);
}

void wb_quit(void) {
  hooks_off();
  if (hotkey_on && tray_hwnd) UnregisterHotKey(tray_hwnd, WB_HOTKEY_ID);
  tray_gone();
  fflush(stdout);
  TerminateProcess(GetCurrentProcess(), 0);
  ExitProcess(0);
}
