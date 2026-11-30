#!/bin/zsh
# Sets up what install-devices.sh needs to reach an iPad or iPhone on another network, over
# Tailscale: builds Xcode Tailscale Bridge (github.com/petejkim/xcode-tailscale-bridge, MIT) at
# the one commit that was read before it was let run here, and has it take down the pairing
# record of every paired device on this network. Nothing stays running: install-devices.sh starts
# the bridge for an install and stops it after.
#
# Run it with the devices awake on the Mac's own Wi-Fi; again for a new device, after pairing one
# anew, or with .build gone. A device goes by its name in Tailscale, which the bridge guesses from
# its own; name the ones it can't (`tailscale status` lists them):
#
#   scripts/setup-bridge.sh ["<device name or udid>=<tailscale name>" ...]
set -euo pipefail
cd "$(dirname "$0")/.."

SOURCE=https://github.com/petejkim/xcode-tailscale-bridge.git
# Read the diff before moving this on.
COMMIT=31db1f19200384306d8743125f000595cf8b1cd4
DIR=.build/xcode-tailscale-bridge
RECORDS=~/Library/Application\ Support/XcodeTailscaleBridge

if [[ ! -d "$DIR/.git" ]]; then
  git init -q "$DIR"
  git -C "$DIR" remote add origin "$SOURCE"
fi
if [[ "$(git -C "$DIR" rev-parse -q --verify HEAD 2>/dev/null || true)" != "$COMMIT" ]]; then
  git -C "$DIR" fetch -q --depth 1 origin "$COMMIT"
  git -C "$DIR" checkout -q --force "$COMMIT"
fi
swift build --package-path "$DIR" -c release -q

# The records hold what a device shows to be known by this Mac: for this user only.
mkdir -p "$RECORDS"
chmod 700 "$RECORDS"
"$DIR/.build/release/XcodeTailscaleBridge" --capture 2>/dev/null

python3 - "$RECORDS/devices.json" "$@" <<'PY'
import json, os, sys
path, names = sys.argv[1], dict(argument.rsplit("=", 1) for argument in sys.argv[2:])
devices = json.load(open(path)) if os.path.exists(path) else []
for device in devices:
    for key in (device["udid"], device["name"]):
        if key in names:
            # Another node than the one first seen under the old name.
            device["tailscale"] = names.pop(key)
            device.pop("tailscaleNodeID", None)
with open(path + ".new", "w") as f:
    json.dump(devices, f, indent=2, ensure_ascii=False, sort_keys=True)
os.replace(path + ".new", path)
for device in devices:
    print("%s: %s in Tailscale" % (device["name"], device["tailscale"]))
if names:
    sys.exit("No record of: " + ", ".join(names))
PY
