#!/usr/bin/env python3
"""Apply theme-specific LuCI menus and verify the UniWRT feed fixes."""

from pathlib import Path
import json
import sys


if len(sys.argv) != 2:
    raise SystemExit("usage: apply-openwrt-25.12-theme-menu.py OPENWRT_SOURCE")

root = Path(sys.argv[1])


def replace_once(relative_path: str, old: str, new: str) -> None:
    path = root / relative_path
    source = path.read_text(encoding="utf-8")
    if new in source:
        return
    count = source.count(old)
    if count != 1:
        raise SystemExit(
            f"Expected one patch target in {path}, found {count}; "
            "upstream source may have changed"
        )
    path.write_text(source.replace(old, new, 1), encoding="utf-8")


def replace_all(relative_path: str, old: str, new: str) -> None:
    path = root / relative_path
    source = path.read_text(encoding="utf-8")
    if old not in source:
        if new in source:
            return
        raise SystemExit(
            f"Expected patch target in {path}, found none; "
            "upstream source may have changed"
        )
    path.write_text(source.replace(old, new), encoding="utf-8")


replace_once(
    "feeds/footstrap/luci-theme-footstrap/root/usr/share/luci/menu.d/"
    "luci-theme-footstrap.json",
    '''\t\t"depends": {
\t\t\t"acl": [ "luci-theme-footstrap" ]
\t\t}''',
    '''\t\t"depends": {
\t\t\t"acl": [ "luci-theme-footstrap" ],
\t\t\t"uci": {
\t\t\t\t"luci": {
\t\t\t\t\t"main": { "mediaurlbase": "/luci-static/footstrap" }
\t\t\t\t}
\t\t\t}
\t\t}''',
)

replace_once(
    "feeds/small/luci-theme-argon/root/usr/share/luci/menu.d/"
    "luci-app-argon-config.json",
    '''"uci": { "argon": true }''',
    '''"uci": {
\t\t\t\t"argon": true,
\t\t\t\t"luci": {
\t\t\t\t\t"main": { "mediaurlbase": "/luci-static/argon" }
\t\t\t\t}
\t\t\t}''',
)


# Both custom theme sidebars consume the full LuCI menu tree; omit nodes whose
# theme/ACL dependencies are not satisfied for the active theme.
replace_all(
    "feeds/footstrap/luci-theme-footstrap/htdocs/luci-static/resources/fs-chrome.js",
    "const children = ui.menu.getChildren(node);",
    "const children = ui.menu.getChildren(node).filter((child) => child.satisfied !== false);",
)

replace_all(
    "feeds/small/luci-theme-argon/htdocs/luci-static/resources/menu-argon.js",
    "var children = ui.menu.getChildren(tree);",
    "var children = ui.menu.getChildren(tree).filter(function (child) { return child.satisfied !== false && child.name !== 'footstrap'; });",
)

# UniWRT ships title-free shared routes and adds labels only to its own tree.
# Fail the build if the feed loses these fixes instead of shipping mixed menus.
uniwrt = root / "feeds/uniwrt/luci-theme-uniwrt"
menu = json.loads((uniwrt / "root/usr/share/luci/menu.d/luci-theme-uniwrt.json").read_text(encoding="utf-8"))
for route in ("admin/system/uniwrt", "admin/uniwrt-overview", "admin/uniwrt-netmap"):
    if menu[route].get("title"):
        raise SystemExit(f"UniWRT feed exposes a theme-only route: {route}")
sidebar = (uniwrt / "htdocs/luci-static/resources/menu-uniwrt.js").read_text(encoding="utf-8")
if "withPageTitles" not in sidebar:
    raise SystemExit("UniWRT feed no longer adds its page titles in its own sidebar")


# The dispatcher caches menu dependencies by menu-file metadata. Include the
# active theme in the cache key so UCI-dependent menu visibility updates after
# the theme changes instead of reusing a stale tree.
dispatcher = "feeds/luci/modules/luci-base/ucode/dispatcher.uc"
replace_once(
    dispatcher,
    "\tlet cachefile;\n\n"
    "\tif (indexcache) {\n"
    "\t\tcachefile = sprintf('%s.%08x.json', indexcache, hash_filelist(files));",
    "\tlet cachefile;\n"
    "\tlet active_theme = uci.get('luci', 'main', 'mediaurlbase') || '';\n\n"
    "\tif (indexcache) {\n"
    "\t\tcachefile = sprintf('%s.%08x.json', indexcache,\n"
    "\t\t\thash(active_theme, hash_filelist(files)));",
)

# Apply the UniWRT settings route condition in LuCI without editing its feed.
replace_once(
    dispatcher,
    "\t\t\t\t\t\tnode.satisfied = check_depends(spec);",
    "\t\t\t\t\t\tnode.satisfied = check_depends(spec) &&\n"
    "\t\t\t\t\t\t\t(path != 'admin/system/uniwrt' || "
    "active_theme == '/luci-static/uniwrt');",
)

print("Configured theme-specific LuCI menus, verified UniWRT feed fixes, and cache refresh")
