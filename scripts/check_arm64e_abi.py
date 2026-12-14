#!/usr/bin/env python3
"""Verifies the arm64e ABI of the binaries in the package.

Why: audiomxd, mediaserverd and Preferences are arm64e processes. dyld only
loads an arm64e image into them if its cpusubtype carries
CPU_SUBTYPE_PTRAUTH_ABI (0x80000000), which only Apple clang (Xcode 12+) emits.
An "old ABI" arm64e slice is silently skipped, so the tweak would simply never
load into the daemons.

The rule:
  - every arm64e slice present must use the ptrauth ABI;
  - every Mach-O must have an arm64e slice, unless it is on the arm64-only
    allow-list (--allow-arm64-only). Only binaries that are never injected into
    an arm64e process belong there: today, the app's main executable, which
    runs natively as arm64 on arm64e devices. An allowed binary must still have
    an arm64 slice.

Usage:
  check_arm64e_abi.py [--allow-arm64-only REL] <mach-o> [<mach-o> ...]
  check_arm64e_abi.py --tree <dir> [--min-count N] [--allow-arm64-only REL ...]
      Checks every Mach-O under <dir> (found by magic number, so a new binary
      in the package is covered without editing CI) and fails if fewer than N
      are found (a binary that silently dropped out of the package). REL is a
      path relative to <dir> (or as given, without --tree).
"""

import argparse
import struct
import sys
from pathlib import Path

FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC = 0xFEEDFACE
# Every Mach-O magic, as the first 4 file bytes (fat headers are big-endian,
# thin headers little-endian on arm), so no kind of binary is silently skipped.
MACHO_MAGIC_BYTES = {
    struct.pack(">I", FAT_MAGIC),
    struct.pack(">I", FAT_MAGIC_64),
    struct.pack("<I", MH_MAGIC_64),
    struct.pack("<I", MH_MAGIC),
}
CPU_TYPE_ARM64 = 0x0100000C
CPU_SUBTYPE_ARM64E = 2
CPU_SUBTYPE_PTRAUTH_ABI = 0x80000000


def slices(data: bytes):
    """(cputype, cpusubtype) of every slice. Raises ValueError if unsupported."""
    (magic_be,) = struct.unpack(">I", data[:4])
    (magic_le,) = struct.unpack("<I", data[:4])
    if magic_be == FAT_MAGIC:
        (count,) = struct.unpack(">I", data[4:8])
        for i in range(count):
            _cputype, _subtype, offset, _size, _align = struct.unpack(
                ">iIIII", data[8 + i * 20 : 28 + i * 20]
            )
            header = struct.unpack("<IiI", data[offset : offset + 12])
            yield header[1], header[2]
    elif magic_le == MH_MAGIC_64:
        header = struct.unpack("<IiI", data[:12])
        yield header[1], header[2]
    elif magic_be == FAT_MAGIC_64 or magic_le == MH_MAGIC:
        raise ValueError("unsupported Mach-O kind (fat64 or 32-bit); extend this check")
    else:
        raise ValueError("not a Mach-O file")


def is_macho(path: Path) -> bool:
    with open(path, "rb") as f:
        return f.read(4) in MACHO_MAGIC_BYTES


def check(path: Path, arm64_only_allowed: bool) -> bool:
    try:
        arches = list(slices(path.read_bytes()))
    except ValueError as error:
        print(f"ERROR: {path}: {error}", file=sys.stderr)
        return False
    has_arm64 = False
    has_arm64e = False
    ok = True
    for cputype, subtype in arches:
        if cputype != CPU_TYPE_ARM64:
            continue
        if (subtype & 0xFF) != CPU_SUBTYPE_ARM64E:
            has_arm64 = True
            continue
        has_arm64e = True
        ptrauth = bool(subtype & CPU_SUBTYPE_PTRAUTH_ABI)
        print(
            f"{path}: arm64e slice cpusubtype=0x{subtype:08x} "
            f"ptrauth-abi={'yes' if ptrauth else 'NO'}"
        )
        if not ptrauth:
            print(
                f"ERROR: {path}: old arm64e ABI; build with Xcode/Apple clang",
                file=sys.stderr,
            )
            ok = False
    if has_arm64e:
        return ok
    if arm64_only_allowed and has_arm64:
        print(
            f"{path}: arm64 only (allow-listed: never injected into an arm64e process)"
        )
        return True
    if arm64_only_allowed:
        print(f"ERROR: {path}: no arm64 slice", file=sys.stderr)
    else:
        print(
            f"ERROR: {path}: no arm64e slice (needed to load into arm64e processes; "
            "allow-list it with --allow-arm64-only only if it is never injected)",
            file=sys.stderr,
        )
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("paths", nargs="*", type=Path)
    parser.add_argument(
        "--tree", type=Path, help="check every Mach-O under this directory"
    )
    parser.add_argument("--min-count", type=int, default=1)
    parser.add_argument(
        "--allow-arm64-only",
        action="append",
        default=[],
        type=Path,
        metavar="REL",
        help="a binary allowed to have no arm64e slice (relative to --tree)",
    )
    args = parser.parse_args()

    base = args.tree if args.tree is not None else Path()
    allowed = {(base / rel).resolve() for rel in args.allow_arm64_only}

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

    # An allow-list entry that matches nothing is stale (renamed or moved binary).
    missing = allowed - {p.resolve() for p in paths}
    for path in sorted(missing):
        print(
            f"ERROR: allow-listed {path} was not checked (not found)", file=sys.stderr
        )

    # Check all, so one run reports every failure.
    results = [check(p, p.resolve() in allowed) for p in paths]
    return 0 if all(results) and not missing else 1


if __name__ == "__main__":
    sys.exit(main())
