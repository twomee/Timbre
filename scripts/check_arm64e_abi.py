#!/usr/bin/env python3
"""Verifies that a Mach-O's arm64e slice uses the ptrauth ABI that iOS 14+ loads.

Why: audiomxd and mediaserverd are arm64e processes. dyld only loads an arm64e
dylib into them if its cpusubtype carries CPU_SUBTYPE_PTRAUTH_ABI (0x80000000),
which only Apple clang (Xcode 12+) emits. An "old ABI" arm64e slice is silently
skipped, so the tweak would simply never load into the daemons.

Usage: check_arm64e_abi.py <path-to-dylib>
"""

import struct
import sys

FAT_MAGIC = 0xCAFEBABE
MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
CPU_SUBTYPE_ARM64E = 2
CPU_SUBTYPE_PTRAUTH_ABI = 0x80000000


def slices(data: bytes):
    magic = struct.unpack(">I", data[:4])[0]
    if magic == FAT_MAGIC:
        (count,) = struct.unpack(">I", data[4:8])
        for i in range(count):
            cputype, subtype, offset, _size, _align = struct.unpack(
                ">iIIII", data[8 + i * 20 : 28 + i * 20]
            )
            header = struct.unpack("<IiI", data[offset : offset + 12])
            yield header[1], header[2]
    elif struct.unpack("<I", data[:4])[0] == MH_MAGIC_64:
        header = struct.unpack("<IiI", data[:12])
        yield header[1], header[2]
    else:
        raise ValueError("not a Mach-O file")


def main() -> int:
    data = open(sys.argv[1], "rb").read()
    found = False
    for cputype, subtype in slices(data):
        if cputype != CPU_TYPE_ARM64 or (subtype & 0xFF) != CPU_SUBTYPE_ARM64E:
            continue
        found = True
        ok = bool(subtype & CPU_SUBTYPE_PTRAUTH_ABI)
        print(
            f"arm64e slice cpusubtype=0x{subtype:08x} ptrauth-abi={'yes' if ok else 'NO'}"
        )
        if not ok:
            print(
                "ERROR: old arm64e ABI; build with Xcode/Apple clang", file=sys.stderr
            )
            return 1
    if not found:
        print("ERROR: no arm64e slice (needed for system daemons)", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
