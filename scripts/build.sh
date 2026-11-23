#!/bin/bash
# Glance: app/ built as a module of its own beside mbui (deps/stillfail/libs/mbui, at stillfail.lock), with mbui's
# Windows build (libs/mbui/scripts/win.sh, MBUI_APP_MOD), into out/<Debug|Release>/glance.exe. Run in Git Bash inside
# MSVC's environment (scripts/build.ps1 sets it up) with MoonBit on PATH. MODE=debug|release (release by default).
# Every warning is an error (STRICT=0: unused code let through while working).
set -e -o pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE=${MODE:-release}
OUTDIR=$([ "$MODE" = release ] && echo Release || echo Debug)
MBUI="$ROOT/deps/stillfail/libs/mbui"
bash "$ROOT/scripts/fetch-stillfail.sh"

# WebView2's SDK header is part of mbui's host build; taken from a copy already on this machine where one is named
# (MBUI_WEBVIEW2_FROM: a folder holding 1.0.4258.31), else win.sh fetches it from NuGet once.
WV2=1.0.4258.31
if [ -n "${MBUI_WEBVIEW2_FROM:-}" ] && [ ! -f "$MBUI/out/webview2/$WV2/build/native/include/WebView2.h" ] &&
  [ -f "$MBUI_WEBVIEW2_FROM/$WV2/build/native/include/WebView2.h" ]; then
  mkdir -p "$MBUI/out/webview2"
  cp -r "$MBUI_WEBVIEW2_FROM/$WV2" "$MBUI/out/webview2/"
  echo "build.sh: WebView2 SDK copied from $MBUI_WEBVIEW2_FROM"
fi

# The app's module, staged: moon.mod naming mbui, a workspace of it and mbui, app/ as its package src/glance.
MOD="$ROOT/out/mod"
rm -rf "$MOD"
mkdir -p "$MOD/src/glance"
WARN='@a-33-79-29'
[ "${STRICT:-1}" = 1 ] || WARN='@a-33-79-29-1-2-7'
cat > "$MOD/moon.mod" <<EOF
name = "glance"

version = "0.1.0"

source = "src"

preferred_target = "native"

warnings = "$WARN"

import {
  "mbui@0.1.0",
}
EOF
printf 'members = [\n  ".",\n  "%s",\n]\n' "$(cygpath -m "$MBUI")" > "$MOD/moon.work"
cp "$ROOT"/app/* "$MOD/src/glance/"

mkdir -p "$ROOT/out"
RES="$ROOT/out/glance.res"
(cd "$ROOT/assets" && rc.exe -nologo -fo "$(cygpath -w "$RES")" glance.rc)
cd "$MBUI"
# (linked again every time: moon does not see the .res change)
rm -f out/win/app/_build/native/*/build/glance/glance/glance.exe
set +e
MBUI_WIN_RES="$RES" MODE=$MODE MBUI_APP_MOD="$MOD" APP=glance scripts/win.sh build > "$ROOT/out/build-$OUTDIR.log" 2>&1
code=$?
set -e
grep -v "mbc: as is" "$ROOT/out/build-$OUTDIR.log" | grep -E "error|Error|\[E[0-9]+\]|\[W[0-9]+\]|warning C|linked" | grep -v C4530 | head -80 || true
if [ $code -ne 0 ]; then
  echo "build.sh: FAILED ($code), whole log in out/build-$OUTDIR.log"
  exit $code
fi
mkdir -p "$ROOT/out/$OUTDIR"
cp "out/win/app/_build/native/$MODE/build/glance/glance/glance.exe" "$ROOT/out/$OUTDIR/glance.exe"
(cd "$ROOT" && git rev-parse --short HEAD > "out/$OUTDIR/build.txt" 2>/dev/null || true)
echo "build.sh: $ROOT/out/$OUTDIR/glance.exe ($(stat -c %s "$ROOT/out/$OUTDIR/glance.exe") bytes)"
