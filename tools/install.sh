#!/usr/bin/env bash
set -e

KVER="$(uname -r)"
MODDIR="/lib/modules/${KVER}/kernel/drivers/net/wireless"
FWDIR="/lib/firmware/aic8800DC"
ME="$(cd "$(dirname "$0")" && pwd)"

echo "Installing AIC8800DC modules for kernel ${KVER}"

[ -d "${MODDIR}" ] || sudo mkdir -p "${MODDIR}"
sudo install -m 644 "${ME}/aic_load_fw.ko"  "${MODDIR}/aic_load_fw.ko"
sudo install -m 644 "${ME}/aic8800_fdrv.ko" "${MODDIR}/aic8800_fdrv.ko"

[ -d "${FWDIR}" ] || sudo mkdir -p "${FWDIR}"
sudo cp -f "${ME}/fw/aic8800DC/"* "${FWDIR}/"

sudo install -m 644 "${ME}/tools/aic.rules" /etc/udev/rules.d/aic.rules
sudo udevadm control --reload
sudo udevadm trigger

sudo depmod -a

# Disable MAC randomization: this chip associates and gets a DHCP lease with a
# randomized MAC but forwards no traffic.
if [ -d /etc/NetworkManager/conf.d ]; then
  sudo tee /etc/NetworkManager/conf.d/99-aic8800-no-mac-random.conf >/dev/null <<'EOF'
# AIC8800DC (UGREEN AIC-AX300) does not pass traffic with a randomized MAC.
[device-mac-randomization]
wifi.scan-rand-mac-address=no

[connection-mac-randomization]
wifi.cloned-mac-address=permanent
EOF
  sudo systemctl reload NetworkManager 2>/dev/null || true
fi

# Load on every boot.
echo aic8800_fdrv | sudo tee /etc/modules-load.d/aic8800.conf >/dev/null

# Only aic8800_fdrv is bound to the device; aic_load_fw comes in as a symbol
# dependency and must not claim 88dc/88de itself.
sudo modprobe aic8800_fdrv

echo "Done. Check 'ip link' for wlan0."
