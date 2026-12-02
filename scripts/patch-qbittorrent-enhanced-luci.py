#!/usr/bin/env python3
"""Align the feed's qBittorrent LuCI page with this firmware's backend."""

from pathlib import Path
import sys


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: patch-qbittorrent-enhanced-luci.py OPENWRT_SOURCE")

    view = (
        Path(sys.argv[1]) / "feeds/kiddin9/luci-app-qbittorrent-enhanced"
        / "htdocs/luci-static/resources/view/qbittorrent/config.js"
    )
    content = view.read_text(encoding="utf-8")
    updates = (
        ("Default login username is <code>admin</code> and password is <code>adminadmin</code>.",
         "Log in as <code>admin</code> with the temporary password from the system log, "
         "then set a permanent password in the WebUI."),
        ("o.default = '/mnt/download';", "o.default = '/mnt/data/Downloads/qBittorrent';"),
    )
    for old, new in updates:
        if new in content:
            continue
        if content.count(old) != 1:
            raise SystemExit(f"Could not locate the expected defaults in {view}")
        content = content.replace(old, new, 1)
    view.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
