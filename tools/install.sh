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
sudo modprobe aic_load_fw
sudo modprobe aic8800_fdrv

echo "Done. Check 'ip link' for wlan0."
