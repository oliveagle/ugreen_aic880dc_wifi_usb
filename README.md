# UGREEN AIC-AX300 WiFi USB Adapter (AICSemi AIC8800DC) Linux Driver

Kernel driver for the UGREEN AIC-AX300 WiFi 6 adapter (AICSemi AIC8800DC /
AIC8800DC_V2), USB IDs `a69c:88dc` and `a69c:88de`.

This is the AICSemi V1.6 driver tree with fixes to make it work on modern
kernels (Fedora 44, kernel `6.19.x`) and, critically, to fix firmware loading
for the AIC8800DC / AIC8800DC_V2 (0x88de) USB dongle.

## What was broken

Two separate problems prevented the adapter from ever reaching a working
`wlan0`:

1. **The V1.6 `aic_load_fw` id table / chip match did not list the AIC8800DC
   variants.** The `a69c:88de` device was never matched, so the firmware
   loader never bound to the device at all. `88dc` / `88de` were added to the
   `usb_device_id` table and to `aicloadfw_chipmatch()`.

2. **The bootloader only services the EP2 endpoints.** On the AIC8800DC /
   8800DC_V2 (88de / 88dc), the active control/debug channel is EP2 OUT
   (`0x02`) / EP2 IN (`0x82`). EP1 (`0x01`/`0x81`) is not serviced by the
   bootloader. The stock driver assigned `bulk_in_pipe`/`bulk_out_pipe` to
   EP1 and sent every debug/firmware-upload message over the dead EP1, so
   every DBG round-trip timed out and firmware upload never happened.

   Verified with direct `libusb` bulk transfers against `a69c:88de` with the
   driver unbound: EP2 IN answered a `DBG_MEM_READ` frame with a valid chip-id
   reply, EP1 always timed out (`LIBUSB_ERROR_TIMEOUT`).

   Fix: in `aic_load_fw/aicwf_usb.c` `aicwf_parse_usb()`, skip EP1 endpoints
   for `PRODUCT_ID_AIC8800DC` so both the data channel and the
   debug/firmware channel use the live EP2 pair.

### Kernel 6.19 / Fedora 44 API fixes already applied

The V1.6 driver also needed updates for the kernel `6.19.x` cfg80211 API:

- `timer_delete` / `timer_delete_sync` instead of removed `del_timer_*`
- `timer_container_of` instead of `container_of(timer, ...)`
- `in_hardirq()` instead of `in_irq()`
- `wakeup_source_register` / `wakeup_source_unregister`
- `set_tx_power(wiphy, wdev, radio_idx, type, mbm)` (extra radio index arg)
- `set_wiphy_params(wiphy, radio_idx, changed)` (extra radio index arg)
- `cfg80211_rx_spurious_frame(dev, addr, link_id, gfp)` (extra link id arg)

These live in `aic8800_fdrv/rwnx_main.c` and `aic8800_fdrv/rwnx_rx.c`.

## Building

```sh
cd drivers/aic8800
make
sudo make install
sudo modprobe aic_load_fw
sudo modprobe aic8800_fdrv
```

Requires kernel headers (`/lib/modules/$(uname -r)/build`).

## Firmware

The firmware lives in `fw/aic8800DC/`. Install it before loading the driver:

```sh
sudo cp -rf fw/aic8800DC /lib/firmware/
```

## Udev rule

`tools/aic.rules` ejects the on-board mass-storage device (VID `a69c`, PIDs
`5721` / `5722` / `572a`) that the dongle presents before the radio
enumerates:

```sh
sudo cp tools/aic.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger
```

After replugging, the adapter re-enumerates as the radio (`a69c:88de`).

## Prebuilt releases (GitHub Actions)

`.github/workflows/build-and-release.yml` builds the modules for current
kernels (the source targets the kernel 6.15+ cfg80211 API) and attaches the
tarballs to a GitHub Release.

Triggers:
- Push a tag `v*` (e.g. `git tag v1.0.0 && git push origin v1.0.0`) to build
  and publish a release.
- Manual run via *Actions → Build & Release → Run workflow*; provide an
  existing tag to also attach the modules to that release, or leave it empty
  to just build and upload artifacts.

Build matrix (one tarball each):
- `fedora:44` (kernel 6.19)
- `fedora:latest`
- `archlinux:latest`

Each tarball (`aic8800-<kernel>-<distro>.tar.gz`) contains `aic_load_fw.ko`,
`aic8800_fdrv.ko`, the firmware, the udev rule, and `install.sh`:

```sh
tar -xzf aic8800-<kernel>-<distro>.tar.gz
./install.sh
```

> The module must match your exact running kernel. Building against a distro
> image whose kernel differs from yours will not produce a loadable module,
> so build from source when your kernel is not covered by a release:

```sh
cd drivers/aic8800
make
sudo make install
```

## Layout

- `drivers/aic8800/aic_load_fw/`  - bootloader-stage firmware loader
- `drivers/aic8800/aic8800_fdrv/` - full WLAN/Bluetooth driver
- `fw/aic8800DC/`                 - firmware blobs
- `tools/`                        - udev rule
- `install_setup.sh` / `uninstall_setup.sh` - setup helpers
