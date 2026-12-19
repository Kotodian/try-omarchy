#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd -P)
revision=c3d4571baa171bbab761008e3561b4fb02241ac9
patch=$root/macos/patches/kosmickrisp-polygon-mode.patch
work=$root/.build/kosmickrisp
prefix=$work/install
mkdir -p "$work"
cd "$work"
if ! git -C mesa cat-file -e "$revision^{commit}" 2>/dev/null; then
  git init -q mesa
  git -C mesa fetch --depth=1 https://gitlab.freedesktop.org/mesa/mesa.git "$revision"
fi

id=$(shasum -a 256 "$patch" | cut -c1-12)
source_dir=src-$revision-$id
build_dir=build-$revision-$id
if [[ ! -d $source_dir ]]; then
  stage=$(mktemp -d "$work/source.XXXXXXXX")
  git -C mesa archive "$revision" | tar -xf - -C "$stage"
  patch -d "$stage" -p1 -f -i "$patch"
  mv "$stage" "$source_dir"
fi
[[ ${1:-} != --prepare-only ]] || exit 0

meson setup "$build_dir" "$source_dir" --prefix="$prefix" --buildtype=release \
  -Dplatforms=macos -Dvulkan-drivers=kosmickrisp -Dgallium-drivers= \
  -Dopengl=false -Dzstd=disabled -Dllvm=enabled -Dshared-llvm=enabled \
  -Dxmlconfig=disabled --prefer-static
meson compile -C "$build_dir" -j "${JOBS:-6}"
driver=$build_dir/src/kosmickrisp/vulkan
mkdir -p "$prefix/lib" "$prefix/share/vulkan/icd.d"
install -m755 "$driver/libvulkan_kosmickrisp.dylib" "$prefix/lib/"
install -m644 "$driver/kosmickrisp_mesa_icd.aarch64.json" "$prefix/share/vulkan/icd.d/kosmickrisp_icd.json"
cat "$source_dir/docs/license.rst" "$source_dir/licenses/MIT" >"$prefix/LICENSE"
