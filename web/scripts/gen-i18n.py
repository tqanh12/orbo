#!/usr/bin/env python3
"""Converts the iOS app's Swift string tables into web/src/i18n/<lang>.json: {lang: {key: text}}.
Run: python3 web/scripts/gen-i18n.py  (from the repo root)"""
import re, json, glob, os, sys
src = os.path.join(os.path.dirname(__file__), '..', '..', 'Sources', 'Orbo')
out = {}
def unesc(s):
    return s.replace('\\"', '"').replace('\\n', '\n').replace('\\\\', '\\')
S = r'"((?:[^"\\]|\\.)*)"'
# multi-language tables: "key": ["en": "..", "vi": ".."]
for f in ['Loc.swift', 'Loc2.swift']:
    for line in open(os.path.join(src, f), encoding='utf-8'):
        m = re.match(r'\s*' + S + r':\s*\[(.*)\],?\s*$', line)
        if not m: continue
        key = unesc(m.group(1))
        for lm in re.finditer(r'"([a-z]{2})":\s*' + S, m.group(2)):
            out.setdefault(lm.group(1), {})[key] = unesc(lm.group(2))
# per-language tables: "key": "text"
for f in glob.glob(os.path.join(src, 'LocL*.swift')):
    lang = re.search(r'LocL(\w\w)\.swift', f).group(1).lower()
    for line in open(f, encoding='utf-8'):
        m = re.match(r'\s*' + S + r':\s*' + S + r',?\s*$', line)
        if m: out.setdefault(lang, {})[unesc(m.group(1))] = unesc(m.group(2))
# %@ -> %s style placeholders stay as-is; the web replaces %@ itself
d = os.path.join(os.path.dirname(__file__), '..', 'src', 'i18n'); os.makedirs(d, exist_ok=True)
for lang, tbl in out.items():
    json.dump(tbl, open(os.path.join(d, lang + '.json'), 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
print({k: len(v) for k, v in out.items()})
