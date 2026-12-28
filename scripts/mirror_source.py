#!/usr/bin/env python3
"""After an official release: docs/source-test.json gets the official entry too (same version, build and IPA link as docs/source.json),
so people on the test source are offered the official release without a new build. The next test build replaces it again."""
import json
s = json.load(open('docs/source.json'))
s['name'] = 'Orbo (test builds)'; s['identifier'] = 'app.orbo.source.test'
s['sourceURL'] = 'https://tqanh12.github.io/orbo/source-test.json'
json.dump(s, open('docs/source-test.json', 'w'), indent=2, ensure_ascii=False)
print('source-test.json now offers', s['apps'][0]['version'], s['apps'][0]['versions'][0]['buildVersion'])
