#!/usr/bin/env bash
# Install a generated DKMS source dir permanently (replacing any other
# installed version), plus the update-check pacman hook and the login
# notification.
#
# Usage: ./install-dkms.sh <dkms-source-dir>     e.g. ./install-dkms.sh dkms-7.3.7
# Run as your normal user; it asks for sudo.
#   --no-extras   skip the pacman hook and login notification

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EXTRAS=1
[[ ${1:-} == --no-extras ]] && { EXTRAS=0; shift; }
SRC="$(realpath "${1:?usage: $0 [--no-extras] <dkms-source-dir>}")"
[[ -f $SRC/dkms.conf ]] || { echo "no dkms.conf in $SRC"; exit 1; }

# --- Stage 1 (user): login notification, then re-run as root ----------------
if [[ $EUID -ne 0 ]]; then
    if (( EXTRAS )) && command -v systemctl >/dev/null; then
        UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
        mkdir -p "$UNIT_DIR"
        cp "$HERE/extras/bolt-dkms-check.service" "$UNIT_DIR/"
        systemctl --user daemon-reload
        systemctl --user enable bolt-dkms-check.service >/dev/null 2>&1 \
            && echo ">> login notification enabled (systemd user unit)"
    fi
    FLAG=(); (( EXTRAS )) || FLAG=(--no-extras)
    exec sudo "$0" "${FLAG[@]}" "$SRC"
fi

# --- Stage 2 (root) ------------------------------------------------------------
NAME=$(sed -n 's/^PACKAGE_NAME="\(.*\)"/\1/p' "$SRC/dkms.conf")
VER=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$SRC/dkms.conf")
echo ">> installing $NAME/$VER"

# Keep exactly one registered version, so DKMS never autoinstalls a stale one.
for v in $(dkms status -m "$NAME" 2>/dev/null | sed -E 's|^[^/]+/([^,:]+).*|\1|' | sort -u); do
    [[ $v == "$VER" ]] && continue
    echo ">> removing old version $v"
    dkms remove "$NAME/$v" --all >/dev/null 2>&1
    rm -rf "/usr/src/$NAME-$v"
done
dkms remove "$NAME/$VER" --all >/dev/null 2>&1

rm -rf "/usr/src/$NAME-$VER"
cp -r "$SRC" "/usr/src/$NAME-$VER"
make -C "/usr/src/$NAME-$VER" clean >/dev/null 2>&1
dkms add "$NAME/$VER" >/dev/null || { echo "dkms add failed"; exit 1; }

for k in /usr/lib/modules/*/; do
    k=$(basename "$k")
    [[ -e /usr/lib/modules/$k/vmlinuz ]] || continue
    dkms install "$NAME/$VER" -k "$k" >/dev/null 2>&1
    case $? in
        0)  echo "   built for $k" ;;
        77) echo "   skipped $k (different kernel series)" ;;
        *)  echo "   FAILED for $k (see /var/lib/dkms/$NAME/$VER/build/make.log)" ;;
    esac
done

if (( EXTRAS )); then
    sed "s|@REPO@|$HERE|" "$HERE/extras/bolt-dkms-check" > /usr/local/bin/bolt-dkms-check
    chmod 755 /usr/local/bin/bolt-dkms-check
    if [[ -d /etc/pacman.d ]]; then
        install -Dm 644 "$HERE/extras/95-bolt-dkms-check.hook" \
            /etc/pacman.d/hooks/95-bolt-dkms-check.hook
        echo ">> pacman hook installed"
    fi
fi

if dkms status -m "$NAME" -v "$VER" -k "$(uname -r)" | grep -q ': installed'; then
    echo ">> reloading modules for the running kernel (keyboard drops briefly)"
    modprobe -r hid_logitech_hidpp hid_logitech_dj
    modprobe hid_logitech_hidpp
    modprobe hid_logitech_dj
    echo "   loaded: $(modinfo -n hid_logitech_dj)"
fi

[[ -x /usr/local/bin/bolt-dkms-check ]] && /usr/local/bin/bolt-dkms-check
echo ">> dkms status:"
dkms status -m "$NAME"
echo ">> done. Press a key on the keyboard; the battery should appear shortly:"
echo "   cat /sys/class/power_supply/hidpp_battery_*/capacity"
