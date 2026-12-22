#!/usr/bin/env bash
# Install or update Loop on a server (Linux or macOS), from the newest public release.
#   curl -fsSL https://loop.prismaple.com/install | bash
# Loop's settings and sessions live in ~/.config/Loop and are never touched here.
# LOOP_DIR (default ~/loop) picks the folder; LOOP_NO_SERVICE=1 skips starting it.
set -euo pipefail
DIR="${LOOP_DIR:-$HOME/loop}"
say() { printf '%s\n' "$*"; }
need() { command -v "$1" >/dev/null || { say "Loop needs $1. $2"; exit 1; }; }
need node "Install Node 22 or newer: https://nodejs.org"
need npm "It comes with Node."
need curl "sudo apt install curl"
need tar "sudo apt install tar"
[ "$(node -p 'process.versions.node.split(".")[0]')" -ge 22 ] || { say "Loop needs Node 22 or newer (this is $(node -v))."; exit 1; }

say "Asking for the newest Loop…"
URL=$(curl -fsSL -H 'User-Agent: loop-install' https://loop.prismaple.com/api/public/release 2>/dev/null \
  | grep -o '"url":"[^"]*loop-server-[^"]*\.tar\.gz"' | head -1 | sed 's/.*"\(https[^"]*\)"/\1/' || true)
[ -n "$URL" ] || URL=$(curl -fsSL -H 'User-Agent: loop-install' https://api.github.com/repos/gursewak8427/loop/releases/latest \
  | grep -o '"browser_download_url": *"[^"]*loop-server-[^"]*\.tar\.gz"' | head -1 | sed 's/.*"\(https[^"]*\)"/\1/')
[ -n "$URL" ] || { say "The newest release has no server package yet. Try again later."; exit 1; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
say "Downloading ${URL##*/}…"
curl -fSL --retry 3 -o "$TMP/loop.tgz" "$URL"
mkdir "$TMP/new"; tar -xzf "$TMP/loop.tgz" -C "$TMP/new"

if [ -d "$DIR/.git" ]; then
  # an old git install (the repo holds releases only now): keep it aside, its data is not in it
  mv "$DIR" "$DIR.old-$(date +%Y%m%d%H%M%S)"
fi
mkdir -p "$DIR"
for f in bin src assets package.json package-lock.json LICENSE; do
  rm -rf "${DIR:?}/$f"
  [ -e "$TMP/new/$f" ] && cp -R "$TMP/new/$f" "$DIR/$f"
done

say "Installing what it needs…"
(cd "$DIR" && npm ci --no-audit --no-fund --loglevel=error)
node "$DIR/bin/loop.js" setup
export PATH="$HOME/.local/bin:$PATH"

if [ -z "${LOOP_NO_SERVICE:-}" ]; then
  if command -v systemctl >/dev/null && systemctl --user is-active -q loop 2>/dev/null; then
    systemctl --user restart loop && say "Loop restarted."
  else
    node "$DIR/bin/loop.js" service install
  fi
fi
say ""
say "Loop $(node -p "require('$DIR/package.json').version") is installed in $DIR."
say "Next: loop login   (then open loop.prismaple.com and pick this machine)"
say "Later: loop update  (takes the newest release)"
case "$(uname -s)" in Linux) say "Ubuntu needs, once: sudo apt install xvfb libnss3 libatk1.0-0t64 libatk-bridge2.0-0t64 libgtk-3-0t64 libgbm1 libasound2t64 libxss1 libxshmfence1";; esac
