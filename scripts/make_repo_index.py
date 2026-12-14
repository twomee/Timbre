#!/usr/bin/env python3
"""Builds a Sileo/Zebra/Cydia (APT) repo from a folder of .debs.

    scripts/make_repo_index.py <debs_dir> <out_dir>

<out_dir> must be absent or empty. It receives a repo ready to serve as is:

    debs/<file>.deb   each .deb, copied byte for byte
    Packages          one stanza per .deb: its control fields, then Filename,
                      Size, MD5sum, SHA1 and SHA256 of the file
    Packages.gz/.bz2/.xz
    Release           Origin/Label "Timbre", Suite "stable", Codename "ios",
                      Architectures "iphoneos-arm64", and the size and hashes
                      of every Packages file
    index.html        the repo's web page and depiction: each package's name,
                      version and description, and how to add the repo

Only files ending in .deb directly inside <debs_dir> are read, in file-name
order. Every .deb is checked before anything is written; the script exits 1
without output if one has no control file, misses a required field
(REQUIRED_FIELDS), has an unsafe file name or another architecture.

Deterministic: the same .debs give the same bytes. Release's Date is taken
from SOURCE_DATE_EPOCH when set (the release workflow sets it to the tagged
commit's time), else from the clock.

Control data is read with `dpkg-deb -f` when it is installed, otherwise by a
pure-Python ar + tar reader (stdlib only, so tests run anywhere).
"""

from __future__ import annotations

import argparse
import bz2
import email.utils
import gzip
import hashlib
import html
import io
import lzma
import os
import re
import shutil
import subprocess
import sys
import tarfile
import time
from pathlib import Path

# The public repo, served by GitHub Pages from the gh-pages branch. The one
# place the URL lives in code; docs quote it.
REPO_URL = "https://twomee.github.io/Timbre/"

REQUIRED_FIELDS = ("Package", "Version", "Architecture", "Maintainer", "Description")
ARCHITECTURES = ("iphoneos-arm64", "all")
# Written by this script; a control file's own copies are dropped. APT field
# names are case-insensitive, and SHA512 is dropped too, since a stale hash
# left beside the real ones would fail the download.
GENERATED_FIELDS = ("Filename", "Size", "MD5sum", "SHA1", "SHA256")
DROPPED_FIELDS = {f.lower() for f in GENERATED_FIELDS} | {"sha512"}
HASHES = (("MD5Sum", "md5"), ("SHA1", "sha1"), ("SHA256", "sha256"))
RELEASE_FIELDS = (
    ("Origin", "Timbre"),
    ("Label", "Timbre"),
    ("Suite", "stable"),
    ("Version", "1.0"),
    ("Codename", "ios"),
    ("Architectures", "iphoneos-arm64"),
    ("Components", "main"),
    ("Description", "Timbre: a system-wide EQ for rootless jailbreaks"),
)

# A file name goes into Packages and a URL as is: no spaces, no newlines.
SAFE_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._+~-]*\.deb")
FIELD_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]*")
MAX_CONTROL_BYTES = 1024 * 1024
AR_MAGIC = b"!<arch>\n"


class RepoError(Exception):
    """A .deb or the input cannot make a valid repo."""


def read_control_dpkg(deb: Path) -> str:
    """The control fields of `deb`, as printed by `dpkg-deb -f`."""
    proc = subprocess.run(
        ["dpkg-deb", "-f", str(deb)], capture_output=True, text=True, check=False
    )
    if proc.returncode != 0:
        raise RepoError(f"{deb.name}: dpkg-deb: {proc.stderr.strip()}")
    return proc.stdout


def _ar_members(blob: bytes, name: str):
    """Yields (member name, data) of an ar archive, GNU or BSD names."""
    if not blob.startswith(AR_MAGIC):
        raise RepoError(f"{name}: not a .deb (no ar header)")
    pos = len(AR_MAGIC)
    while pos < len(blob):
        header = blob[pos : pos + 60]
        if len(header) < 60 or header[58:60] != b"`\n":
            raise RepoError(f"{name}: truncated or corrupt ar archive")
        try:
            size = int(header[48:58].decode("ascii"))
        except ValueError as exc:
            raise RepoError(f"{name}: corrupt ar member size") from exc
        data = blob[pos + 60 : pos + 60 + size]
        if len(data) < size:
            raise RepoError(f"{name}: truncated ar member")
        member = header[:16].decode("ascii", "replace").rstrip(" ")
        if member.startswith("#1/"):  # BSD: the name leads the data
            length = int(member[3:])
            member = data[:length].decode("utf-8", "replace").rstrip("\0")
            data = data[length:]
        else:
            member = member.rstrip("/")  # GNU ends names with "/"
        yield member, data
        pos += 60 + size + (size % 2)


def read_control_pure(deb: Path) -> str:
    """The control file of `deb`, read with the stdlib only."""
    for member, data in _ar_members(deb.read_bytes(), deb.name):
        if not member.startswith("control.tar"):
            continue
        try:
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as tar:
                for info in tar.getmembers():
                    if info.name in ("./control", "control") and info.isfile():
                        if info.size > MAX_CONTROL_BYTES:
                            raise RepoError(f"{deb.name}: control file too large")
                        return tar.extractfile(info).read().decode("utf-8")
        except (tarfile.TarError, EOFError, OSError, lzma.LZMAError) as exc:
            raise RepoError(f"{deb.name}: unreadable {member}: {exc}") from exc
        except UnicodeDecodeError as exc:
            raise RepoError(f"{deb.name}: control file is not UTF-8") from exc
        raise RepoError(f"{deb.name}: {member} has no control file")
    raise RepoError(f"{deb.name}: no control.tar member")


def read_control(deb: Path) -> str:
    if shutil.which("dpkg-deb"):
        return read_control_dpkg(deb)
    return read_control_pure(deb)


def parse_control(text: str, name: str = "control") -> list[tuple[str, str]]:
    """Ordered (field, value) pairs of one control paragraph.

    A continuation line is kept in the value as "\\n" plus the line, leading
    space included, so `f"{field}: {value}"` writes it back unchanged.
    """
    fields: list[tuple[str, str]] = []
    seen: set[str] = set()
    ended = False
    for line in text.splitlines():
        if not line.strip():
            ended = bool(fields)
            continue
        if ended:
            raise RepoError(f"{name}: control has more than one paragraph")
        if line[0] in " \t":
            if not fields:
                raise RepoError(f"{name}: control starts with a continuation line")
            key, value = fields[-1]
            fields[-1] = (key, value + "\n" + line.rstrip())
            continue
        key, sep, value = line.partition(":")
        if not sep or not FIELD_NAME.fullmatch(key):
            raise RepoError(f"{name}: bad control line {line!r}")
        if key.lower() in seen:
            raise RepoError(f"{name}: duplicate field {key}")
        seen.add(key.lower())
        fields.append((key, value.strip()))
    return fields


def describe(deb: Path) -> list[tuple[str, str]]:
    """The Packages stanza of one .deb."""
    if not SAFE_NAME.fullmatch(deb.name):
        raise RepoError(f"{deb.name}: unsafe file name (allowed: {SAFE_NAME.pattern})")
    fields = parse_control(read_control(deb), deb.name)
    values = dict(fields)
    missing = [f for f in REQUIRED_FIELDS if not values.get(f)]
    if missing:
        raise RepoError(f"{deb.name}: control is missing {', '.join(missing)}")
    if values["Architecture"] not in ARCHITECTURES:
        raise RepoError(
            f"{deb.name}: Architecture {values['Architecture']} is not iphoneos-arm64"
        )
    data = deb.read_bytes()
    stanza = [(k, v) for k, v in fields if k.lower() not in DROPPED_FIELDS]
    stanza += [
        ("Filename", f"debs/{deb.name}"),
        ("Size", str(len(data))),
        ("MD5sum", hashlib.md5(data).hexdigest()),
        ("SHA1", hashlib.sha1(data).hexdigest()),
        ("SHA256", hashlib.sha256(data).hexdigest()),
    ]
    return stanza


def render_stanza(fields: list[tuple[str, str]]) -> str:
    return "".join(f"{k}: {v}\n" for k, v in fields)


def compressed(packages: bytes) -> dict[str, bytes]:
    """Packages and its compressed copies; mtime 0 keeps gzip reproducible."""
    return {
        "Packages": packages,
        "Packages.gz": gzip.compress(packages, compresslevel=9, mtime=0),
        "Packages.bz2": bz2.compress(packages, 9),
        "Packages.xz": lzma.compress(packages, preset=9),
    }


def build_date() -> str:
    raw = os.environ.get("SOURCE_DATE_EPOCH")
    if raw is None:
        return email.utils.formatdate(time.time(), usegmt=True)
    if not raw.isdigit():
        raise RepoError(f"SOURCE_DATE_EPOCH must be whole seconds, got {raw!r}")
    return email.utils.formatdate(int(raw), usegmt=True)


def render_release(files: dict[str, bytes], date: str) -> str:
    lines = [f"{k}: {v}" for k, v in RELEASE_FIELDS] + [f"Date: {date}"]
    for section, algo in HASHES:
        lines.append(f"{section}:")
        for name in sorted(files):
            blob = files[name]
            lines.append(f" {hashlib.new(algo, blob).hexdigest()} {len(blob)} {name}")
    return "\n".join(lines) + "\n"


def _description_html(value: str) -> str:
    """A Debian Description: first line is the summary, " ." a blank line."""
    paragraphs = []
    for line in value.split("\n"):
        text = line.strip()
        paragraphs.append("" if text == "." else text)
    body = "\n".join(paragraphs).strip()
    return "".join(f"<p>{html.escape(p)}</p>" for p in body.split("\n") if p)


def _person(value: str) -> str:
    """The name part of "name <email>": the page shows no address."""
    return value.split("<", 1)[0].strip()


def render_depiction(stanzas: list[list[tuple[str, str]]]) -> str:
    url = html.escape(REPO_URL)
    items = []
    for stanza in stanzas:
        v = dict(stanza)
        title = html.escape(v.get("Name") or v["Package"])
        rows = [
            ("Version", v["Version"]),
            ("Package", v["Package"]),
            ("Section", v.get("Section", "")),
            ("Requires", v.get("Depends", "")),
            ("Author", _person(v.get("Author") or v["Maintainer"])),
        ]
        table = "".join(
            f"<tr><th>{html.escape(k)}</th><td>{html.escape(val)}</td></tr>"
            for k, val in rows
            if val
        )
        homepage = v.get("Homepage", "")
        link = (
            f'<p><a href="{html.escape(homepage)}">Project page</a></p>'
            if homepage.startswith("https://")
            else ""
        )
        items.append(
            f"<section><h2>{title}</h2>{_description_html(v['Description'])}"
            f"<table>{table}</table>{link}</section>"
        )
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Timbre repo</title>
<style>
body {{ background: #0b0d12; color: #e8eaf0; font: 16px/1.5 -apple-system, sans-serif;
  margin: 0 auto; max-width: 40rem; padding: 1.5rem; }}
a {{ color: #22e4f0; }}
code {{ background: #161a23; padding: .1rem .3rem; border-radius: 4px; }}
.add {{ display: inline-block; background: #2f6bff; color: #fff; padding: .5rem 1rem;
  border-radius: 8px; text-decoration: none; margin: .25rem .5rem .25rem 0; }}
section {{ border-top: 1px solid #222838; margin-top: 1.5rem; }}
th {{ text-align: left; padding-right: 1rem; color: #9aa3b5; font-weight: normal; }}
</style>
</head>
<body>
<h1>Timbre repo</h1>
<p>Add this repo to your package manager: <code>{url}</code></p>
<p><a class="add" href="sileo://source/{url}">Add to Sileo</a>
<a class="add" href="zbra://sources/add/{url}">Add to Zebra</a></p>
{"".join(items)}
</body>
</html>
"""


def build(debs_dir: Path, out_dir: Path) -> int:
    """Writes the repo; returns the number of packages."""
    if not debs_dir.is_dir():
        raise RepoError(f"{debs_dir}: not a folder")
    if out_dir.exists() and any(out_dir.iterdir()):
        raise RepoError(f"{out_dir}: must be absent or empty")
    debs = sorted(p for p in debs_dir.iterdir() if p.suffix == ".deb" and p.is_file())
    if not debs:
        raise RepoError(f"{debs_dir}: no .deb files")

    # Check everything before writing anything.
    stanzas = [describe(deb) for deb in debs]
    seen: set[tuple[str, str]] = set()
    for stanza in stanzas:
        v = dict(stanza)
        key = (v["Package"], v["Version"])
        if key in seen:
            raise RepoError(f"{v['Filename']}: {key[0]} {key[1]} is in two .debs")
        seen.add(key)
    date = build_date()
    packages = "\n".join(render_stanza(s) for s in stanzas).encode("utf-8")
    files = compressed(packages)

    (out_dir / "debs").mkdir(parents=True, exist_ok=True)
    for deb in debs:
        shutil.copyfile(deb, out_dir / "debs" / deb.name)
    for name, blob in files.items():
        (out_dir / name).write_bytes(blob)
    (out_dir / "Release").write_text(render_release(files, date), encoding="utf-8")
    (out_dir / "index.html").write_text(render_depiction(stanzas), encoding="utf-8")
    return len(stanzas)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("debs_dir", type=Path, help="folder holding the .debs")
    parser.add_argument("out_dir", type=Path, help="new or empty folder for the repo")
    args = parser.parse_args(argv)
    try:
        count = build(args.debs_dir, args.out_dir)
    except RepoError as exc:
        print(f"make_repo_index: {exc}", file=sys.stderr)
        return 1
    print(f"make_repo_index: {count} package(s) -> {args.out_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
