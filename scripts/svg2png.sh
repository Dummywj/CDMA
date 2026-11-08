#!/usr/bin/env bash
# Render SVG sources under docs/pic/ to same-name PNG (2x scale) for Markdown docs.
# Usage: scripts/svg2png.sh [file.svg ...]   (no args: all docs/pic/*.svg)
set -euo pipefail
cd "$(dirname "$0")/.."
CHROME=${CHROME:-google-chrome}
files=("$@")
[ ${#files[@]} -eq 0 ] && files=(docs/pic/*.svg)
for svg in "${files[@]}"; do
  vb=$(grep -o 'viewBox="[^"]*"' "$svg" | head -1 | tr -d '"' | cut -d= -f2)
  w=$(echo "$vb" | awk '{printf "%d", $3+0.5}'); h=$(echo "$vb" | awk '{printf "%d", $4+0.5}')
  png="${svg%.svg}.png"
  # Wrap in HTML so SVGs with absolute width/height (e.g. MATLAB mm units) fit the viewBox size.
  html=$(mktemp --suffix=.html)
  printf '<html><body style="margin:0"><img src="file://%s" style="display:block;width:%spx;height:%spx"></body></html>' \
    "$PWD/$svg" "$w" "$h" > "$html"
  timeout 60 "$CHROME" --headless --disable-gpu --no-sandbox --hide-scrollbars \
    --force-device-scale-factor=2 --window-size="$w,$h" \
    --screenshot="$PWD/$png" "file://$html" >/dev/null 2>&1
  rm -f "$html"
  echo "$svg -> $png (${w}x${h})"
done
