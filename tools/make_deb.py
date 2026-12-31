#!/usr/bin/env python3
"""Build the AirDrop Legacy Fix .deb without dpkg-deb.

Output: dist/airdrop_legacy_<version>_iphoneos-arm.deb
"""

import gzip
import io
import os
import stat
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION = "1.5.13"
PKG_ID = "com.airdroplegacy.fix"
ARCH = "iphoneos-arm"
OUT_NAME = f"airdrop_legacy_{VERSION}_{ARCH}.deb"


def add_path(tar: tarfile.TarFile, src: Path, arcname: str):
    st = src.lstat()
    ti = tarfile.TarInfo(arcname)
    ti.uid = 0
    ti.gid = 0
    ti.uname = "root"
    ti.gname = "wheel"
    ti.mtime = 0
    if src.is_dir():
        ti.type = tarfile.DIRTYPE
        ti.mode = 0o755
        tar.addfile(ti)
        for child in sorted(src.iterdir()):
            add_path(tar, child, f"{arcname}/{child.name}")
    elif src.is_file():
        ti.type = tarfile.REGTYPE
        ti.mode = stat.S_IMODE(st.st_mode)
        data = src.read_bytes()
        ti.size = len(data)
        tar.addfile(ti, io.BytesIO(data))
    else:
        raise RuntimeError(f"unsupported file type: {src}")


def make_tar_gz(src_dir: Path) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as tar:
        for child in sorted(src_dir.iterdir()):
            add_path(tar, child, child.name)
    raw = buf.getvalue()
    out = io.BytesIO()
    with gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as gz:
        gz.write(raw)
    return out.getvalue()


def ar_member(name: str, data: bytes) -> bytes:
    header = (
        f"{name:<16}"
        f"{0:<12}"
        f"{0:<6}"
        f"{0:<6}"
        f"{100644:<8}"
        f"{len(data):<10}"
        "`\n"
    ).encode("ascii")
    out = header + data
    if len(data) % 2:
        out += b"\n"
    return out


def main():
    dylib = ROOT / "build" / "airdrop_legacy.dylib"
    plist = ROOT / "build" / "airdrop_legacy.plist"
    control_tpl = ROOT / "packaging" / "control"
    postinst = ROOT / "packaging" / "postinst"
    postrm = ROOT / "packaging" / "postrm"
    for f in (dylib, plist, control_tpl, postinst, postrm):
        if not f.is_file():
            raise SystemExit(f"missing build input: {f}")

    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="airdrop_legacy_deb_") as td:
        tmp = Path(td)
        data_root = tmp / "data"
        ctrl_root = tmp / "control"
        data_root.mkdir()
        ctrl_root.mkdir()

        lib_dir = data_root / "Library/MobileSubstrate/DynamicLibraries"
        lib_dir.mkdir(parents=True, exist_ok=True)
        (lib_dir / "airdrop_legacy.dylib").write_bytes(dylib.read_bytes())
        os.chmod(lib_dir / "airdrop_legacy.dylib", 0o755)
        (lib_dir / "airdrop_legacy.plist").write_bytes(plist.read_bytes())
        os.chmod(lib_dir / "airdrop_legacy.plist", 0o644)

        control = control_tpl.read_text(encoding="utf-8")
        # Keep the package metadata in sync with the Python constants.
        lines = []
        for line in control.splitlines():
            if line.startswith("Package: "):
                line = f"Package: {PKG_ID}"
            elif line.startswith("Version: "):
                line = f"Version: {VERSION}"
            elif line.startswith("Architecture: "):
                line = f"Architecture: {ARCH}"
            lines.append(line)
        control = "\n".join(lines) + "\n"
        installed_size = sum(
            p.stat().st_size for p in data_root.rglob("*") if p.is_file()
        ) // 1024
        control += f"Installed-Size: {installed_size}\n"
        (ctrl_root / "control").write_text(control, encoding="utf-8")
        for name, src in (("postinst", postinst), ("postrm", postrm)):
            (ctrl_root / name).write_bytes(src.read_bytes())
            os.chmod(ctrl_root / name, 0o755)

        data_gz = make_tar_gz(data_root)
        ctrl_gz = make_tar_gz(ctrl_root)
        deb = (
            b"!<arch>\n"
            + ar_member("debian-binary", b"2.0\n")
            + ar_member("control.tar.gz", ctrl_gz)
            + ar_member("data.tar.gz", data_gz)
        )
        out = dist / OUT_NAME
        out.write_bytes(deb)
        print(f"built {out} ({len(deb)} bytes)")


if __name__ == "__main__":
    main()
