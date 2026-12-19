#!/usr/bin/env bash
# Read-only partition backup template for an already-rooted W377E XSM_Watch.
# Based on the 2026-12-19 rescue kit workflow. READ BEFORE RUNNING.
#
# - Requires adb + Magisk root already granted to Shell.
# - Does NOT write any block device. It only dd-reads to /data/local/tmp then adb pulls.
# - Checksums/private images are sensitive: never commit OUTDIR to a public repo.
set -euo pipefail

SERIAL="${SERIAL:-$(adb get-serialno)}"
ADB=(adb -s "$SERIAL")
BYNAME="${BYNAME:-/dev/block/platform/soc/soc:ap-ahb/20600000.sdio/by-name}"
OUTDIR="${OUTDIR:-./raw_backup}"
REMOTE_DIR="${REMOTE_DIR:-/data/local/tmp}"

# Conservative default: boot chain + NV/modem/calibration + vbmeta + misc/persist.
# Override PARTITIONS="boot splloader ..." for your own model. Full 30-partition
# list from the original kit is documented in its private README_RESCUE.md.
DEFAULT_PARTITIONS=(
  splloader uboot boot recovery trustos sml
  vbmeta vbmeta_bak prodnv misc miscdata persist customex
  l_fixnv1 l_fixnv2 l_runtimenv1 l_runtimenv2 l_deltanv l_modem wcnmodem
)
if [[ -n "${PARTITIONS:-}" ]]; then
  read -r -a LIST <<< "$PARTITIONS"
else
  LIST=("${DEFAULT_PARTITIONS[@]}")
fi

if ! "${ADB[@]}" shell 'su -c id' </dev/null | tr -d '\r' | grep -q 'uid=0'; then
  echo "error: adb Shell does not have root (grant [SharedUID] Shell in Magisk first)" >&2
  exit 1
fi

mkdir -p "$OUTDIR"
cd "$OUTDIR"
rm -f SHA256SUMS.tmp
for part in "${LIST[@]}"; do
  # Only allow plain partition names; the value is embedded in a root shell command.
  if [[ ! "$part" =~ ^[A-Za-z0-9_.-]+$ ]]; then
    echo "skip invalid partition name: $part" >&2; continue
  fi
  if ! "${ADB[@]}" shell "su -c '[ -e $BYNAME/$part ]'" </dev/null >/dev/null 2>&1; then
    echo "skip missing: $part" >&2; continue
  fi
  remote="$REMOTE_DIR/xsm_backup_${part}_$$.img"
  echo "[backup] $part"
  if ! "${ADB[@]}" shell "su -c 'dd if=$BYNAME/$part of=$remote bs=1M'" </dev/null >/dev/null 2>&1; then
    echo "error: dd failed for $part" >&2
    exit 1
  fi
  "${ADB[@]}" pull "$remote" "./$part.img" >/dev/null
  "${ADB[@]}" shell "su -c 'rm -f $remote'" </dev/null >/dev/null 2>&1 || true
  sha256sum "$part.img" >> SHA256SUMS.tmp
  ls -l "$part.img"
done
if [[ -s SHA256SUMS.tmp ]]; then
  sort -k2 SHA256SUMS.tmp > SHA256SUMS
  rm -f SHA256SUMS.tmp
  sha256sum -c SHA256SUMS
else
  echo "error: nothing backed up" >&2
  exit 1
fi
echo "Backup complete: $OUTDIR — keep private and copy to at least two offline media."
