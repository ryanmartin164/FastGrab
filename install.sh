#!/bin/bash
# Installs or updates FastGrab on a Mac. Paste this into Terminal:
#
#   curl -fsSL https://raw.githubusercontent.com/ryanmartin164/FastGrab/main/install.sh | bash
#
# It downloads the latest release, puts FastGrab.app in /Applications (or ~/Applications when
# /Applications is not writable), and opens it. Run it again any time to update.
#
# For testing: FASTGRAB_ZIP_URL points it at another zip (a file:// URL works), FASTGRAB_APP_DIR
# picks the folder, and FASTGRAB_NO_LAUNCH=1 skips quitting and opening the app.

main() {
  set -euo pipefail

  local zip_url="${FASTGRAB_ZIP_URL:-https://github.com/ryanmartin164/FastGrab/releases/latest/download/FastGrab-Mac.zip}"

  if [ "$(uname -s)" != "Darwin" ]; then
    echo "This installer is for macOS. On Windows, see https://github.com/ryanmartin164/FastGrab" >&2
    exit 1
  fi
  local major
  major="$(sw_vers -productVersion | cut -d. -f1)"
  if [ "$major" -lt 15 ]; then
    echo "FastGrab needs macOS 15 or later. This Mac has $(sw_vers -productVersion)." >&2
    exit 1
  fi

  local dest="${FASTGRAB_APP_DIR:-}"
  if [ -z "$dest" ]; then
    if [ -w /Applications ]; then dest=/Applications; else dest="$HOME/Applications"; fi
  fi
  mkdir -p "$dest"

  local tmp
  tmp="$(mktemp -d)"
  # Expand $tmp now: it is local to main and gone by the time the trap runs.
  trap "rm -rf '$tmp'" EXIT

  echo "Downloading FastGrab..."
  curl -fsSL "$zip_url" -o "$tmp/FastGrab-Mac.zip"
  ditto -x -k "$tmp/FastGrab-Mac.zip" "$tmp/unzipped"
  local app="$tmp/unzipped/FastGrab/FastGrab.app"
  if [ ! -d "$app" ]; then
    echo "The download did not contain FastGrab.app. Nothing was changed." >&2
    exit 1
  fi
  local version
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"

  if [ -z "${FASTGRAB_NO_LAUNCH:-}" ] && pgrep -x FastGrab >/dev/null; then
    echo "Quitting the running copy..."
    pkill -x FastGrab || true
    sleep 1
  fi

  rm -rf "$dest/FastGrab.app"
  ditto "$app" "$dest/FastGrab.app"
  # The app is not notarized by Apple. Files fetched with curl carry no quarantine flag, but clear
  # it anyway so macOS opens the app without the "could not verify" box.
  xattr -dr com.apple.quarantine "$dest/FastGrab.app" 2>/dev/null || true

  echo "Installed FastGrab $version in $dest."
  if [ -z "${FASTGRAB_NO_LAUNCH:-}" ]; then
    open "$dest/FastGrab.app"
    echo
    echo "FastGrab is in the menu bar at the top of the screen. Press Shift+Command+9 to take a screenshot."
    echo "The first time, macOS asks for Screen Recording permission. Turn FastGrab on under"
    echo "System Settings > Privacy & Security > Screen & System Audio Recording, then quit FastGrab"
    echo "from its menu bar icon and open it again."
  fi
}

main "$@"
