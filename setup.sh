#!/bin/bash
# setup.sh - one command to set up and run the iPod touch 5 diagnostics
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/timcook1234876/ipod-diags/main/setup.sh)"
#
# Installs only what's missing. On macOS Catalina that's MacPorts and
# libimobiledevice. On newer versions it's Homebrew, libimobiledevice and Apple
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
MACPORTS_URL="https://github.com/macports/macports-base/releases/download/v2.12.7/MacPorts-2.12.7-10.15-Catalina.pkg"
MACPORTS_SHA="f3c881950d46e59db235117942cf74df6949e0b0b0a6cc938dcf2fba2a55cf72"
PATH="$PATH:/opt/local/bin"

step() { printf '\n==> %s\n' "$1"; }
note() { printf '    %s\n' "$1"; }
die()  { printf '\nStopped: %s\n' "$1" >&2; exit 1; }

has_tools() { command -v idevicediagnostics >/dev/null 2>&1; }

# mac_at_least MAJOR MINOR
mac_at_least() {
  local v major minor
  v=$(sw_vers -productVersion)
  major=$(printf '%s' "$v" | cut -d. -f1)
  minor=$(printf '%s.0' "$v" | cut -d. -f2)
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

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

ipod_connected() {
  local cfg u
  if cfg=$(find_cfgutil) && "$cfg" --format JSON list 2>/dev/null | grep -q 'iPod5,1'; then return 0; fi
  for u in $(idevice_id -l 2>/dev/null); do
    [ "$(ideviceinfo -s -u "$u" -k ProductType 2>/dev/null)" = "iPod5,1" ] && return 0
  done
  return 1
}

# Homebrew and the current Apple Configurator don't run on Catalina. MacPorts
# does, and libimobiledevice can read everything without Configurator.
install_catalina() {
  local port=/opt/local/bin/port pkg
  if has_tools; then step "libimobiledevice is already installed"; return; fi
  if [ ! -x "$port" ]; then
    step "Installing MacPorts for Catalina (it asks for your Mac password)"
    pkg=$(mktemp -d "$HOME/.macports-setup.XXXXXX") || die "couldn't make a temporary folder."
    curl -fL "$MACPORTS_URL" -o "$pkg/MacPorts.pkg" || { rm -rf "$pkg"; die "couldn't download MacPorts."; }
    if [ "$(shasum -a 256 "$pkg/MacPorts.pkg" | cut -d' ' -f1)" != "$MACPORTS_SHA" ]; then
      rm -rf "$pkg"; die "the MacPorts download didn't match its checksum, so it wasn't installed."
    fi
    sudo installer -pkg "$pkg/MacPorts.pkg" -target / || { rm -rf "$pkg"; die "MacPorts didn't install."; }
    rm -rf "$pkg"
  fi
  step "Installing libimobiledevice (this can take a few minutes)"
  sudo "$port" -N -b install libimobiledevice \
    || die "libimobiledevice didn't install. Run this, finish the window it opens, then run setup again:  xcode-select --install"
  hash -r
  has_tools || die "libimobiledevice installed, but its tools weren't found in /opt/local/bin."
}

install_modern() {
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
  elif has_tools && ! mac_at_least 15 7; then
    step "Skipping Apple Configurator (it needs macOS 15.7, and this works without it)"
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

}

# main runs last, so a half-finished download can't do anything.
main() {
  [ "$(uname)" = "Darwin" ] || die "this only works on a Mac."
  [ "$(id -u)" -ne 0 ] || die "run this without sudo. It asks for your password if it needs it."
  mac_at_least 10 15 || die "this needs macOS Catalina (10.15) or later."
  if mac_at_least 11 0; then install_modern; else install_catalina; fi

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
    until ipod_connected; do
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
