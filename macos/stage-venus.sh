#!/bin/bash
set -euo pipefail

prefix=${1:?Homebrew prefix required}
runtime=${2:?runtime directory required}
loader=$prefix/opt/vulkan-loader
driver=$prefix/opt/molten-vk

install -m 0755 "$loader/lib/libvulkan.1.dylib" "$runtime/lib/"
install -m 0755 "$driver/lib/libMoltenVK.dylib" "$runtime/lib/"
install -m 0644 "$loader/LICENSE.txt" "$runtime/Vulkan-Loader-LICENSE.txt"
install -m 0644 "$driver/LICENSE" "$runtime/MoltenVK-LICENSE.txt"
python3 - "$driver/etc/vulkan/icd.d/MoltenVK_icd.json" "$runtime/MoltenVK_icd.json" <<'PY'
import json
from pathlib import Path
import sys

manifest = json.loads(Path(sys.argv[1]).read_text())
manifest["ICD"]["library_path"] = "./lib/libMoltenVK.dylib"
Path(sys.argv[2]).write_text(json.dumps(manifest, indent=2) + "\n")
PY
