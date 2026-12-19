#!/bin/bash
set -euo pipefail
[[ $(uname -sm) == "Linux aarch64" ]] || { echo "Build inside an ARM64 Linux builder" >&2; exit 1; }
root=$(cd "$(dirname "$0")/../.." && pwd)
out=$root/dist/niri
work=${NIRI_BUILD_DIR:-$root/.build/niri-glass}
mkdir -p "$out" "$work"
cd "$work"

checkout() {
  local name=$1 repo=$2 rev=$3
  if [[ ! -d $name/.git ]]; then
    git init -q "$name"
  fi
  if ! git -C "$name" cat-file -e "$rev^{commit}" 2>/dev/null; then
    git -C "$name" fetch --depth 1 "https://github.com/$repo.git" "$rev"
  fi
  git -C "$name" checkout -q --detach "$rev"
}

checkout niri YaLTeR/niri 49fc6117fd6c043adaa2ead316b82db5ed735d36
checkout glass zaroutt/Niri-glass 72ee16331994b43a9460b713b828a218a023a857
cp -R glass/src glass/niri-config niri/
cd niri
cargo build --locked --release --bin niri
target/release/niri validate -c "$root/guest/package/try-omarchy/files/usr/share/try-omarchy/niri/config.kdl"
install -m 0755 target/release/niri "$out/niri-glass"
