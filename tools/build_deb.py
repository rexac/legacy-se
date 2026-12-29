#!/usr/bin/env python3
"""Build the ctlte_ims_fix iOS package (.deb) without dpkg-deb.

Output: dist/ctlte_ims_fix_<version>_iphoneos-arm.deb
"""

import argparse
import gzip
import io
import os
import shutil
import stat
import tarfile
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION = "1.0.7"
PKG_ID = "com.ctlte.imsfix"
ARCH = "iphoneos-arm"
OUT_NAME = f"ctlte_ims_fix_{VERSION}_{ARCH}.deb"


def add_path(tar: tarfile.TarFile, src: Path, arcname: str):
    """Add a file/directory tree with uid=0, gid=0, uname=root, gname=wheel."""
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
    elif src.is_symlink():
        ti.type = tarfile.SYMTYPE
        ti.linkname = os.readlink(src)
        ti.mode = 0o777
        tar.addfile(ti)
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
    mtime = 0
    header = (
        f"{name:<16}"
        f"{mtime:<12}"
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


def copy_tree(src: Path, dst: Path):
    for p in src.rglob("*"):
        rel = p.relative_to(src)
        target = dst / rel
        if p.is_dir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            if p.is_symlink():
                os.symlink(os.readlink(p), target)
            else:
                shutil.copy2(p, target)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dylib", default=str(ROOT / "prebuilt" / "ctlte_ims.dylib"))
    ap.add_argument("--out", default=str(ROOT / "dist" / OUT_NAME))
    args = ap.parse_args()

    dylib = Path(args.dylib)
    base_tar = ROOT / "carrier" / "ChinaTelecom_USIM_cn_50.0_base.tar"
    carrier = ROOT / "carrier" / "ChinaTelecom_USIM_cn_carrier.plist"
    override = ROOT / "carrier" / "ChinaTelecom_USIM_cn_overrides_N69.plist"
    overlay = ROOT / "carrier" / "device+carrier+46011+N69AP+50.0.plist"
    plist = ROOT / "src" / "ctlte_ims.plist"
    setstatusbar = ROOT / "prebuilt" / "ctlte_setstatusbar"
    syncprefs = ROOT / "prebuilt" / "ctlte_syncprefs"
    stock_tar = ROOT / "carrier" / "ChinaTelecom_USIM_cn_24.0_stock.tar"
    swap_recover = ROOT / "packaging" / "swap_recover.sh"
    swapwatch_plist = ROOT / "packaging" / "com.ctlte.imsfix.swapwatch.plist"
    postinst = ROOT / "packaging" / "postinst"

    for f in (dylib, base_tar, carrier, override, overlay, plist, setstatusbar, syncprefs, stock_tar, swap_recover, swapwatch_plist, postinst):
        if not f.is_file():
            raise SystemExit(f"missing build input: {f}")

    with tempfile.TemporaryDirectory(prefix="ctlte_ims_deb_") as td:
        tmp = Path(td)
        data_root = tmp / "data"
        ctrl_root = tmp / "control"
        data_root.mkdir()
        ctrl_root.mkdir()

        # Tweak files installed directly into Substrate's DynamicLibraries.
        lib_dir = data_root / "var/stash/_.ioxH0C/DynamicLibraries"
        lib_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(dylib, lib_dir / "ctlte_ims.dylib")
        os.chmod(lib_dir / "ctlte_ims.dylib", 0o755)
        shutil.copy2(plist, lib_dir / "ctlte_ims.plist")
        os.chmod(lib_dir / "ctlte_ims.plist", 0o644)

        # Payload data for postinst (outside /System so dpkg removal does not
        # delete the system carrier bundle).
        share = data_root / "usr/share/ctlte_ims_fix"
        share.mkdir(parents=True, exist_ok=True)
        bundle_dir = share / "ChinaTelecom_USIM_cn.bundle"
        with tarfile.open(base_tar, "r:") as tar:
            members = tar.getmembers()
            if not members:
                raise SystemExit("base bundle tar is empty")
            top = members[0].name.split("/")[0]
            for m in members:
                if m.name == top:
                    continue
                if not m.name.startswith(top + "/"):
                    continue
                rel = m.name[len(top) + 1:]
                if not rel:
                    continue
                target = bundle_dir / rel
                if m.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                elif m.isfile():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    f = tar.extractfile(m)
                    target.write_bytes(f.read() if f else b"")
                    os.chmod(target, m.mode & 0o777)
                elif m.issym():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    if target.exists() or target.is_symlink():
                        target.unlink()
                    os.symlink(m.linkname, target)
        shutil.copy2(carrier, bundle_dir / "carrier.plist")
        shutil.copy2(override, bundle_dir / "overrides_N69.plist")
        shutil.copy2(overlay, share / "device+carrier+46011+N69AP+50.0.plist")
        shutil.copy2(setstatusbar, share / "ctlte_setstatusbar")
        os.chmod(share / "ctlte_setstatusbar", 0o755)
        shutil.copy2(syncprefs, share / "ctlte_syncprefs")
        os.chmod(share / "ctlte_syncprefs", 0o755)
        shutil.copy2(stock_tar, share / "stock_24_bundle.tar")
        os.chmod(share / "stock_24_bundle.tar", 0o644)
        shutil.copy2(swap_recover, share / "swap_recover.sh")
        os.chmod(share / "swap_recover.sh", 0o755)
        launchd_dir = data_root / "Library/LaunchDaemons"
        launchd_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(swapwatch_plist, launchd_dir / "com.ctlte.imsfix.swapwatch.plist")
        os.chmod(launchd_dir / "com.ctlte.imsfix.swapwatch.plist", 0o644)
        for p in bundle_dir.rglob("*"):
            if p.is_file():
                os.chmod(p, 0o644)
        for p in share.rglob("*"):
            if p.is_dir():
                os.chmod(p, 0o755)

        # DEBIAN/control
        control = f"""Package: {PKG_ID}
Name: ctlte_ims_fix
Version: {VERSION}
Architecture: {ARCH}
Description: iOS 9.3.4 China Telecom VoLTE fix (ctlte_ims tweak + carrier config)
Maintainer: local
Author: local
Section: Tweaks
Priority: optional
Depends: mobilesubstrate, firmware (>= 9.0)
"""
        (ctrl_root / "control").write_text(control, encoding="utf-8")
        shutil.copy2(postinst, ctrl_root / "postinst")
        os.chmod(ctrl_root / "postinst", 0o755)

        data_gz = make_tar_gz(data_root)
        ctrl_gz = make_tar_gz(ctrl_root)
        debian_binary = b"2.0\n"

        deb = (
            b"!<arch>\n"
            + ar_member("debian-binary", debian_binary)
            + ar_member("control.tar.gz", ctrl_gz)
            + ar_member("data.tar.gz", data_gz)
        )

        out = Path(args.out)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(deb)
        print(f"Built {out} ({len(deb)} bytes)")
        print(f"Package: {PKG_ID} {VERSION} ({ARCH})")


if __name__ == "__main__":
    main()
