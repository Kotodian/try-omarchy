#!/bin/bash
set -euo pipefail

prefix=${1:?Homebrew prefix required}
runtime=${2:?runtime directory required}
loader=$prefix/opt/vulkan-loader
driver=$prefix/opt/molten-vk
library=libMoltenVK.dylib
manifest=MoltenVK_icd.json
if [[ -n ${OMARCHY_KOSMICKRISP_PREFIX:-} ]]; then
  driver=$OMARCHY_KOSMICKRISP_PREFIX
  library=libvulkan_kosmickrisp.dylib
  manifest=kosmickrisp_icd.json
  source_manifest=$driver/share/vulkan/icd.d/$manifest
  install -m 0644 "$driver/LICENSE" "$runtime/KosmicKrisp-LICENSE.txt"
else
  source_manifest=$driver/etc/vulkan/icd.d/$manifest
  install -m 0644 "$driver/LICENSE" "$runtime/MoltenVK-LICENSE.txt"
fi

install -m 0755 "$loader/lib/libvulkan.1.dylib" "$runtime/lib/"
install -m 0755 "$driver/lib/$library" "$runtime/lib/"
install -m 0644 "$loader/LICENSE.txt" "$runtime/Vulkan-Loader-LICENSE.txt"
python3 - "$source_manifest" "$runtime/$manifest" "$library" <<'PY'
import json
from pathlib import Path
import sys

manifest = json.loads(Path(sys.argv[1]).read_text())
manifest["ICD"]["library_path"] = "./lib/" + sys.argv[3]
Path(sys.argv[2]).write_text(json.dumps(manifest, indent=2) + "\n")
PY
