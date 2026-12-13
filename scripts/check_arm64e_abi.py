#!/usr/bin/env python3
"""Verifies that a Mach-O's arm64e slice uses the ptrauth ABI that iOS 14+ loads.

Why: audiomxd and mediaserverd are arm64e processes. dyld only loads an arm64e
dylib into them if its cpusubtype carries CPU_SUBTYPE_PTRAUTH_ABI (0x80000000),
which only Apple clang (Xcode 12+) emits. An "old ABI" arm64e slice is silently
skipped, so the tweak would simply never load into the daemons.

Usage:
  check_arm64e_abi.py <mach-o> [<mach-o> ...]
  check_arm64e_abi.py --tree <dir> [--min-count N]
      Checks every Mach-O under <dir> (found by magic number, so a new binary
      in the package is covered without editing CI) and fails if fewer than N
      are found (a binary that silently dropped out of the package).
"""

import argparse
import struct
import sys
from pathlib import Path

FAT_MAGIC = 0xCAFEBABE
MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC_64_BYTES = struct.pack("<I", MH_MAGIC_64)
FAT_MAGIC_BYTES = struct.pack(">I", FAT_MAGIC)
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


def is_macho(path: Path) -> bool:
    with open(path, "rb") as f:
        return f.read(4) in (MH_MAGIC_64_BYTES, FAT_MAGIC_BYTES)


def check(path: Path) -> bool:
    data = path.read_bytes()
    try:
        arches = list(slices(data))
    except ValueError as error:
        print(f"ERROR: {path}: {error}", file=sys.stderr)
        return False
    found = False
    for cputype, subtype in arches:
        if cputype != CPU_TYPE_ARM64 or (subtype & 0xFF) != CPU_SUBTYPE_ARM64E:
            continue
        found = True
        ok = bool(subtype & CPU_SUBTYPE_PTRAUTH_ABI)
        print(
            f"{path}: arm64e slice cpusubtype=0x{subtype:08x} "
            f"ptrauth-abi={'yes' if ok else 'NO'}"
        )
        if not ok:
            print(
                f"ERROR: {path}: old arm64e ABI; build with Xcode/Apple clang",
                file=sys.stderr,
            )
            return False
    if not found:
        print(
            f"ERROR: {path}: no arm64e slice (needed for system daemons)",
            file=sys.stderr,
        )
        return False
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("paths", nargs="*", type=Path)
    parser.add_argument(
        "--tree", type=Path, help="check every Mach-O under this directory"
    )
    parser.add_argument("--min-count", type=int, default=1)
    args = parser.parse_args()

    paths = list(args.paths)
    if args.tree is not None:
        if not args.tree.is_dir():
            print(f"ERROR: {args.tree} is not a directory", file=sys.stderr)
            return 1
        found = sorted(
            p
            for p in args.tree.rglob("*")
            if p.is_file() and not p.is_symlink() and is_macho(p)
        )
        if len(found) < args.min_count:
            print(
                f"ERROR: {len(found)} Mach-O file(s) under {args.tree}, "
                f"expected at least {args.min_count}",
                file=sys.stderr,
            )
            return 1
        paths += found
    if not paths:
        parser.error("give Mach-O paths or --tree")

    results = [check(p) for p in paths]  # check all, so one run reports every failure
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
