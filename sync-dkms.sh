#!/usr/bin/env bash
# Generate the DKMS source for a kernel: download the Logitech HID driver files
# for the matching upstream stable release from kernel.org and apply the Bolt
# patches from patches/ on top.
#
# Usage: ./sync-dkms.sh [kernel-release]
#   kernel-release defaults to the newest installed kernel (e.g. 7.4.2-1-cachyos)
# Output: dkms-X.Y.Z/ in this directory, compile-tested if headers are installed.
# Then:   ./install-dkms.sh dkms-X.Y.Z

set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NAME="hid-logitech-dj-bolt"
CGIT="https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain"
FILES=(drivers/hid/hid-logitech-dj.c drivers/hid/hid-logitech-hidpp.c
       drivers/hid/hid-ids.h drivers/hid/usbhid/usbhid.h)

if [[ $# -ge 1 ]]; then
    KREL="$1"
else
    KREL=$(ls -1 /usr/lib/modules/*/vmlinuz 2>/dev/null | awk -F/ '{print $5}' | sort -V | tail -1)
    [[ -n $KREL ]] || { echo "no installed kernel found; pass a version"; exit 1; }
fi
BASE=$(sed -E 's/^([0-9]+\.[0-9]+(\.[0-9]+)?).*/\1/' <<<"$KREL")   # 7.3.7
SERIES=$(cut -d. -f1,2 <<<"$BASE")                                  # 7.3

fetch() {  # fetch <tag> <file> <dest>
    curl -fsSL "$CGIT/$2?h=$1" -o "$3"
}

# Prefer the exact stable tag; fall back to the series' .0 release (vX.Y).
TAG="v$BASE"; [[ $BASE =~ ^[0-9]+\.[0-9]+\.0$ ]] && TAG="v$SERIES"
if ! curl -fsI "$CGIT/${FILES[0]}?h=$TAG" >/dev/null 2>&1; then
    echo ">> tag $TAG not found upstream, using v$SERIES"
    TAG="v$SERIES"; BASE="$SERIES.0"
fi
OUT="$HERE/dkms-$BASE"
echo ">> kernel $KREL -> upstream $TAG (series $SERIES)"

rm -rf "$OUT"; mkdir -p "$OUT"
for f in "${FILES[@]}"; do
    fetch "$TAG" "$f" "$OUT/$(basename "$f")" || { echo "!! failed to fetch $f@$TAG"; exit 1; }
done

echo ">> applying patches"
for p in "$HERE"/patches/*.patch; do
    if ! patch -d "$OUT" -p3 --quiet --no-backup-if-mismatch < "$p"; then
        echo "!! $(basename "$p") does not apply to $TAG."
        echo "   The patches need rebasing onto the new kernel (see README)."
        exit 1
    fi
done
sed -i 's|#include "usbhid/usbhid.h"|#include "usbhid.h"|' "$OUT/hid-logitech-hidpp.c"

cat > "$OUT/Makefile" <<'EOF'
obj-m := hid-logitech-dj.o hid-logitech-hidpp.o

KDIR ?= /lib/modules/$(shell uname -r)/build

all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules

clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
EOF

cat > "$OUT/dkms.conf" <<EOF
PACKAGE_NAME="$NAME"
PACKAGE_VERSION="$BASE"

BUILT_MODULE_NAME[0]="hid-logitech-dj"
DEST_MODULE_LOCATION[0]="/updates/dkms"

BUILT_MODULE_NAME[1]="hid-logitech-hidpp"
DEST_MODULE_LOCATION[1]="/updates/dkms"

MAKE[0]="make KDIR=\${kernel_source_dir} all"

# Only build for the kernel series this source was taken from. On a newer
# series DKMS skips it and the stock driver is used (keyboard works, no
# battery) until sync-dkms.sh is run for the new kernel.
BUILD_EXCLUSIVE_KERNEL="^${SERIES//./\\.}\\."

AUTOINSTALL="yes"
EOF
echo "upstream $TAG + $(ls "$HERE"/patches | tr '\n' ' ')" > "$OUT/SOURCE"

KB="/usr/lib/modules/$KREL/build"
if [[ -d $KB ]]; then
    echo ">> compile test against $KB"
    LLVM=""; grep -q '^CONFIG_CC_IS_CLANG=y' "$KB/.config" 2>/dev/null && LLVM="LLVM=1"
    make -C "$OUT" KDIR="$KB" $LLVM >/dev/null
    make -C "$OUT" KDIR="$KB" $LLVM clean >/dev/null
else
    echo ">> no headers for $KREL, skipping compile test"
fi
echo ">> OK: $OUT"
echo "   next: ./install-dkms.sh $(basename "$OUT")"
