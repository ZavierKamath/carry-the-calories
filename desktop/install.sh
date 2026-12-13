#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

cargo build --release --locked -j "${CARGO_BUILD_JOBS:-4}"
prefix="$HOME/.local"
install -Dm755 target/release/carry "$prefix/lib/carry/carry"
install -Dm755 launch.sh "$prefix/bin/carry"
install -Dm644 carry.desktop "$prefix/share/applications/carry.desktop"
install -Dm644 ../iphone/Icon.png "$prefix/share/icons/hicolor/1024x1024/apps/carry.png"

if command -v omarchy >/dev/null; then
  omarchy plugin validate "$PWD/zav.carry"
  plugin="$HOME/.config/omarchy/plugins/zav.carry"
  for file in i18n/en.json BarWidget.qml manifest.json; do
    install -Dm644 "zav.carry/$file" "$plugin/$file"
  done
  # Wait for discovery before asking the live shell to place a new plugin.
  omarchy-shell shell reloadPlugins >/dev/null
  for _ in {1..20}; do
    if omarchy plugin list | grep -q '^zav\.carry '; then break; fi
    sleep 0.1
  done
  omarchy bar put zav.carry --before omarchy.clock
fi
