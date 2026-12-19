#!/usr/bin/env python3
"""Extract the raw Android boot payload from a DHTB-wrapped boot image.

Use this on the Magisk-patched DHTB image (new-boot.img) before feeding the
raw payload to legacy/imgheaderinsert. Do NOT run again on the already
re-headered imgheaderinsert output.

Tested on the 2026-12-19 XSM_Watch/S12 rescue (Magisk v27 output, 0x2300000).
"""
from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path

DHTB_MAGIC = b"DHTB"
ANDROID_MAGIC = b"ANDROID!"
HEADER_SIZE = 0x200
PAYLOAD_LEN_OFFSET = 0x30


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("source", type=Path, help="Magisk-patched DHTB boot (e.g. new-boot.img)")
    ap.add_argument("output", type=Path, nargs="?", default=Path("boot_patched_raw.img"))
    args = ap.parse_args()

    data = args.source.read_bytes()
    if len(data) < HEADER_SIZE or data[:4] != DHTB_MAGIC:
        print(f"error: {args.source} is not a DHTB image", file=sys.stderr)
        return 1

    payload_len = struct.unpack_from("<I", data, PAYLOAD_LEN_OFFSET)[0]
    end = HEADER_SIZE + payload_len
    if payload_len == 0 or end > len(data):
        print(f"error: bad payload size {payload_len:#x}, file size {len(data):#x}", file=sys.stderr)
        return 1

    payload = data[HEADER_SIZE:end]
    if payload[:8] != ANDROID_MAGIC:
        print("error: DHTB payload does not start with ANDROID!", file=sys.stderr)
        return 1

    args.output.write_bytes(payload)
    print(f"DHTB payload length: {payload_len} ({payload_len:#x})")
    print(f"wrote {args.output} ({len(payload)} bytes)")
    print("Next (from the legacy/ directory of action_sprd_signer):")
    print(f"  ./imgheaderinsert {args.output.resolve()} 0")
    print("  cp <output>-sign.img boot_ready.img")
    print("  ./sprd_sign boot_ready.img config")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
