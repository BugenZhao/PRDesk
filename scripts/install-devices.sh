#!/bin/zsh
# Builds PR Desk (Release) for the iPad and iPhone once and installs it on every device of mine
# this Mac can reach just now: by cable, or over the network where the devices can see each other
# (at home; an office's Wi-Fi usually keeps them apart). The ones it can't reach are named and
# left as they are. One on another network is reached over Tailscale, if it is online there and
# setup-bridge.sh has been run: a bridge then runs for the install alone, after the devices in
# reach without it are done (it would stand in for those too). Their secrets and data stay: a device is first set up with setup-device.sh,
# which also registers it for the provisioning profile.
#
#   scripts/install-devices.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE=com.bugenzhao.PRDesk.mobile
# The team of this Mac's development certificate; never written into the project. Found by its
# full name: an expired one may come first by "Apple Development".
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
TEAM=$([[ -n "$IDENTITY" ]] && security find-certificate -c "$IDENTITY" -p | openssl x509 -noout -subject -nameopt multiline | awk -F'= ' '/organizationalUnitName/ {print $2; exit}' || true)
[[ -n "$TEAM" ]] || { echo "No Apple Development certificate in the keychain." >&2; exit 1; }

# Which devices, before the build: with none in reach there is nothing to build for.
LIST=$(mktemp)
BRIDGE_PID=""
# The bridge takes back what it announces as it ends: it mustn't outlive the script.
cleanup() {
  [[ -z "$BRIDGE_PID" ]] || { kill "$BRIDGE_PID" && wait "$BRIDGE_PID"; } 2>/dev/null || true
  rm -f "$LIST" "$LIST.tailscale"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
BRIDGE=.build/xcode-tailscale-bridge/.build/release/XcodeTailscaleBridge
RECORDS=~/Library/Application\ Support/XcodeTailscaleBridge/devices.json
TAILSCALE=$(command -v tailscale || echo /Applications/Tailscale.app/Contents/MacOS/Tailscale)
# One line a device: its id, whether it is in reach (yes; tailscale: no, but it takes connections
# there and the bridge knows it; deaf: online there and takes none, as without Wi-Fi; no), its name.
devices() {
  xcrun devicectl list devices -j "$LIST" >/dev/null 2>&1 </dev/null
  { [[ -x "$BRIDGE" && -f "$RECORDS" ]] && TERM=dumb "$TAILSCALE" status --json 2>/dev/null || true; } >"$LIST.tailscale"
  python3 - "$LIST" "$RECORDS" <<'PY'
import json, socket, sys

def read(path):
    try:
        return json.load(open(path))
    except (OSError, ValueError):
        return None

status = read(sys.argv[1] + ".tailscale") or {}
online = {peer.get("DNSName", "").split(".")[0]: peer["TailscaleIPs"][0]
          for peer in (status.get("Peer") or {}).values() if peer.get("Online") and peer.get("TailscaleIPs")}
bridged = {device["udid"]: (online[device["tailscale"]], device["port"])
           for device in read(sys.argv[2]) or [] if device["tailscale"] in online}

def over_tailscale(udid):
    if udid not in bridged:
        return "no"
    try:
        socket.create_connection(bridged[udid], 5).close()
    except OSError:
        return "deaf"
    return "tailscale"

for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware, connection = device.get("hardwareProperties", {}), device.get("connectionProperties", {})
    if hardware.get("reality") != "physical" or hardware.get("platform") != "iOS" or connection.get("pairingState") != "paired":
        continue
    udid = hardware.get("udid", device["identifier"])
    reach = "yes"
    if connection.get("tunnelState") in (None, "unavailable"):
        reach = over_tailscale(udid)
    print("\t".join([udid, reach, device.get("deviceProperties", {}).get("name", "?")]))
PY
}
DEVICES=$(devices)
[[ -n "$DEVICES" ]] || { echo "No paired iPad or iPhone." >&2; exit 1; }
if ! print -r -- "$DEVICES" | awk -F'\t' '$2 == "yes" || $2 == "tailscale"' | grep -q .; then
  print -r -- "$DEVICES" | awk -F'\t' '{print "Not in reach" ($2 == "deaf" ? " (online in Tailscale, but takes no installs: is it on Wi-Fi?)" : "") ": " $3}'
  exit 1
fi

DD=.build/DerivedDataDevice
COMMIT="$(git rev-parse --short=7 HEAD)$(git diff --quiet HEAD -- || echo +)"
tuist generate --no-open >/dev/null
# For any device: the profile Xcode keeps for the team has every device registered with it.
build() {
  xcodebuild -workspace PRDesk.xcworkspace -scheme PRDeskMobile -configuration Release \
    -derivedDataPath "$DD" -destination 'generic/platform=iOS' -allowProvisioningUpdates \
    CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$TEAM" PRDESK_COMMIT="$COMMIT" "$@" build 2>&1 \
    | grep -E 'warning:|error:|BUILD (SUCCEEDED|FAILED)' | grep -v appintents | sort -u
}
# iCloud and pushes, for the hints between devices, need a profile for this app alone, which
# Xcode makes with the account in its settings; without one, built without them, and said so.
if ! build >/dev/null; then
  echo "No provisioning profile with iCloud (is an account signed in to Xcode?): installing without hints between devices." >&2
  # An empty file: an empty setting leaves the target's own in place.
  PLAIN=$(mktemp -d)/plain.entitlements
  plutil -create xml1 "$PLAIN"
  build CODE_SIGN_ENTITLEMENTS="$PLAIN"
  rm -rf "$(dirname "$PLAIN")"
fi
APP="$DD/Build/Products/Release-iphoneos/PRDeskMobile.app"

failed=0
install() {
  xcrun devicectl device install app --device "$1" "$APP" >/dev/null 2>&1 </dev/null
}
# A locked device takes the install and not the launch: the new copy is there when it is opened.
relaunch() {
  if xcrun devicectl device process launch --device "$1" --terminate-existing "$BUNDLE" >/dev/null 2>&1 </dev/null; then
    echo "Installed $COMMIT$3 and relaunched: $2"
  else
    echo "Installed $COMMIT$3 (locked, not relaunched): $2"
  fi
}
print -r -- "$DEVICES" | while IFS=$'\t' read -r id reach name; do
  if [[ "$reach" == "no" ]]; then
    echo "Not in reach, left as it is: $name"
  elif [[ "$reach" == "deaf" ]]; then
    echo "Online in Tailscale, but takes no installs (is it on Wi-Fi?), left as it is: $name"
  elif [[ "$reach" == "yes" ]]; then
    if install "$id"; then relaunch "$id" "$name" ""; else echo "Couldn't install on $name"; failed=1; fi
  fi
done

# In reach now, as seen by this Mac: the bridge takes some seconds to announce a device.
appears() {
  for _ in {1..20}; do
    ! devices | awk -F'\t' -v id="$1" '$1 == id && $2 == "yes"' | grep -q . || return 0
    sleep 2
  done
  return 1
}
# The first connection through a new bridge can miss the port the device picks for it.
install_bridged() {
  appears "$1" || return 1
  for _ in {1..3}; do
    xcrun devicectl device info details --device "$1" --timeout 30 >/dev/null 2>&1 </dev/null || { sleep 2; continue; }
    ! install "$1" || return 0
  done
  return 1
}
AWAY=$(print -r -- "$DEVICES" | awk -F'\t' '$2 == "tailscale"')
if [[ -n "$AWAY" ]]; then
  "$BRIDGE" --run >/dev/null 2>&1 &
  BRIDGE_PID=$!
  print -r -- "$AWAY" | while IFS=$'\t' read -r id reach name; do
    if install_bridged "$id"; then
      relaunch "$id" "$name" " over Tailscale"
    else
      echo "Couldn't install over Tailscale on $name (see ~/Library/Logs/XcodeTailscaleBridge.log)"
      failed=1
    fi
  done
fi
exit $failed
