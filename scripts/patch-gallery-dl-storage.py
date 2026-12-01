#!/usr/bin/env python3
"""Require the RAX3000M data partition for gallery-dl downloads placed on it."""

from pathlib import Path
import sys


if len(sys.argv) != 2:
    raise SystemExit("usage: patch-gallery-dl-storage.py OPENWRT_SOURCE")

launcher = (
    Path(sys.argv[1])
    / "feeds/gallerydl/luci-app-gallery-dl/root/usr/libexec/gallery-dl-webui.py"
)
source = launcher.read_text()
original = "    path = path.resolve()\n    for protected in protected_paths:\n"
replacement = '''    selected = Path(os.path.abspath(path))
    path = path.resolve()
    mounts = (Path("/mnt/data"), Path("/data"))
    if any(candidate.is_relative_to(mount) for mount in mounts for candidate in (selected, path)):
        try:
            device = os.stat("/dev/mmcblk0p6")
            on_data = path.stat().st_dev == device.st_rdev
            writable = not (os.statvfs(path).f_flag & os.ST_RDONLY)
        except OSError:
            on_data = writable = False
        if not (on_data and writable):
            raise ValueError(f"Download directory needs the writable eMMC data partition: {value}")
    for protected in protected_paths:
'''
if replacement not in source:
    if source.count(original) != 1:
        raise SystemExit(f"Could not locate download path validation in {launcher}")
    launcher.write_text(source.replace(original, replacement, 1))
