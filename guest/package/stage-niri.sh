#!/bin/bash
# Run on ARM64 Linux with the signed Arch packages in pacman's cache.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${1:?patched GAMUT checkout}
out=${2:?output directory}
cache=${3:-/var/cache/pacman/pkg}
mkdir -p "$out/packages"
install -m755 "$src/gamut" "$out/gamut"
strings "$out/gamut" | grep -F '.local/share/gamut/video-cache.py' >/dev/null
strings "$out/gamut" | grep -F 'tryomarchy[.]angle=1' >/dev/null
install -m644 "${NIRI_WALLPAPER:?provide the default wallpaper PNG}" "$out/default.png"
install -m644 "$src/LICENSE" "$out/GAMUT-LICENSE"
while read -r hash path; do
  [[ $path == packages/* ]] || continue
  install -m644 "$cache/${path##*/}" "$out/$path"
done <"$here/niri-offline.sha256"
(cd "$out" && sha256sum -c "$here/niri-offline.sha256")
