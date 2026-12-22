#!/bin/bash
# BlueZ options a DualSense needs. JustWorksRepairing = always (it re-pairs to upgrade its link key) and
# PairableTimeout = 0 (else BlueZ answers "No Bonding" and drops the bond) were found by ps5-cachyos-setup.
# Page scan 21.25 ms every 42.5 ms, interlaced (units of 0.625 ms): the adapter always listens for a controller, as the
# PS5 system does. At the kernel's 11.25 ms every 1.28 s it missed whole presses of the PS button. FastConnectable must
# stay off: it would set the interval back to 160 ms.
set -eu
f=${1:-/etc/bluetooth/main.conf}
[ -f "$f" ] || { printf '[General]\n' > "$f"; }
set_key() {
    local section=$1 key=$2 val=$3
    if grep -qE "^[#[:space:]]*${key}[[:space:]]*=" "$f"; then
        sed -i -E "0,/^[#[:space:]]*${key}[[:space:]]*=.*/s//$key = $val/" "$f"
    else
        grep -q "^\[$section\]" "$f" || printf '\n[%s]\n' "$section" >> "$f"
        sed -i "/^\[$section\]/a $key = $val" "$f"
    fi
}
set_key General JustWorksRepairing always
set_key General PairableTimeout 0
set_key General FastConnectable false
set_key BR PageScanType 1
set_key BR PageScanInterval 68
set_key BR PageScanWindow 34
echo "main.conf: JustWorksRepairing = always, PairableTimeout = 0, page scan 34/68 interlaced"
