// Glance's Windows side (src/platform.pion says what each call is): what is the
// system's and nothing of the UI. The one run per person, the notification area's icon and its menu, the global
// shortcut, the popup (invar's transparent child window: no frame, not on the taskbar, over the others, never taking
// the keyboard), the hooks that close it (Escape, a click outside it), the settings' files, the log, starting with
// Windows.
//
// What happens outside the frames (the shortcut, the icon's menu, the popup dismissed, a selection read, an HTTP answer)
// is told the app on its channel "gl" (mb_post -> ui::on_message_said) as JSON, with bytes beside where there are some.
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

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "comctl32.lib")
#pragma comment(lib, "shcore.lib")

// (invar's Windows host, linked in the same program — zero local patches)
extern void mb_post(const char *channel, const char *json, size_t len, const uint8_t *bytes, size_t blen);
extern void *mb_app_hwnd_of(int wid);
extern void mb_app_next_clear(void);
extern void mb_render_set_atlas_size(int size);

// (grab_win.cpp: the selection read on a thread of its own)
int gl_grab_begin(int id, int x, int y);

// ---- small things (also grab_win.cpp's and http_win.c's) ----

void gl_tell(const char *json, const uint8_t *bytes, size_t n) { mb_post("gl", json, strlen(json), bytes, n); }

static char *gl_dup_str(const char *s, size_t n) {
  char *out = (char *)malloc(n + 1);
  if (!out) return NULL;
  if (n > 0 && s) memcpy(out, s, n);
  out[n] = '\0';
  return out;
}

static char *gl_text(const char *s) { return gl_dup_str(s ? s : "", s ? strlen(s) : 0); }

// UTF-8 (`n` bytes, or up to a NUL where n < 0) as UTF-16, malloc'd.
wchar_t *gl_wide_n(const char *utf8, int n) {
  if (!utf8 || n == 0) {
    wchar_t *empty = (wchar_t *)calloc(1, sizeof(wchar_t));
    return empty;
  }
  int w = MultiByteToWideChar(CP_UTF8, 0, utf8, n, NULL, 0);
  wchar_t *out = (wchar_t *)malloc(sizeof(wchar_t) * (size_t)(w + 1));
  if (!out) return NULL;
  if (w > 0) MultiByteToWideChar(CP_UTF8, 0, utf8, n, out, w);
  out[w > 0 ? w : 0] = 0;
  return out;
}

static wchar_t *gl_wide_slice(const char *s, int64_t len) {
  int n = (int)(len > 0 ? len : 0);
  while (n > 0 && s[n - 1] == 0) n--;
  return gl_wide_n(s, n);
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

static char *gl_utf8_cstr(const wchar_t *w) {
  int n = 0;
  char *u = gl_utf8_n(w, -1, &n);
  return u ? u : gl_text("");
}

double gl_now_ms(void) {
  static LARGE_INTEGER f;
  LARGE_INTEGER t;
  if (!f.QuadPart) QueryPerformanceFrequency(&f);
  QueryPerformanceCounter(&t);
  return (double)t.QuadPart * 1000.0 / (double)f.QuadPart;
}

// ---- one run, the icon, the shortcut ----

#define GL_CLASS L"Glance.Tray"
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
void gl_tray_tip(const char *text, int64_t len) {
  wchar_t *w = gl_wide_slice(text, len);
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

void gl_set_menu(const char *s, int64_t len) {
  for (int i = 0; i < menu_n; i++) free(menu_words[i]);
  menu_n = 0;
  int n = (int)(len > 0 ? len : 0);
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

static int popup_up;
static HANDLE hook_thread;
static DWORD hook_thread_id;
static volatile LONG session_on;

static int popup_wid;
static int popup_inset[4];
static int popup_leaving;
static int popup_dragged;
static HWND popup_hwnd(void) { return popup_wid > 0 ? (HWND)mb_app_hwnd_of(popup_wid) : NULL; }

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

#define GROW_MS 150.0
static int grow_on;
static RECT grow_from, grow_to;
static LARGE_INTEGER grow_t0, grow_freq;

static void grow_put(const RECT *r) {
  HWND hw = popup_hwnd();
  if (hw) SetWindowPos(hw, NULL, r->left, r->top, r->right - r->left, r->bottom - r->top, SWP_NOACTIVATE | SWP_NOZORDER);
}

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

void gl_popup_hide(void) { popup_hide_now(); }

void gl_session_end(void) {
  popup_hide_now();
  hooks_off();
}

void gl_session_begin(void) { hooks_on(); }

static void translate_asked(void) {
  POINT p;
  GetCursorPos(&p);
  grab_seq++;
  hooks_on();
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
    case WM_GL_AGAIN:
      if (wp == 1) gl_tell("{\"do\":\"menu\",\"item\":\"config\"}", NULL, 0);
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
        case NIN_BALLOONUSERCLICK: gl_tell("{\"do\":\"menu\",\"item\":\"config\"}", NULL, 0); break;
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

static wchar_t gl_class[96] = L"Glance.Tray";
static wchar_t gl_mutex[96] = L"Local\\Glance.OneRun";
static int gl_test_mode;

static void gl_init_identity(void) {
  wchar_t id[64] = {0};
  DWORD n = GetEnvironmentVariableW(L"GLANCE_TEST_ID", id, 64);
  if (n > 0 && n < 64) {
    gl_test_mode = 1;
    _snwprintf(gl_class, 95, L"Glance.Tray.%ls", id);
    _snwprintf(gl_mutex, 95, L"Local\\Glance.OneRun.%ls", id);
  }
}

static void tray_window_made(void) {
  if (tray_hwnd) return;
  WNDCLASSEXW wc = {sizeof wc};
  wc.lpfnWndProc = tray_proc;
  wc.hInstance = GetModuleHandleW(NULL);
  wc.lpszClassName = gl_class;
  RegisterClassExW(&wc);
  tray_hwnd = CreateWindowExW(WS_EX_TOOLWINDOW, gl_class, L"Glance", WS_POPUP, 0, 0, 0, 0, NULL, NULL, wc.hInstance, NULL);
}

int32_t gl_start(int32_t again, const char *text, int64_t text_len) {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  gl_init_identity();
  // Use a compact 1024x1024 glyph atlas (1 MB vs 16 MB) via upstream invar host API — zero local patches.
  mb_render_set_atlas_size(1024);
  one_run = CreateMutexW(NULL, TRUE, gl_mutex);
  if (one_run && GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND other = FindWindowW(gl_class, NULL);
    if (other) {
      DWORD pid = 0;
      GetWindowThreadProcessId(other, &pid);
      AllowSetForegroundWindow(pid);
      int n = (int)(text_len > 0 ? text_len : 0);
      if (n > 0 && text) {
        COPYDATASTRUCT cd = {GL_TEXT_COPY, (DWORD)n, (PVOID)text};
        SendMessageW(other, WM_COPYDATA, 0, (LPARAM)&cd);
      } else {
        PostMessageW(other, WM_GL_AGAIN, (WPARAM)again, 0);
      }
    }
    return 0;
  }
  tray_window_made();
  if (!_wgetenv(L"MBUI_SHADERS")) {
    wchar_t local[MAX_PATH] = {0}, dir[MAX_PATH * 2] = {0};
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    if (n > 0 && n < MAX_PATH - 40) {
      _snwprintf(dir, MAX_PATH * 2 - 1, L"%ls\\Glance", local);
      CreateDirectoryW(dir, NULL);
      wcscat_s(dir, MAX_PATH * 2, L"\\shaders");
      CreateDirectoryW(dir, NULL);
      _wputenv_s(L"MBUI_SHADERS", dir);
    }
  }
  taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
  ChangeWindowMessageFilterEx(tray_hwnd, taskbar_created, MSGFLT_ALLOW, NULL);
  ChangeWindowMessageFilterEx(tray_hwnd, WM_COPYDATA, MSGFLT_ALLOW, NULL);
  if (!gl_test_mode) {
    tray_put();
    atexit(tray_gone);
  }
  return 1;
}

int32_t gl_tray_on(void) { return tray_on; }

int32_t gl_hotkey(int32_t mods, int32_t vk) {
  if (gl_test_mode) return 1;
  if (!tray_hwnd) return 0;
  if (hotkey_on) UnregisterHotKey(tray_hwnd, GL_HOTKEY_ID);
  hotkey_on = 0;
  if (vk == 0) return 1;
  hotkey_on = RegisterHotKey(tray_hwnd, GL_HOTKEY_ID, (UINT)mods | MOD_NOREPEAT, (UINT)vk) ? 1 : 0;
  return hotkey_on;
}

void gl_tray_note(const char *title, int64_t title_len, const char *text, int64_t text_len) {
  if (!tray_on) return;
  NOTIFYICONDATAW n = tray;
  n.uFlags = NIF_INFO;
  n.dwInfoFlags = NIIF_INFO;
  wchar_t *t = gl_wide_slice(title, title_len), *b = gl_wide_slice(text, text_len);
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
      return MA_NOACTIVATE;
    case WM_DPICHANGED:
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

void gl_next_clear(void) { mb_app_next_clear(); }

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
  SetWindowPos(h, HWND_TOPMOST, -32000, -32000, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  return acr ? 1 : 2;
}

void gl_post_built(void) { gl_tell("{\"do\":\"built\"}", NULL, 0); }

char *gl_monitor_at(int32_t x, int32_t y) {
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

void gl_popup_place(int32_t x, int32_t y, int32_t w, int32_t h, int32_t l, int32_t t, int32_t r, int32_t b) {
  HWND hw = popup_hwnd();
  if (!hw) return;
  int was = popup_up && !popup_leaving;
  popup_leaving = 0;
  if (tray_hwnd) KillTimer(tray_hwnd, GL_HIDE_TIMER);
  popup_inset[0] = l;
  popup_inset[1] = t;
  popup_inset[2] = r;
  popup_inset[3] = b;
  if (!was) {
    grow_stop(0);
    popup_dragged = 0;
    SetWindowPos(hw, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
  } else {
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
  if (!was) gl_tell("{\"do\":\"shown\"}", NULL, 0);
}

char *gl_popup_state(void) {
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

static POINT drag_from;
static RECT drag_rect;

void gl_drag_begin(void) {
  HWND h = popup_hwnd();
  if (!h) return;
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
  grow_stop(1);
  SetWindowPos(h, NULL, drag_rect.left + (p.x - drag_from.x), drag_rect.top + (p.y - drag_from.y), 0, 0,
               SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

// ---- files, the log, the environment ----

static wchar_t data_dir[MAX_PATH * 2];

char *gl_data_dir(void) {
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
  return gl_utf8_cstr(data_dir);
}

char *gl_read_file(const char *path, int64_t path_len) {
  wchar_t *w = gl_wide_slice(path, path_len);
  if (!w) return gl_text("");
  HANDLE f = CreateFileW(w, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
  free(w);
  if (f == INVALID_HANDLE_VALUE) return gl_text("");
  LARGE_INTEGER sz;
  if (!GetFileSizeEx(f, &sz) || sz.QuadPart <= 0 || sz.QuadPart > 64 * 1024 * 1024) {
    CloseHandle(f);
    return gl_text("");
  }
  char *b = (char *)malloc((size_t)sz.QuadPart + 1);
  if (!b) {
    CloseHandle(f);
    return gl_text("");
  }
  DWORD got = 0;
  ReadFile(f, b, (DWORD)sz.QuadPart, &got, NULL);
  CloseHandle(f);
  b[got] = '\0';
  return b;
}

int32_t gl_write_file(const char *path, int64_t path_len, const char *data, int64_t data_len) {
  wchar_t *w = gl_wide_slice(path, path_len);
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
    DWORD n = (DWORD)(data_len > 0 ? data_len : 0);
    ok = WriteFile(f, data, n, &put, NULL) && put == n;
    CloseHandle(f);
    if (ok) ok = MoveFileExW(tmp, w, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) ? 1 : 0;
    if (!ok) DeleteFileW(tmp);
  }
  free(tmp);
  free(w);
  return ok;
}

int32_t gl_delete_file(const char *path, int64_t path_len) {
  wchar_t *w = gl_wide_slice(path, path_len);
  if (!w) return 0;
  int ok = DeleteFileW(w) ? 1 : 0;
  free(w);
  return ok;
}

void gl_log(const char *line, int64_t line_len) {
  static wchar_t path[MAX_PATH * 2];
  if (!path[0]) {
    char *d = gl_data_dir();
    free(d);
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
  int ll = (int)(line_len > 0 ? line_len : 0);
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

char *gl_env(const char *name, int64_t name_len) {
  wchar_t *w = gl_wide_slice(name, name_len);
  if (!w || !w[0]) {
    free(w);
    return gl_text("");
  }
  wchar_t buf[2048];
  DWORD n = GetEnvironmentVariableW(w, buf, 2048);
  if (n > 0 && n < 2048) {
    free(w);
    return gl_utf8_cstr(buf);
  }
  DWORD type = 0, size = sizeof buf - sizeof(wchar_t);
  LONG r = RegGetValueW(HKEY_CURRENT_USER, L"Environment", w, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND, &type,
                        buf, &size);
  free(w);
  if (r != ERROR_SUCCESS) return gl_text("");
  buf[size / sizeof(wchar_t) < 2047 ? size / sizeof(wchar_t) : 2047] = 0;
  return gl_utf8_cstr(buf);
}

void gl_edit_file(const char *path, int64_t path_len) {
  wchar_t *w = gl_wide_slice(path, path_len);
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

void gl_open(const char *what, int64_t what_len) {
  wchar_t *w = gl_wide_slice(what, what_len);
  if (!w) return;
  ShellExecuteW(NULL, L"open", w, NULL, NULL, SW_SHOWNORMAL);
  free(w);
}

char *gl_args(void) {
  int argc = 0;
  LPWSTR *argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) return gl_text("");
  size_t total = 1;
  for (int i = 1; i < argc; i++) total += wcslen(argv[i]) * 3 + 1;
  char *out = (char *)malloc(total + 1);
  size_t len = 0;
  for (int i = 1; out && i < argc; i++) {
    int n = WideCharToMultiByte(CP_UTF8, 0, argv[i], -1, out + len, (int)(total - len), NULL, NULL);
    if (n > 0) len += (size_t)n - 1;
    out[len++] = '\n';
  }
  LocalFree(argv);
  if (!out) return gl_text("");
  out[len] = '\0';
  return out;
}

void gl_print(const char *text, int64_t text_len) {
  static int attached;
  if (!attached) {
    attached = 1;
    if (GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) == FILE_TYPE_UNKNOWN) AttachConsole(ATTACH_PARENT_PROCESS);
  }
  HANDLE o = GetStdHandle(STD_OUTPUT_HANDLE);
  if (!o || o == INVALID_HANDLE_VALUE) return;
  int n = (int)(text_len > 0 ? text_len : 0);
  while (n > 0 && text[n - 1] == 0) n--;
  DWORD put = 0;
  if (GetFileType(o) == FILE_TYPE_CHAR) {
    wchar_t *w = gl_wide_n(text, n);
    if (w) {
      WriteConsoleW(o, w, (DWORD)wcslen(w), &put, NULL);
      free(w);
    }
  } else {
    WriteFile(o, text, (DWORD)n, &put, NULL);
  }
}

char *gl_clipboard_text(void) {
  char *out = NULL;
  for (int i = 0; i < 20 && !OpenClipboard(tray_hwnd); i++) Sleep(10);
  HANDLE d = GetClipboardData(CF_UNICODETEXT);
  const wchar_t *w = d ? (const wchar_t *)GlobalLock(d) : NULL;
  if (w) {
    out = gl_utf8_cstr(w);
    GlobalUnlock(d);
  }
  CloseClipboard();
  return out ? out : gl_text("");
}

void gl_post_text(const char *text, int64_t text_len) {
  POINT p = {0, 0};
  GetCursorPos(&p);
  char json[128];
  snprintf(json, sizeof json, "{\"do\":\"text\",\"x\":%ld,\"y\":%ld}", p.x, p.y);
  gl_tell(json, (const uint8_t *)text, (size_t)(text_len > 0 ? text_len : 0));
}

void gl_post_ready(void) { gl_tell("{\"do\":\"ready\"}", NULL, 0); }

char *gl_cursor(void) {
  POINT p = {0, 0};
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
