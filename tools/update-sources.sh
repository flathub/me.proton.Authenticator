#!/bin/bash
# Regenerate cargo-sources.json and node-sources.json for a WebClients tag or commit.
#
# Requires git, python3 with pyyaml, flatpak-node-generator on PATH and
# FLATPAK_CARGO_GENERATOR pointing at flatpak-cargo-generator.py.
#
#   tools/update-sources.sh proton-authenticator@1.1.7
set -euo pipefail

ref=${1:?usage: $0 <tag-or-commit>}
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git clone --quiet --filter=blob:none --no-checkout https://github.com/ProtonMail/WebClients.git "$work/src"
git -C "$work/src" sparse-checkout set --no-cone /package.json /pnpm-lock.yaml \
    /applications/authenticator/src-tauri/Cargo.lock
git -C "$work/src" fetch --quiet origin "$ref"
git -C "$work/src" checkout --quiet FETCH_HEAD

# The pnpm-exe archives in the manifest must match upstream's packageManager
want=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["packageManager"].split("@")[1].split("+")[0])' "$work/src/package.json")
have=$(grep -oP '/exe\.linux-(x64|arm64)-\K[\d.]+(?=\.tgz)' "$repo/me.proton.Authenticator.yml" | sort -u | paste -sd ' ')
if [ "$want" != "$have" ]; then
    echo "error: upstream uses pnpm $want but the manifest has $have, update the pnpm-exe archives" >&2
    exit 1
fi

python3 "$repo/tools/prune-lock.py" "$work/src/pnpm-lock.yaml" "$work/pnpm-lock.yaml"
flatpak-node-generator --node-sdk-extension org.freedesktop.Sdk.Extension.node26//26.08 \
    pnpm "$work/pnpm-lock.yaml" --pnpm-store-version v11 -o "$repo/node-sources.json"

# Electron and Playwright downloads come from the root devDependencies and aren't used
python3 - "$repo/node-sources.json" << 'EOF'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
skip = ("flatpak-node/cache/electron", "flatpak-node/cache/ms-playwright")
data = [s for s in data if not s.get("dest", "").startswith(skip)]
with open(path, "w") as f:
    json.dump(data, f, indent=4)
EOF

python3 "${FLATPAK_CARGO_GENERATOR:?}" "$work/src/applications/authenticator/src-tauri/Cargo.lock" \
    -o "$repo/cargo-sources.json"
