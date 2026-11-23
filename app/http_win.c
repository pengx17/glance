// HTTPS for the translation services (WinHTTP: the system's TLS and its proxy settings), each request on a thread of its
// own, its answer told the app: {"do":"http","id":N,"status":S,"err":"…","ms":T} with the body beside (status 0 and err
// where no answer came: "timeout", "dns", "connect", "tls", "net-<code>"). gl_http_now does the same and waits for it
// (the command line's --smoke). Nothing of a request (its headers carry a key where a service takes one) is written
// anywhere.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winhttp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"

#pragma comment(lib, "winhttp.lib")

void gl_tell(const char *json, const uint8_t *bytes, size_t n);
wchar_t *gl_wide_n(const char *utf8, int n);
double gl_now_ms(void);

#ifndef WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
#define WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY 4
#endif
#ifndef WINHTTP_OPTION_DECOMPRESSION
#define WINHTTP_OPTION_DECOMPRESSION 118
#define WINHTTP_DECOMPRESSION_FLAG_ALL 3
#endif

#define BODY_MOST (8 * 1024 * 1024)

typedef struct {
  int id;
  int timeout;
  int stream;  // an answer of 200 told as it comes, {"do":"http-chunk"} a piece (server-sent events), not kept
  char *method, *url, *headers;
  uint8_t *body;
  size_t body_n;
  // what came back
  int status;
  char err[32];
  uint8_t *got;
  size_t got_n;
  double ms;
} Req;

static char *dup_bytes(moonbit_bytes_t b, size_t *n) {
  size_t len = (size_t)Moonbit_array_length(b);
  char *p = (char *)malloc(len + 1);
  if (!p) return NULL;
  memcpy(p, b, len);
  p[len] = 0;
  if (n) *n = len;
  return p;
}

static void req_free(Req *r) {
  free(r->method);
  free(r->url);
  free(r->headers);
  free(r->body);
  free(r->got);
  free(r);
}

static void set_err(Req *r, DWORD e) {
  switch (e) {
    case ERROR_WINHTTP_TIMEOUT: snprintf(r->err, sizeof r->err, "timeout"); break;
    case ERROR_WINHTTP_NAME_NOT_RESOLVED: snprintf(r->err, sizeof r->err, "dns"); break;
    case ERROR_WINHTTP_CANNOT_CONNECT:
    case ERROR_WINHTTP_CONNECTION_ERROR: snprintf(r->err, sizeof r->err, "connect"); break;
    case ERROR_WINHTTP_SECURE_FAILURE: snprintf(r->err, sizeof r->err, "tls"); break;
    default: snprintf(r->err, sizeof r->err, "net-%lu", (unsigned long)e); break;
  }
}

static void run(Req *r) {
  double t0 = gl_now_ms();
  HINTERNET s = NULL, c = NULL, q = NULL;
  wchar_t *url = gl_wide_n(r->url, -1), *method = gl_wide_n(r->method, -1);
  wchar_t *headers = r->headers && r->headers[0] ? gl_wide_n(r->headers, -1) : NULL;
  r->status = 0;
  if (!url || !method) {
    snprintf(r->err, sizeof r->err, "memory");
    goto done;
  }
  URL_COMPONENTS u;
  memset(&u, 0, sizeof u);
  u.dwStructSize = sizeof u;
  // (pointers into `url` itself: the host copied out by its length, the path running on with its query to the end)
  u.dwHostNameLength = (DWORD)-1;
  u.dwUrlPathLength = (DWORD)-1;
  u.dwExtraInfoLength = (DWORD)-1;
  if (!WinHttpCrackUrl(url, 0, 0, &u) || !u.lpszHostName || u.dwHostNameLength >= 256) {
    snprintf(r->err, sizeof r->err, "bad-url");
    goto done;
  }
  wchar_t host[256];
  memcpy(host, u.lpszHostName, u.dwHostNameLength * sizeof(wchar_t));
  host[u.dwHostNameLength] = 0;
  const wchar_t *path = u.lpszUrlPath && u.dwUrlPathLength ? u.lpszUrlPath : L"/";
  s = WinHttpOpen(L"Mozilla/5.0 (Windows NT 10.0; Win64; x64) Glance/0.1", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                  WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
  if (!s)
    s = WinHttpOpen(L"Mozilla/5.0 (Windows NT 10.0; Win64; x64) Glance/0.1", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                    WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
  if (!s) {
    set_err(r, GetLastError());
    goto done;
  }
  int t = r->timeout > 0 ? r->timeout : 10000;
  WinHttpSetTimeouts(s, t, t, t, t);
  DWORD dec = WINHTTP_DECOMPRESSION_FLAG_ALL;
  WinHttpSetOption(s, WINHTTP_OPTION_DECOMPRESSION, &dec, sizeof dec);
  c = WinHttpConnect(s, host, u.nPort, 0);
  if (!c) {
    set_err(r, GetLastError());
    goto done;
  }
  q = WinHttpOpenRequest(c, method, path, NULL, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
                         u.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0);
  if (!q) {
    set_err(r, GetLastError());
    goto done;
  }
  if (!WinHttpSendRequest(q, headers ? headers : WINHTTP_NO_ADDITIONAL_HEADERS, headers ? (DWORD)-1L : 0,
                          r->body_n ? r->body : WINHTTP_NO_REQUEST_DATA, (DWORD)r->body_n, (DWORD)r->body_n, 0) ||
      !WinHttpReceiveResponse(q, NULL)) {
    set_err(r, GetLastError());
    goto done;
  }
  DWORD code = 0, sz = sizeof code;
  WinHttpQueryHeaders(q, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &code, &sz,
                      WINHTTP_NO_HEADER_INDEX);
  size_t cap = 16384;
  r->got = (uint8_t *)malloc(cap);
  r->got_n = 0;
  for (;;) {
    DWORD avail = 0;
    if (!WinHttpQueryDataAvailable(q, &avail)) {
      set_err(r, GetLastError());
      goto done;
    }
    if (!avail) break;
    if (r->got_n + avail > BODY_MOST) {
      snprintf(r->err, sizeof r->err, "too-big");
      goto done;
    }
    if (r->got_n + avail > cap) {
      while (r->got_n + avail > cap) cap *= 2;
      uint8_t *g = (uint8_t *)realloc(r->got, cap);
      if (!g) {
        snprintf(r->err, sizeof r->err, "memory");
        goto done;
      }
      r->got = g;
    }
    DWORD read = 0;
    if (!WinHttpReadData(q, r->got + r->got_n, avail, &read)) {
      set_err(r, GetLastError());
      goto done;
    }
    if (!read) break;
    if (r->stream && code == 200) {
      // (told as it comes, then let go of: the next piece read where this one was)
      char json[96];
      snprintf(json, sizeof json, "{\"do\":\"http-chunk\",\"id\":%d}", r->id);
      gl_tell(json, r->got, read);
      continue;
    }
    r->got_n += read;
  }
  r->status = (int)code;
done:
  if (q) WinHttpCloseHandle(q);
  if (c) WinHttpCloseHandle(c);
  if (s) WinHttpCloseHandle(s);
  free(url);
  free(method);
  free(headers);
  r->ms = gl_now_ms() - t0;
}

static Req *req_of(int32_t id, moonbit_bytes_t method, moonbit_bytes_t url, moonbit_bytes_t headers, moonbit_bytes_t body,
                   int32_t timeout_ms, int32_t stream) {
  Req *r = (Req *)calloc(1, sizeof(Req));
  if (!r) return NULL;
  r->id = id;
  r->timeout = timeout_ms;
  r->stream = stream;
  r->method = dup_bytes(method, NULL);
  r->url = dup_bytes(url, NULL);
  r->headers = dup_bytes(headers, NULL);
  r->body = (uint8_t *)dup_bytes(body, &r->body_n);
  return r;
}

static void told(Req *r) {
  char json[160];
  snprintf(json, sizeof json, "{\"do\":\"http\",\"id\":%d,\"status\":%d,\"err\":\"%s\",\"ms\":%d}", r->id, r->status,
           r->err, (int)r->ms);
  gl_tell(json, r->got, r->status ? r->got_n : 0);
}

static DWORD WINAPI http_main(void *arg) {
  Req *r = (Req *)arg;
  run(r);
  told(r);
  req_free(r);
  return 0;
}

// A request begun (`headers`: "Name: value" lines, CRLF between): its answer told on "gl" as said above; `stream`: an
// answer of 200 told in pieces as it comes ({"do":"http-chunk"}), then {"do":"http"} with no body.
void gl_http(int32_t id, moonbit_bytes_t method, moonbit_bytes_t url, moonbit_bytes_t headers, moonbit_bytes_t body,
             int32_t timeout_ms, int32_t stream) {
  Req *r = req_of(id, method, url, headers, body, timeout_ms, stream);
  if (!r) return;
  HANDLE t = CreateThread(NULL, 0, http_main, r, 0, NULL);
  if (!t) {
    snprintf(r->err, sizeof r->err, "thread");
    told(r);
    req_free(r);
    return;
  }
  CloseHandle(t);
}

// The same, waited for: "status err ms\n" then the body.
moonbit_bytes_t gl_http_now(moonbit_bytes_t method, moonbit_bytes_t url, moonbit_bytes_t headers, moonbit_bytes_t body,
                            int32_t timeout_ms) {
  Req *r = req_of(0, method, url, headers, body, timeout_ms, 0);
  if (!r) return moonbit_make_bytes(0, 0);
  run(r);
  char head[96];
  int hn = snprintf(head, sizeof head, "%d %s %d\n", r->status, r->err[0] ? r->err : "-", (int)r->ms);
  size_t bn = r->status ? r->got_n : 0;
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)(hn + bn), 0);
  memcpy(out, head, (size_t)hn);
  if (bn) memcpy(out + hn, r->got, bn);
  req_free(r);
  return out;
}
