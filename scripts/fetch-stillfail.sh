#!/bin/bash
# mbui (still.fail's libs/mbui) at the commit stillfail.lock names, into deps/stillfail: only that directory, only that
# commit, fetched once (PinShot's fetch-stillfail.sh in its `library` form: no still.fail app module, no design system,
# no private Farview client). Patches in patches/*.patch are applied once over it. STILLFAIL_REPO: another place to
# fetch from (a local clone).
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT="$(tr -d ' \r\n' < "$ROOT/stillfail.lock")"
DIR="$ROOT/deps/stillfail"
REPO="${STILLFAIL_REPO:-https://github.com/AFK-surf/still.fail.git}"
patched() {
  # (a patch changed since it was applied: neither applies nor comes off as it is now, so the tree is taken back to
  # the commit and every patch applied again)
  for p in "$ROOT"/patches/*.patch; do
    [ -f "$p" ] || continue
    if ! git -C "$DIR" apply --check "$p" 2>/dev/null && ! git -C "$DIR" apply --reverse --check "$p" 2>/dev/null; then
      git -C "$DIR" checkout -- .
      break
    fi
  done
  for p in "$ROOT"/patches/*.patch; do
    [ -f "$p" ] || continue
    if git -C "$DIR" apply --check "$p" 2>/dev/null; then
      git -C "$DIR" apply "$p"
      echo "fetch-stillfail.sh: applied $(basename "$p")"
    elif ! git -C "$DIR" apply --reverse --check "$p" 2>/dev/null; then
      echo "fetch-stillfail.sh: $(basename "$p") does not apply to $COMMIT" >&2
      exit 1
    fi
  done
}
if [ -d "$DIR/.git" ] && [ "$(git -C "$DIR" rev-parse HEAD 2>/dev/null)" = "$COMMIT" ]; then
  patched
  exit 0
fi
mkdir -p "$DIR"
if [ ! -d "$DIR/.git" ]; then
  git -C "$DIR" init -q
  git -C "$DIR" remote add origin "$REPO"
fi
git -C "$DIR" sparse-checkout set --no-cone libs/mbui/
git -C "$DIR" remote set-url origin "$REPO"
git -C "$DIR" fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
git -C "$DIR" -c advice.detachedHead=false checkout -q --force FETCH_HEAD
patched
echo "fetch-stillfail.sh: still.fail $COMMIT (libs/mbui)"
