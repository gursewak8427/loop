#!/usr/bin/env bash
# Builds Loop from source on a Mac and puts Loop.app in ~/Applications.
#
#   git clone https://github.com/gursewak8427/loop.git && cd loop && ./scripts/install-mac.sh
#
# What it does: checks for Node 24 (installs it with nvm if you have nvm),
# installs the dependencies, builds an unsigned Loop.app, copies it to
# ~/Applications and opens it. Nothing outside the repo and ~/Applications
# is touched. Set LOOP_APPS_DIR to put the app somewhere else.
set -euo pipefail

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nError: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "This script is for macOS. On Windows use the installer from Releases; on Linux see CONTRIBUTING.md."

cd "$(dirname "${BASH_SOURCE[0]}")/.."
[ -f package.json ] && grep -q '"productName": "Loop"' package.json || die "Run this from a clone of the Loop repository."

APPS_DIR="${LOOP_APPS_DIR:-$HOME/Applications}"

# ---- Node 24 ----
node_major() { command -v node >/dev/null 2>&1 && node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0; }

if [ "$(node_major)" != "24" ]; then
  # nvm is a shell function, so it has to be loaded first.
  export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
  if [ -s "$NVM_DIR/nvm.sh" ]; then
    say "Node 24 is needed (found $(node_major)). Installing it with nvm"
    # shellcheck disable=SC1091
    . "$NVM_DIR/nvm.sh"
    nvm install 24
    nvm use 24 >/dev/null
  fi
fi
[ "$(node_major)" = "24" ] || die "Loop builds with Node 24. Install it from https://nodejs.org or with nvm (https://github.com/nvm-sh/nvm), then run this again."
say "Using Node $(node -v)"

# ---- Claude Code (warn only: Loop builds fine without it) ----
if command -v claude >/dev/null 2>&1; then
  say "Found Claude Code $(claude --version 2>/dev/null | head -1)"
  say "If it is old, run 'claude update' (Loop needs a recent one for its chat view)"
else
  printf '\nNote: Claude Code was not found on your PATH. Install it from https://docs.anthropic.com/en/docs/claude-code and sign in, or Loop will have nothing to run.\n'
fi

# ---- build ----
say "Installing dependencies (a few minutes the first time)"
npm ci

say "Building Loop.app"
npm run pack:mac

APP="$(find release -maxdepth 2 -name 'Loop.app' -type d | head -1)"
[ -n "$APP" ] || die "The build finished but Loop.app was not found under release/."

# ---- install ----
mkdir -p "$APPS_DIR"
# Only the copy that is about to be replaced is quit, not another Loop.
if pgrep -f "$APPS_DIR/Loop.app/Contents/MacOS/Loop" >/dev/null 2>&1; then
  say "Loop is running from $APPS_DIR; quitting it so the new build can replace it"
  pkill -f "$APPS_DIR/Loop.app/Contents/MacOS/Loop" >/dev/null 2>&1 || true
  sleep 2
fi
rm -rf "$APPS_DIR/Loop.app"
cp -R "$APP" "$APPS_DIR/Loop.app"
# A build you made yourself is not quarantined, but this makes sure of it.
xattr -dr com.apple.quarantine "$APPS_DIR/Loop.app" 2>/dev/null || true

say "Installed to $APPS_DIR/Loop.app"
if [ "${LOOP_NO_OPEN:-}" != "1" ]; then
  open "$APPS_DIR/Loop.app"
fi
