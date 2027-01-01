#!/bin/bash
# setup.sh - one command to set up and run the iPod touch 5 diagnostics
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/timcook1234876/ipod-diags/main/setup.sh)"
#
# Installs only what's missing: Homebrew, libimobiledevice and Apple
# Configurator. Then it downloads ipod-diags.sh to ~/ipod-diags, waits for the
# iPod, runs it and opens the report. Safe to run again: finished steps are
# skipped.
#
# Options for ipod-diags.sh go after --, for example:  ... -- -s 60

set -u

REPO="timcook1234876/ipod-diags"
RAW="https://raw.githubusercontent.com/$REPO/main"
DIR="$HOME/ipod-diags"
APP_ID=1037126344
APP_WAIT=1800     # seconds to wait for a manual App Store install
IPOD_WAIT=600     # seconds to wait for the iPod

step() { printf '\n==> %s\n' "$1"; }
note() { printf '    %s\n' "$1"; }
die()  { printf '\nStopped: %s\n' "$1" >&2; exit 1; }

find_brew() {
  local b
  for b in "$(command -v brew 2>/dev/null)" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -n "$b" ] && [ -x "$b" ]; then printf '%s' "$b"; return 0; fi
  done
  return 1
}

find_cfgutil() {
  local c
  for c in "/Applications/Apple Configurator.app/Contents/MacOS/cfgutil" \
           "/Applications/Apple Configurator 2.app/Contents/MacOS/cfgutil" \
           "$(command -v cfgutil 2>/dev/null)"; do
    if [ -n "$c" ] && [ -x "$c" ]; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

# Everything is inside main so a half-finished download can't run.
main() {
  [ "$(uname)" = "Darwin" ] || die "this only works on a Mac."
  [ "$(id -u)" -ne 0 ] || die "run this without sudo. It asks for your password if it needs it."

  # ---------- Homebrew ----------
  local brew="" cfg="" waited=0
  if brew=$(find_brew); then
    step "Homebrew is already installed"
  elif command -v idevicediagnostics >/dev/null 2>&1 && find_cfgutil >/dev/null; then
    brew=""   # nothing left for it to install
  else
    step "Installing Homebrew (it asks for your Mac password)"
    local installer
    installer=$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh) \
      || die "couldn't download Homebrew. Check your internet connection."
    if sudo -v && NONINTERACTIVE=1 /bin/bash -c "$installer"; then
      brew=$(find_brew) || brew=""
    fi
    [ -n "$brew" ] || note "Homebrew didn't install. Carrying on without battery wear and crash logs."
  fi
  [ -n "$brew" ] && eval "$("$brew" shellenv)"

  # ---------- libimobiledevice (battery wear and crash logs) ----------
  if command -v idevicediagnostics >/dev/null 2>&1; then
    step "libimobiledevice is already installed"
  elif [ -n "$brew" ]; then
    step "Installing libimobiledevice"
    "$brew" install libimobiledevice \
      || note "That didn't install. Carrying on without battery wear and crash logs."
  fi

  # ---------- Apple Configurator ----------
  if cfg=$(find_cfgutil); then
    step "Apple Configurator is already installed"
  else
    step "Installing Apple Configurator from the App Store"
    if [ -n "$brew" ]; then
      command -v mas >/dev/null 2>&1 || "$brew" install mas
      command -v mas >/dev/null 2>&1 && mas get "$APP_ID"
    fi
    if ! cfg=$(find_cfgutil); then
      note "The App Store needs you for this one: click Get, then Install."
      note "This carries on by itself once it's installed."
      open "macappstore://apps.apple.com/app/id$APP_ID"
      while ! cfg=$(find_cfgutil); do
        [ "$waited" -lt "$APP_WAIT" ] || die "Apple Configurator still isn't installed. Install it, then run this again."
        sleep 5; waited=$((waited + 5))
      done
      sleep 5   # let the App Store finish copying
    fi
    note "Opening it once. Accept the license if it asks."
    open -a "Apple Configurator" || true
  fi

  # ---------- the diagnostics script ----------
  step "Downloading ipod-diags.sh to $DIR"
  mkdir -p "$DIR" || die "couldn't create $DIR"
  local tmp="$DIR/.ipod-diags.download"
  curl -fsSL "$RAW/ipod-diags.sh" -o "$tmp" || { rm -f "$tmp"; die "couldn't download ipod-diags.sh."; }
  # Only replace a working copy with a complete one.
  if tail -n 1 "$tmp" | grep -q 'Saved in:' && /bin/bash -n "$tmp"; then mv -f "$tmp" "$DIR/ipod-diags.sh"
  else rm -f "$tmp"; die "the download was damaged. Run this again."; fi

  # ---------- wait for the iPod ----------
  local any=0 a
  for a in "$@"; do
    case "$a" in
      -h) exec /bin/bash "$DIR/ipod-diags.sh" -h ;;
      -a) any=1 ;;
    esac
  done
  if [ "$any" -eq 0 ]; then
    step "Plug in the iPod, unlock it, and tap Trust if it asks"
    local end=$((SECONDS + IPOD_WAIT))
    until "$cfg" --format JSON list 2>/dev/null | grep -q 'iPod5,1'; do
      [ "$SECONDS" -lt "$end" ] || die "no 5th gen iPod touch showed up. Plug it in, then run: bash ~/ipod-diags/ipod-diags.sh"
      sleep 3
    done
  fi

  step "Running diagnostics"
  /bin/bash "$DIR/ipod-diags.sh" "$@"
  local rc=$?
  printf '\nNext time, just run:  bash ~/ipod-diags/ipod-diags.sh\n'
  return $rc
}

main "$@"
