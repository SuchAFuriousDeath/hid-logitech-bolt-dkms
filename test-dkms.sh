#!/usr/bin/env bash
# Temporarily load modules built from a generated DKMS dir, check that they work,
# then switch back to the currently installed modules. No reboot needed.
#
# Usage:  ./test-dkms.sh <dkms-source-dir> [seconds-to-keep-loaded]   (default 60)
# Run it as your normal user: it builds as you, then asks for sudo.
# Result log: test-dkms.log next to this script.

set -u
SRC="$(realpath "${1:?usage: $0 <dkms-source-dir> [seconds]}")"
HOLD=${2:-60}
HERE="$(cd "$(dirname "$0")" && pwd)"

LOG="$HERE/test-dkms.log"

# --- Stage 1: build as the normal user, then re-run as root -----------------
if [[ $EUID -ne 0 ]]; then
    echo ">> Building modules in $SRC"
    LLVM=""; grep -q "^CONFIG_CC_IS_CLANG=y" "/lib/modules/$(uname -r)/build/.config" && LLVM="LLVM=1"
    make -C "$SRC" $LLVM >/dev/null || { echo "Build failed"; exit 1; }
    exec sudo "$0" "$SRC" "$HOLD" "$USER"
fi
OWNER=${3:-root}

# --- Stage 2: as root --------------------------------------------------------
exec > >(tee "$LOG") 2>&1
START=$(date '+%Y-%m-%d %H:%M:%S')
echo "=== test started $START, kernel $(uname -r), hold ${HOLD}s"

restore() {
    echo
    echo ">> Restoring installed modules"
    modprobe -r hid_logitech_hidpp hid_logitech_dj 2>/dev/null \
        || { rmmod hid_logitech_hidpp 2>/dev/null; rmmod hid_logitech_dj 2>/dev/null; }
    modprobe hid_logitech_hidpp
    modprobe hid_logitech_dj
    sleep 3
    echo "restored dj srcversion: $(cat /sys/module/hid_logitech_dj/srcversion 2>/dev/null)"
    echo "restored module file:   $(modinfo -n hid_logitech_dj)"
    echo "=== kernel log during test ==="
    journalctl -k --since "$START" --no-pager -o short-monotonic \
        | grep -iE 'logitech|hidpp|046d|c548|b378|bolt|taint|error' | tail -60
    chown "$OWNER" "$LOG" 2>/dev/null
    make -C "$SRC" clean >/dev/null 2>&1
    chown -R "$OWNER" "$SRC" 2>/dev/null
    echo "=== done. Log: $LOG"
}
trap restore EXIT

NEW_DJ_VER=$(modinfo -F srcversion "$SRC/hid-logitech-dj.ko")
echo "before: dj srcversion $(cat /sys/module/hid_logitech_dj/srcversion 2>/dev/null), new build $NEW_DJ_VER"

echo ">> Unloading current modules (keyboard drops for a moment)"
modprobe -r hid_logitech_hidpp hid_logitech_dj || { echo "FAIL: could not unload"; exit 1; }

echo ">> Loading test modules"
insmod "$SRC/hid-logitech-hidpp.ko" || { echo "FAIL: insmod hidpp"; exit 1; }
insmod "$SRC/hid-logitech-dj.ko"    || { echo "FAIL: insmod dj"; exit 1; }

LOADED=$(cat /sys/module/hid_logitech_dj/srcversion 2>/dev/null)
[[ $LOADED == "$NEW_DJ_VER" ]] && echo "CHECK test build is loaded: PASS" \
                                || echo "CHECK test build is loaded: FAIL ($LOADED)"

echo
echo "*** Press a few keys on the Bolt keyboard now to wake it. ***"
echo "*** Then type 'ok' with it and press Enter (30 s timeout).  ***"
if read -r -t 30 -p "> " TYPED && [[ $TYPED == *ok* ]]; then
    echo "CHECK keyboard typing: PASS"
else
    echo "CHECK keyboard typing: FAIL or timeout (got: '${TYPED:-}')"
fi

echo ">> Waiting up to 30 s for battery to appear"
BAT=""
for _ in $(seq 30); do
    BAT=$(ls -d /sys/class/power_supply/hidpp_battery_* 2>/dev/null | head -1)
    [[ -n $BAT ]] && break
    sleep 1
done
if [[ -n $BAT ]]; then
    echo "CHECK battery present: PASS ($BAT)"
    for f in model_name capacity capacity_level status; do
        [[ -r $BAT/$f ]] && echo "   $f = $(cat "$BAT/$f")"
    done
else
    echo "CHECK battery present: FAIL"
fi

echo "=== bound drivers ==="
for d in /sys/bus/hid/devices/*046D*; do
    echo "   $(basename "$d") -> $(basename "$(readlink "$d/driver")" 2>/dev/null)"
done

REST=$(( HOLD - SECONDS ))
if (( REST > 0 )); then
    echo ">> Keeping test modules loaded for another ${REST}s (Ctrl+C restores early)"
    sleep "$REST"
fi
# restore() runs via the EXIT trap
