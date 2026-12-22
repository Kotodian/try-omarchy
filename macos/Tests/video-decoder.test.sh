#!/bin/bash
set -euo pipefail
decoder="$PWD/.build/video/omarchy-video"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
"${decoder%/*}/test-surface"
[[ ! -e .try-video.reply && ! -e .try-surface.partial ]]
if env -u TRY_VIDEO_PORT "$decoder" --surface </dev/null; then exit 1; fi
printf 'invalid' > bad.mp4
if "$decoder" < bad.mp4 > output; then exit 1; fi
[[ ! -s output ]]
dd if=/dev/zero of=bad.mp4 bs=512 count=1 2>/dev/null
if "$decoder" < bad.mp4 > output; then exit 1; fi
[[ ! -s output ]]
ln -s bad.mp4 .try-video.request
"$decoder" "$work" &
pid=$!
sleep 2
kill "$pid"
wait "$pid" || [[ $? == 143 ]]
[[ -L .try-video.request && ! -e .try-video.reply ]]
