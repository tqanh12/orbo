#!/usr/bin/env python3
"""Regenerate docs/source.json (public, stable releases only) or docs/source-test.json (test builds, private) for AltStore / SideStore / Feather.
Usage: altsource.py <test|stable> <ipa path> <version> <build> <download url> [notes]"""
import json, os, sys, datetime

channel, ipa, version, build, url = sys.argv[1:6]
notes = sys.argv[6] if len(sys.argv) > 6 else ''
stable = channel == 'stable'
out = 'docs/source.json' if stable else 'docs/source-test.json'
base = 'https://tqanh12.github.io/orbo'
now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
size = os.path.getsize(ipa)
ver = {
    'version': version, 'buildVersion': build, 'date': now, 'downloadURL': url, 'size': size,
    'minOSVersion': '17.0',
    'localizedDescription': notes or ('Stable release' if stable else 'Test build ' + build),
}
app = {
    'name': 'Orbo', 'bundleIdentifier': 'app.orbo.Orbo', 'developerName': 'Orbo',
    'subtitle': 'Stremio-addon streaming app',
    'localizedDescription': 'Orbo: a Netflix-style player for Stremio addons.',
    'iconURL': base + '/icon.png', 'tintColor': '5B5BF0',
    'versions': [ver],
    # legacy fields for older AltStore / Feather
    'version': version, 'versionDate': now, 'downloadURL': url, 'size': size,
}
src = {
    'name': 'Orbo' + ('' if stable else ' (test builds)'),
    'identifier': 'app.orbo.source' + ('' if stable else '.test'),
    'subtitle': 'Orbo updates', 'sourceURL': base + '/' + os.path.basename(out),
    'iconURL': base + '/icon.png', 'apps': [app], 'news': [],
}
json.dump(src, open(out, 'w'), indent=2, ensure_ascii=False)
print('wrote', out, size)
