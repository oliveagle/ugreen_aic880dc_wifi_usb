# UGREEN AIC-AX300 WiFi USB Adapter (AICSemi AIC8800DC) Linux Driver

Kernel driver for the UGREEN AIC-AX300 WiFi 6 adapter (AICSemi AIC8800DC /
AIC8800DC_V2), USB IDs `a69c:88dc` and `a69c:88de`.

This is the AICSemi V1.6 driver tree with fixes to make it work on modern
kernels (Fedora 44, kernel `6.19.x`) and, critically, to fix firmware loading
for the AIC8800DC / AIC8800DC_V2 (0x88de) USB dongle.

## TL;DR

For this dongle, **only `aic8800_fdrv` should be loaded**. It claims
`a69c:88dc` / `a69c:88de` and drives the chip end-to-end (firmware download
included). `aic_load_fw` is pulled in automatically as a symbol dependency,
but it must *not* bind the USB device:

```sh
sudo modprobe aic8800_fdrv     # -> phyN + wlan0
```

Also disable MAC randomization (see *MAC randomization* below), or the radio
associates and gets a DHCP lease but forwards no traffic.

## What was broken

Three separate problems prevented the adapter from ever reaching a working,
*usable* `wlan0`:

1. **`aic_load_fw` claimed the DC PIDs but cannot drive them.** An earlier
   revision of this tree added `88dc` / `88de` to the `aic_load_fw`
   `usb_device_id` table and to `aicloadfw_chipmatch()`. That made the
   bootloader-stage module win the probe race — but `aic_load_fw` has no
   `PRODUCT_ID_AIC8800DC` branch in `system_config()` or
   `aicfw_download_fw()`; both fall straight through to `return -1`. Probe
   therefore always aborted with:

   ```
   usb_err:<aicwf_usb_probe,1804>: failed with errno 0
   ```

   and the radio never enumerated: no `/sys/class/ieee80211/`, no `wlan0`,
   and NetworkManager reporting `WIFI-HW: missing`.

   `aic8800_fdrv` already lists both PIDs and supports the chip fully via
   `aicwf_compat_8800dc.c` / `system_config_8800dc()`. Fix: **remove** the two
   entries from the `aic_load_fw` id table so `aic8800_fdrv` binds directly.

2. **Inconsistent `CONFIG_PREALLOC_RX_SKB` between the two modules.** The
   top-level `drivers/aic8800/Makefile` exports `CONFIG_PREALLOC_RX_SKB = y`,
   but each sub-Makefile defaults it to `?= n`. Building `aic_load_fw`
   from inside its own directory yields a module that does **not** export
   `aicwf_rxbuff_size_get` / `aicwf_prealloc_rxbuff_alloc` /
   `aicwf_prealloc_rxbuff_free`, while an `aic8800_fdrv` built via the
   top-level Makefile requires them:

   ```
   aic8800_fdrv: Unknown symbol aicwf_rxbuff_size_get (err -2)
   ```

   Always build both together from `drivers/aic8800/` so the exported flags
   apply consistently.

3. **MAC randomization silently breaks the data path.** With a randomized
   MAC, the interface associates and DHCP succeeds, but no frames are
   forwarded — not even ARP/ICMP to the default gateway. Forcing the
   permanent hardware address fixes it. See *MAC randomization*.

### A note on the EP2 endpoint change

`aic_load_fw/aicwf_usb.c` `aicwf_parse_usb()` also carries a change that skips
the EP1 endpoints for `PRODUCT_ID_AIC8800DC`, because the bootloader on this
part answers only on EP2 OUT (`0x02`) / EP2 IN (`0x82`) — verified with direct
`libusb` bulk transfers (EP2 IN returned a valid `DBG_MEM_READ` chip-id reply,
EP1 always gave `LIBUSB_ERROR_TIMEOUT`).

That change is now **inert for this dongle**, since `aic_load_fw` no longer
binds the DC PIDs at all. It is kept for reference and for anyone reviving the
bootloader-stage path. `aic8800_fdrv` uses the EP1 pair for the DC/DW chip and
works correctly.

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

Always build from the top-level `drivers/aic8800/` directory so that both
modules get the same `CONFIG_PREALLOC_*` flags (see problem 2 above):

```sh
cd drivers/aic8800
make
sudo make install
sudo modprobe aic8800_fdrv
```

`aic_load_fw` is loaded automatically as a dependency of `aic8800_fdrv`; do
not bind it to the device yourself.

Requires kernel headers (`/lib/modules/$(uname -r)/build`).

To load the driver on every boot:

```sh
echo aic8800_fdrv | sudo tee /etc/modules-load.d/aic8800.conf
```

There is no DKMS packaging here, so the modules must be rebuilt after a
kernel upgrade.

## MAC randomization

The chip does not pass traffic when the interface uses a randomized MAC: it
associates, completes the EAPOL handshake and obtains a DHCP lease, but no
frames are forwarded. Under NetworkManager, force the permanent address:

```sh
sudo tee /etc/NetworkManager/conf.d/99-aic8800-no-mac-random.conf <<'EOF'
[device-mac-randomization]
wifi.scan-rand-mac-address=no

[connection-mac-randomization]
wifi.cloned-mac-address=permanent
EOF
sudo systemctl reload NetworkManager
```

For a connection that was already created while randomization was active:

```sh
sudo nmcli connection modify <name> 802-11-wireless.cloned-mac-address permanent
sudo nmcli connection down <name> && sudo nmcli connection up <name>
```

Verify that `ip link show wlan0` reports the same address as `permaddr`.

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

## Tested on

- Fedora 44 Workstation, kernel `6.19.10-300.fc44.x86_64`, `a69c:88de`
  (`AIC8800DC_V2`, matched by `aic8800_fdrv` as `AIC8800DW`).
  Associates on WiFi 6 / HE-MCS 9, IPv4 + IPv6 via DHCP, verified with
  outbound HTTP/HTTPS over `wlan0`.

## Layout

- `drivers/aic8800/aic_load_fw/`  - bootloader-stage firmware loader
  (dependency of `aic8800_fdrv`; does **not** bind `88dc` / `88de`)
- `drivers/aic8800/aic8800_fdrv/` - full WLAN/Bluetooth driver, drives the
  AIC8800DC / DC_V2 end-to-end
- `fw/aic8800DC/`                 - firmware blobs
- `tools/`                        - udev rule
- `install_setup.sh` / `uninstall_setup.sh` - setup helpers
