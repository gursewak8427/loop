#!/usr/bin/env bash
# Install or update Loop on a server (Linux or macOS), from the newest public release.
#   curl -fsSL https://loop.prismaple.com/install | bash
# Loop's settings and sessions live in ~/.config/Loop and are never touched here.
# LOOP_DIR (default ~/loop) picks the folder; LOOP_NO_SERVICE=1 skips starting it;
# LOOP_NO_APT=1 leaves the system's packages alone; LOOP_PACKAGE=<file> installs
# from a server package already on this machine.
set -euo pipefail
DIR="${LOOP_DIR:-$HOME/loop}"
say() { printf '%s\n' "$*"; }
need() { command -v "$1" >/dev/null || { say "Loop needs $1. $2"; exit 1; }; }
need node "Install Node 22 or newer: https://nodejs.org"
need npm "It comes with Node."
need curl "sudo apt install curl"
need tar "sudo apt install tar"
[ "$(node -p 'process.versions.node.split(".")[0]')" -ge 22 ] || { say "Loop needs Node 22 or newer (this is $(node -v))."; exit 1; }

# A slow command, its output kept in a file, with the seconds shown going by so
# the install never looks stuck (23 Dec: npm ran silent for minutes in a live setup).
#   slow "what it is doing" <log file> command...
slow() {
  local label=$1 log=$2 t=0 pid
  shift 2
  "$@" >"$log" 2>&1 &
  pid=$!
  [ -t 1 ] || printf '%s ' "$label"
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1
    t=$((t + 1))
    if [ -t 1 ]; then printf '\r%s %ss ' "$label" "$t"; elif [ $((t % 5)) -eq 0 ]; then printf '.'; fi
  done
  if wait "$pid"; then
    if [ -t 1 ]; then printf '\r%s done in %ss\n' "$label" "$t"; else printf ' done in %ss\n' "$t"; fi
  else
    printf '\n'
    return 1
  fi
}

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
if [ -n "${LOOP_PACKAGE:-}" ]; then
  URL="$LOOP_PACKAGE"
else
  URL=$(curl -fsSL -H 'User-Agent: loop-install' https://loop.prismaple.com/api/public/release 2>/dev/null \
    | grep -o '"url":"[^"]*loop-server-[^"]*\.tar\.gz"' | head -1 | sed 's/.*"\(https[^"]*\)"/\1/' || true)
  [ -n "$URL" ] || URL=$(curl -fsSL -H 'User-Agent: loop-install' https://api.github.com/repos/gursewak8427/loop/releases/latest \
    | grep -o '"browser_download_url": *"[^"]*loop-server-[^"]*\.tar\.gz"' | head -1 | sed 's/.*"\(https[^"]*\)"/\1/')
  [ -n "$URL" ] || { say "The newest release has no server package yet. Try again later."; exit 1; }
fi
VER=${URL##*/loop-server-}; VER=${VER%.tar.gz}

say "1/4 Downloading Loop $VER"
if [ -n "${LOOP_PACKAGE:-}" ]; then cp "$LOOP_PACKAGE" "$TMP/loop.tgz"; else curl -fSL --retry 3 --progress-bar -o "$TMP/loop.tgz" "$URL"; fi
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

deps() { cd "$DIR" && npm ci --no-audit --no-fund --loglevel=error; }
slow "2/4 Installing (about 90 seconds)…" "$TMP/npm.log" deps || { tail -n 20 "$TMP/npm.log"; say "The install stopped. Run the same line again; if it stops again, the lines above say why."; exit 1; }

say "3/4 Starting Loop"
LOOP_SHELL_PATH="$PATH"; export LOOP_SHELL_PATH
node "$DIR/bin/loop.js" setup >/dev/null
export PATH="$HOME/.local/bin:$PATH"
LOOP="loop"; command -v loop >/dev/null 2>&1 && case ":$LOOP_SHELL_PATH:" in *":$(dirname "$(command -v loop)"):"*) ;; *) LOOP="~/.local/bin/loop";; esac

# A server has no screen: Loop needs one in memory (Xvfb) and the libraries a
# window is drawn with. Added here when that takes no password; said as the next step when it does.
FIRST=""
if [ "$(uname -s)" = Linux ] && [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
  if ! command -v Xvfb >/dev/null || ldd "$DIR/node_modules/electron/dist/electron" 2>/dev/null | grep -q 'not found'; then
    PKGS="xvfb libnss3 libgbm1 libxss1 libxshmfence1"
    for p in libatk1.0-0 libatk-bridge2.0-0 libgtk-3-0 libasound2; do
      # Ubuntu 24.04 renamed these
      if apt-cache show "${p}t64" >/dev/null 2>&1; then PKGS="$PKGS ${p}t64"; else PKGS="$PKGS $p"; fi
    done
    SUDO=""; [ "$(id -u)" = 0 ] || SUDO="sudo"
    pkgs() { $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q $PKGS || { $SUDO apt-get update -q && $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q $PKGS; }; }
    if [ -z "${LOOP_NO_APT:-}" ] && command -v apt-get >/dev/null && { [ -z "$SUDO" ] || sudo -n true 2>/dev/null; } \
      && slow "    Adding the screen a server needs…" "$TMP/apt.log" pkgs; then :; else FIRST="sudo apt install -y $PKGS"; fi
  fi
fi

RUNNING=""
if [ -z "${LOOP_NO_SERVICE:-}" ] && [ -z "$FIRST" ]; then
  L() { node "$DIR/bin/loop.js" "$@" >>"$TMP/start.log" 2>&1; }
  begin() {
    if command -v systemctl >/dev/null && systemctl --user is-active -q loop 2>/dev/null; then
      systemctl --user restart loop || true
    else
      # started by hand before: it stops, so the new files are the ones that run (never the desktop app)
      if ! node "$DIR/bin/loop.js" status 2>/dev/null | grep -q "desktop app"; then L stop || true; fi
      if ! L service install; then
        # no systemd for this user (su, a container): it runs in the background instead
        L service remove || true
      fi
    fi
    L start # waits until Loop answers
  }
  if slow "    Waiting for Loop to answer…" "$TMP/begin.log" begin; then RUNNING=1; fi
fi

say "4/4 Done. Loop $(node -p "require('$DIR/package.json').version") is installed in $DIR."
if [ -n "$FIRST" ]; then
  say "Next, once: $FIRST"
  say "      then: $LOOP service install"
elif [ -n "${LOOP_NO_SERVICE:-}" ]; then
  say "Next: $LOOP start"
elif [ -z "$RUNNING" ]; then
  tail -n 5 "$TMP/start.log" 2>/dev/null || true
  say "Loop did not start. Next: $LOOP start   ($LOOP logs shows why)"
else
  # one step, said by Loop itself; a release from before "loop next" has the line after it
  if OUT=$(node "$DIR/bin/loop.js" next 2>/dev/null); then say "$OUT"; else say "Next: $LOOP login   (it prints a link: open it in any browser and sign in)"; fi
fi
