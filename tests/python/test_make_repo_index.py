"""Tests for scripts/make_repo_index.py, the Sileo/Cydia repo index builder.

Each test builds tiny synthetic .debs with the system `ar` and `tar`, so the
tests need no real package and no network. Plain `unittest`, so they run with
`python3 -m unittest discover -s tests/python` (CI) or with pytest.
"""

import bz2
import gzip
import hashlib
import importlib.util
import io
import lzma
import os
import shutil
import subprocess
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT = ROOT / "scripts" / "make_repo_index.py"

_spec = importlib.util.spec_from_file_location("make_repo_index", SCRIPT)
mri = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mri)

FIXED_EPOCH = "1797292800"  # 2026-12-15 00:00:00 UTC
FIXED_DATE = "Tue, 15 Dec 2026 00:00:00 GMT"

CONTROL = """\
Package: com.example.tiny
Name: Tiny Example
Version: 1.0.0~beta1
Architecture: iphoneos-arm64
Description: A tiny synthetic package.
 Its second description line.
Maintainer: example <example@users.noreply.github.com>
Author: example <example@users.noreply.github.com>
Section: Tweaks
Depends: firmware (>= 15.0)
"""


def build_deb(directory: Path, filename: str, control: str) -> Path:
    """Builds a minimal .deb (debian-binary, control.tar.gz, data.tar.gz)."""
    work = Path(tempfile.mkdtemp(dir=directory.parent))
    (work / "ctrl").mkdir()
    (work / "ctrl" / "control").write_text(control)
    (work / "data").mkdir()
    (work / "data" / "hello.txt").write_text("hello\n")
    (work / "debian-binary").write_text("2.0\n")
    env = dict(os.environ, COPYFILE_DISABLE="1")  # no macOS ._ files
    subprocess.run(
        ["tar", "-czf", "control.tar.gz", "-C", "ctrl", "./control"],
        cwd=work,
        env=env,
        check=True,
    )
    subprocess.run(
        ["tar", "-czf", "data.tar.gz", "-C", "data", "."],
        cwd=work,
        env=env,
        check=True,
    )
    out = directory / filename
    # S: no symbol table (macOS ar would otherwise put __.SYMDEF first).
    subprocess.run(
        ["ar", "rcS", str(out), "debian-binary", "control.tar.gz", "data.tar.gz"],
        cwd=work,
        check=True,
        capture_output=True,
    )
    shutil.rmtree(work)
    return out


def parse_stanzas(text: str) -> list[dict[str, str]]:
    stanzas = []
    for block in text.strip("\n").split("\n\n"):
        fields: dict[str, str] = {}
        key = None
        for line in block.split("\n"):
            if line.startswith(" ") and key:
                fields[key] += "\n" + line
            else:
                key, _, value = line.partition(":")
                fields[key] = value.strip()
        stanzas.append(fields)
    return stanzas


def release_hashes(release: str, section: str) -> dict[str, tuple[str, int]]:
    """{name: (hash, size)} from one hash section of a Release file."""
    out: dict[str, tuple[str, int]] = {}
    in_section = False
    for line in release.split("\n"):
        if line.startswith(section + ":"):
            in_section = True
            continue
        if in_section and line.startswith(" "):
            digest, size, name = line.split()
            out[name] = (digest, int(size))
        else:
            in_section = False
    return out


class RepoIndexTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.debs = self.tmp / "debs"
        self.debs.mkdir()
        self.out = self.tmp / "repo"
        self._old_epoch = os.environ.get("SOURCE_DATE_EPOCH")
        os.environ["SOURCE_DATE_EPOCH"] = FIXED_EPOCH

    def tearDown(self):
        shutil.rmtree(self.tmp)
        if self._old_epoch is None:
            os.environ.pop("SOURCE_DATE_EPOCH", None)
        else:
            os.environ["SOURCE_DATE_EPOCH"] = self._old_epoch

    def run_script(self, *extra: str) -> tuple[int, str]:
        err = io.StringIO()
        with redirect_stderr(err), redirect_stdout(io.StringIO()):
            code = mri.main([str(self.debs), str(self.out), *extra])
        return code, err.getvalue()

    def test_packages_fields_and_hashes(self):
        deb = build_deb(self.debs, "tiny_1.0.0~beta1_iphoneos-arm64.deb", CONTROL)
        code, err = self.run_script()
        self.assertEqual(code, 0, err)

        (stanza,) = parse_stanzas((self.out / "Packages").read_text())
        data = deb.read_bytes()
        self.assertEqual(stanza["Package"], "com.example.tiny")
        self.assertEqual(stanza["Name"], "Tiny Example")
        self.assertEqual(stanza["Version"], "1.0.0~beta1")
        self.assertEqual(stanza["Architecture"], "iphoneos-arm64")
        self.assertEqual(
            stanza["Description"],
            "A tiny synthetic package.\n Its second description line.",
        )
        self.assertEqual(stanza["Filename"], "debs/" + deb.name)
        self.assertEqual(stanza["Size"], str(len(data)))
        self.assertEqual(stanza["MD5sum"], hashlib.md5(data).hexdigest())
        self.assertEqual(stanza["SHA1"], hashlib.sha1(data).hexdigest())
        self.assertEqual(stanza["SHA256"], hashlib.sha256(data).hexdigest())
        # The .deb is copied where Filename points, byte for byte.
        self.assertEqual((self.out / stanza["Filename"]).read_bytes(), data)

    def test_release_lists_compressed_hashes(self):
        build_deb(self.debs, "tiny.deb", CONTROL)
        code, err = self.run_script()
        self.assertEqual(code, 0, err)

        packages = (self.out / "Packages").read_bytes()
        self.assertEqual(
            gzip.decompress((self.out / "Packages.gz").read_bytes()), packages
        )
        self.assertEqual(
            bz2.decompress((self.out / "Packages.bz2").read_bytes()), packages
        )
        self.assertEqual(
            lzma.decompress((self.out / "Packages.xz").read_bytes()), packages
        )

        release = (self.out / "Release").read_text()
        head = parse_stanzas(release.split("\nMD5Sum:")[0])[0]
        self.assertEqual(head["Origin"], "Timbre")
        self.assertEqual(head["Label"], "Timbre")
        self.assertEqual(head["Suite"], "stable")
        self.assertEqual(head["Codename"], "ios")
        self.assertEqual(head["Architectures"], "iphoneos-arm64")
        self.assertEqual(head["Components"], "main")
        self.assertEqual(head["Date"], FIXED_DATE)

        names = ["Packages", "Packages.gz", "Packages.bz2", "Packages.xz"]
        for section, algo in (
            ("MD5Sum", "md5"),
            ("SHA1", "sha1"),
            ("SHA256", "sha256"),
        ):
            listed = release_hashes(release, section)
            self.assertEqual(sorted(listed), sorted(names), section)
            for name in names:
                blob = (self.out / name).read_bytes()
                self.assertEqual(
                    listed[name], (hashlib.new(algo, blob).hexdigest(), len(blob))
                )

    def test_drops_the_controls_own_generated_fields_in_any_case(self):
        stale = "Filename: elsewhere.deb\nMD5Sum: 0\nsha1: 0\nSha256: 0\nSHA512: 0\nsize: 1\n"
        deb = build_deb(self.debs, "tiny.deb", CONTROL + stale)
        code, err = self.run_script()
        self.assertEqual(code, 0, err)
        text = (self.out / "Packages").read_text()
        keys = [
            line.split(":")[0].lower()
            for line in text.splitlines()
            if not line.startswith(" ")
        ]
        for key in ("filename", "size", "md5sum", "sha1", "sha256"):
            self.assertEqual(keys.count(key), 1, key)
        self.assertNotIn("sha512", keys)
        (stanza,) = parse_stanzas(text)
        self.assertEqual(stanza["SHA256"], hashlib.sha256(deb.read_bytes()).hexdigest())

    def test_skips_non_deb_files(self):
        build_deb(self.debs, "tiny.deb", CONTROL)
        (self.debs / "README.txt").write_text("not a package\n")
        (self.debs / "notes.deb.txt").write_text("not a package either\n")
        (self.debs / "subdir.deb").mkdir()
        code, err = self.run_script()
        self.assertEqual(code, 0, err)
        stanzas = parse_stanzas((self.out / "Packages").read_text())
        self.assertEqual([s["Filename"] for s in stanzas], ["debs/tiny.deb"])
        self.assertEqual(
            sorted(p.name for p in (self.out / "debs").iterdir()), ["tiny.deb"]
        )

    def test_several_debs_sorted_by_file_name(self):
        build_deb(
            self.debs, "b.deb", CONTROL.replace("com.example.tiny", "com.example.b")
        )
        build_deb(
            self.debs, "a.deb", CONTROL.replace("com.example.tiny", "com.example.a")
        )
        code, err = self.run_script()
        self.assertEqual(code, 0, err)
        stanzas = parse_stanzas((self.out / "Packages").read_text())
        self.assertEqual(
            [s["Package"] for s in stanzas], ["com.example.a", "com.example.b"]
        )
        self.assertEqual([s["Filename"] for s in stanzas], ["debs/a.deb", "debs/b.deb"])

    def test_rejects_missing_required_field(self):
        for field in mri.REQUIRED_FIELDS:
            with self.subTest(field=field):
                for stale in self.debs.iterdir():
                    stale.unlink()
                control = "".join(
                    line + "\n"
                    for line in CONTROL.splitlines()
                    if not line.startswith(field + ":") and not line.startswith(" ")
                )
                build_deb(self.debs, "broken.deb", control)
                code, err = self.run_script()
                self.assertEqual(code, 1)
                self.assertIn("broken.deb", err)
                self.assertIn(field, err)
                self.assertFalse((self.out / "Packages").exists())

    def test_rejects_an_empty_folder(self):
        code, err = self.run_script()
        self.assertEqual(code, 1)
        self.assertIn("no .deb", err)

    def test_rejects_unsafe_file_name(self):
        build_deb(self.debs, "bad name.deb", CONTROL)
        code, err = self.run_script()
        self.assertEqual(code, 1)
        self.assertIn("bad name.deb", err)

    def test_rejects_a_file_that_is_not_an_ar_archive(self):
        (self.debs / "fake.deb").write_bytes(b"not an archive")
        code, err = self.run_script()
        self.assertEqual(code, 1)
        self.assertIn("fake.deb", err)

    def test_output_is_deterministic(self):
        build_deb(self.debs, "tiny.deb", CONTROL)
        self.assertEqual(self.run_script()[0], 0)
        first = {p.name: p.read_bytes() for p in self.out.iterdir() if p.is_file()}
        shutil.rmtree(self.out)
        self.assertEqual(self.run_script()[0], 0)
        second = {p.name: p.read_bytes() for p in self.out.iterdir() if p.is_file()}
        self.assertEqual(first, second)
        self.assertIn("index.html", first)

    def test_depiction_page_escapes_control_text(self):
        build_deb(
            self.debs,
            "tiny.deb",
            CONTROL.replace(
                "A tiny synthetic package.", "<script>alert(1)</script> & more"
            ),
        )
        self.assertEqual(self.run_script()[0], 0)
        page = (self.out / "index.html").read_text()
        self.assertNotIn("<script>", page)
        self.assertIn("&lt;script&gt;alert(1)&lt;/script&gt; &amp; more", page)
        self.assertIn("Tiny Example", page)
        self.assertIn("1.0.0~beta1", page)
        self.assertIn(mri.REPO_URL, page)
        self.assertNotIn("@", page.replace("example@users.noreply.github.com", ""))

    def test_repo_url_is_the_public_pages_url(self):
        self.assertEqual(mri.REPO_URL, "https://twomee.github.io/Timbre/")

    def test_pure_python_reader_handles_gnu_and_bsd_names(self):
        deb = build_deb(self.debs, "tiny.deb", CONTROL)
        self.assertEqual(
            mri.parse_control(mri.read_control_pure(deb))[0],
            ("Package", "com.example.tiny"),
        )

        # Rebuild the same members by hand: GNU names end in "/", BSD long
        # names are "#1/<len>" with the name at the start of the data.
        members = _ar_members(deb.read_bytes())
        for style in ("gnu", "bsd"):
            with self.subTest(style=style):
                path = self.debs / f"{style}.deb"
                path.write_bytes(_ar_build(members, style))
                fields = dict(mri.parse_control(mri.read_control_pure(path)))
                self.assertEqual(fields["Version"], "1.0.0~beta1")

    @unittest.skipUnless(shutil.which("dpkg-deb"), "dpkg-deb not installed")
    def test_dpkg_and_pure_python_readers_agree(self):
        deb = build_deb(self.debs, "tiny.deb", CONTROL)
        self.assertEqual(
            dict(mri.parse_control(mri.read_control_dpkg(deb))),
            dict(mri.parse_control(mri.read_control_pure(deb))),
        )


def _ar_members(blob: bytes) -> list[tuple[str, bytes]]:
    assert blob.startswith(b"!<arch>\n")
    pos, members = 8, []
    while pos < len(blob):
        header = blob[pos : pos + 60]
        name = header[:16].decode().rstrip(" ").rstrip("/")
        size = int(header[48:58].decode())
        data = blob[pos + 60 : pos + 60 + size]
        if name.startswith("#1/"):
            n = int(name[3:])
            name, data = data[:n].decode().rstrip("\0"), data[n:]
        members.append((name, data))
        pos += 60 + size + (size % 2)
    return members


def _ar_build(members: list[tuple[str, bytes]], style: str) -> bytes:
    out = bytearray(b"!<arch>\n")
    for name, data in members:
        if style == "bsd":
            raw = name.encode()
            field, data = f"#1/{len(raw)}", raw + data
        else:
            field = name + "/"
        header = f"{field:<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(data):<10}`\n"
        out += header.encode() + data + (b"\n" if len(data) % 2 else b"")
    return bytes(out)


if __name__ == "__main__":
    unittest.main()
