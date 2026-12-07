// Exercise the feed's render entry point with the LuCI menu contract.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

function node() {
    return { appendChild() {}, insertBefore() {}, addEventListener() {} };
}

function linksFor(settingsAllowed) {
    const links = new Set();
    const settings = { satisfied: settingsAllowed };
    const system = { title: 'System', satisfied: true, children: {
        uniwrt: settings,
        footstrap: { title: 'Footstrap', satisfied: false },
        'argon-config': { title: 'Argon Config', satisfied: false }
    } };
    const document = {
        documentElement: { getAttribute: () => null },
        getElementById: id => id === 'u-rail-nav' ? node() : null,
        importNode: node
    };
    const getChildren = parent => Object.entries(parent.children || {})
        .filter(([, entry]) => entry.satisfied && entry.title)
        .map(([name, entry]) => ({ ...entry, name }));
    const context = {
        document, DOMParser: class { parseFromString() { return {}; } },
        baseclass: { extend: value => value }, ui: { menu: { getChildren } },
        L: { env: { dispatchpath: [], requestpath: [] }, url: (...parts) => parts.join('/') },
        _: text => text, requestAnimationFrame() {},
        E(tag, attrs) {
            if (tag === 'a') links.add(attrs.href);
            return node();
        }
    };
    const src = fs.readFileSync(process.argv[2], 'utf8');
    const menu = vm.runInNewContext('(function(){' + src + '\n})()', context);
    menu.render({ children: { admin: { children: { system } } } });
    assert.equal(settings.title, undefined, 'Shared menu acquired a UniWRT title');
    return links;
}
const visible = linksFor(true);
assert(visible.has('admin/system/uniwrt'));
assert(!visible.has('admin/system/footstrap'));
assert(!visible.has('admin/system/argon-config'));
assert(!linksFor(false).has('admin/system/uniwrt'));
