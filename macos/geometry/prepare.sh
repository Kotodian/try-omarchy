#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
revisions=third_party/MoltenVK/ExternalRevisions
dest=.build/geometry/check
mkdir -p "$dest"
copy_source() {
    local repo=$1 path=$2
    shift 2
    local revision cache
    revision=$(cat "$revisions/${repo}_repo_revision")
    [[ $revision =~ ^[0-9a-f]{40}$ ]]
    cache=".build/geometry/$repo"
    if ! git -C "$cache" cat-file -e "$revision^{commit}" 2>/dev/null; then
        git init -q "$cache"
        git -C "$cache" fetch -q --depth=1 "https://github.com/KhronosGroup/$repo.git" "$revision"
    fi
    mkdir -p "$dest/$path"
    git -C "$cache" archive "$revision" -- "$@" | tar -xf - -C "$dest/$path"
}
copy_source SPIRV-Cross cross '*.hpp' '*.h' 'spirv_*.cpp'
copy_source Vulkan-Headers . include/vulkan include/vk_video
cp macos/geometry/{Makefile,*.cpp,*.c,*.geom,*.vert,*.frag} "$dest/"
