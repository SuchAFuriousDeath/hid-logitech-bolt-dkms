# hid-logitech-bolt-dkms

Battery reporting for keyboards and mice paired through a **Logitech Bolt
receiver** (USB `046d:c548`) on Linux, as an out-of-tree DKMS module.

Without it the Bolt receiver is handled by `hid-generic`: typing and pointing
work, but the kernel never talks HID++ to the paired devices, so there is no
battery level in `/sys/class/power_supply`, UPower or your desktop's tray.
With it the device shows up like any other Logitech battery:

```
$ cat /sys/class/power_supply/hidpp_battery_0/{model_name,capacity,status}
MX Keys S
100
Full
```

## How it works

The module is the kernel's own `hid-logitech-dj` + `hid-logitech-hidpp`
drivers for your exact kernel version, downloaded from kernel.org, with three
small patches applied ([`patches/`](patches/)):

1. **hidpp:** Bolt-paired devices answer the HID++ protocol-version query with
   `INVALID_SUBID`, which the driver took to mean "HID++ 1.0". If the device
   supports long HID++ reports, treat it as HID++ 2.0 instead, so the battery
   features get queried.
2. **dj:** recognise the Bolt receiver. Its HID++ control interface is
   interface 2 (not 1 as on Unifying); interfaces 0 and 1 (keyboard, mouse,
   media keys) are passed straight to plain HID so input is unchanged. The
   receiver stalls the `SET_REPORT` used to enable notifications but still acts
   on it, so that one error (`-EPIPE`) is tolerated. Paired devices report
   proto-type `0x10`, which is added as "Bolt".
3. **hidpp:** keep the battery `online` while charging when the device still
   reports a real capacity. Otherwise UPower 1.91.5 treats it as disconnected
   and the battery vanishes from the desktop for the whole charge (UPower has
   since fixed this on its side, unreleased as of December 2026).

Input still goes through the normal HID path; the patches only add the HID++
control channel needed for the battery.

Tested with an **MX Keys S** (`046d:b378`). Reports for other Bolt devices are
welcome.

## Requirements

- Linux with DKMS and the headers for your kernel (`linux-headers`, or your
  distro's equivalent, e.g. `linux-cachyos-headers`)
- `curl`, `patch`, `make`, and the compiler your kernel was built with
  (clang kernels such as CachyOS are detected automatically)

## Install

```sh
git clone https://github.com/SuchAFuriousDeath/hid-logitech-bolt-dkms
cd hid-logitech-bolt-dkms
./sync-dkms.sh                  # generates dkms-<kernel version>/ for your newest kernel
./test-dkms.sh dkms-7.3.7       # optional: load it temporarily, check, revert
./install-dkms.sh dkms-7.3.7    # install permanently (asks for sudo)
```

`install-dkms.sh` registers the module with DKMS for every installed kernel of
the same series, reloads the driver (the keyboard drops out for a second), and
installs two optional update checks (skip them with `--no-extras`):

- a **pacman hook** (Arch-based distros) that warns after a kernel update if
  the module is not built for the new kernel;
- a **login notification** (systemd user unit + `notify-send`) when the running
  kernel uses the stock driver.

## Updating

- **Same kernel series** (e.g. 7.3.7 → 7.3.8): nothing to do. DKMS rebuilds the
  module automatically.
- **New series** (e.g. 7.3 → 7.4): the module is deliberately restricted to the
  series it was generated from (`BUILD_EXCLUSIVE_KERNEL`), so DKMS skips it and
  the stock driver takes over: input keeps working, the battery disappears, and
  the hook/notification tell you. Then:

  ```sh
  git pull
  ./sync-dkms.sh
  ./install-dkms.sh dkms-<new version>
  ```

  If `sync-dkms.sh` reports that a patch no longer applies, the patches need
  rebasing onto the new kernel; please open an issue.

This keeps the driver code identical to upstream for your kernel apart from
the patches, instead of running an old copy of the driver on a new kernel.

## Uninstall

```sh
sudo dkms remove hid-logitech-dj-bolt --all
sudo rm -rf /usr/src/hid-logitech-dj-bolt-* /usr/local/bin/bolt-dkms-check \
            /etc/pacman.d/hooks/95-bolt-dkms-check.hook
systemctl --user disable --now bolt-dkms-check.service
sudo modprobe -r hid_logitech_hidpp hid_logitech_dj && sudo modprobe hid_logitech_dj
```

## Upstream status

Not upstream. A different Bolt patch was merged in Linux 7.3 and then reverted.
These patches are a smaller, battery-focused approach and may be proposed
upstream later.

## License

GPL-2.0, like the kernel code it is built from. See [LICENSE](LICENSE).
