#!/usr/bin/env bash
# Restore stock or already-signed rooted boot + splloader on the SAME device.
# Based on the exact 2026-12-19 successful W377E commands.
#
# DANGER: writes boot and splloader in one download-mode session and then resets.
# - Do NOT use on another model/device. Private KIT images are device-specific.
# - Requires root on the Linux host (libusb) and an attached watch.
# - Trigger `adb reboot autodloader` on the watch AFTER the waiting spd_dump starts.
#   If Android cannot boot, enter BROM by your hardware key/4-pin procedure instead.
set -euo pipefail

: "${KIT:?Set KIT to your private XSM_Watch_RESCUE_20261219 directory}"
: "${SPD_DUMP:?Set SPD_DUMP to the Linux spd_dump built from spreadtrum_flash}"
MODE="${MODE:-stock}"
WAIT="${WAIT:-300}"

case "$MODE" in
  stock)
    BOOT="$KIT/stock_boot/boot_orig.bin"
    WANT_SIZE=36700160
    WANT_SHA=fb96aacfb1df92e69bdd36bc5ed101481579ba4a883210b0c868b00aae4352ea
    ;;
  root)
    BOOT="$KIT/magisk/boot_ready.img"
    WANT_SIZE=19887284
    WANT_SHA=a4918bee3be4bed0a872f4979b70adfe2900336af392c03d72386d77c70ef3dd
    ;;
  *) echo "MODE must be stock or root" >&2; exit 2 ;;
esac

SPL="$KIT/firmware/splloader_s12g.img"
FDL1="$KIT/firmware/fdl1-sign.bin"
FDL2="$KIT/firmware/fdl2-sign.bin"
for f in "$BOOT" "$SPL" "$FDL1" "$FDL2"; do
  [[ -f "$f" ]] || { echo "missing: $f" >&2; exit 1; }
done

actual_size=$(stat -c %s "$BOOT")
[[ "$actual_size" -eq "$WANT_SIZE" ]] || { echo "unexpected boot size: $actual_size (want $WANT_SIZE)" >&2; exit 1; }
actual_sha=$(sha256sum "$BOOT" | awk '{print $1}')
[[ "$actual_sha" == "$WANT_SHA" ]] || { echo "unexpected boot sha256: $actual_sha" >&2; exit 1; }
[[ "$(stat -c %s "$SPL")" -eq 37316 ]] || { echo "unexpected splloader size" >&2; exit 1; }
[[ "${CONFIRM:-}" == "YES" ]] || { echo "Refusing to write. Re-run with CONFIRM=YES after reading docs/BACKUP_AND_RESCUE.md" >&2; exit 1; }
[[ "$(id -u)" -eq 0 ]] || { echo "Run as root (sudo -E) so libusb can access the BROM device" >&2; exit 1; }

echo "Mode: $MODE"
echo "boot: $BOOT ($actual_size bytes, sha256 ok)"
echo "splloader: $SPL"
echo "Waiting: adb reboot autodloader (or hardware BROM entry) NOW..."

echo "yes
yes" | "$SPD_DUMP" --verbose 1 --wait "$WAIT" \
  fdl "$FDL1" 0x5000 \
  fdl "$FDL2" 0x9EFFFE00 \
  write_part boot "$BOOT" \
  write_part splloader "$SPL" \
  reset 2>&1 | tee "${LOG:-$PWD/restore_${MODE}.log}"

echo "Done. Expected logs: load_partition: boot ... written, load_partition: splloader ..., reset."
