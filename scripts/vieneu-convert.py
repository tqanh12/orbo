#!/usr/bin/env python3
"""Converts the VieNeu-TTS v3 Turbo pieces the C++ engine (native/vieneu) reads without numpy/JSON:
   heads.bin  float32: text_emb(419x768) audio_emb(16x1024x768) xvec_w(768x192) xvec_b ln_w ln_b (768 each) eps(1)
   tok.txt    byte-level BPE: "B <byte> <id>" x256, then "M <idA> <idB> <idMerged>" in rank order
usage: vieneu-convert.py <model_dir with vieneu_v3_heads.npz + tokenizer.json> <out_dir>"""
import json, sys, os
import numpy as np
src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
z = np.load(os.path.join(src, "vieneu_v3_heads.npz"))
with open(os.path.join(out, "heads.bin"), "wb") as f:
    for k in ("text_emb", "audio_emb", "xvec_w", "xvec_b", "xvec_ln_w", "xvec_ln_b"):
        f.write(z[k].astype("<f4").tobytes())
    f.write(np.array([float(z["xvec_ln_eps"])], dtype="<f4").tobytes())
t = json.load(open(os.path.join(src, "tokenizer.json"), encoding="utf-8"))
vocab, merges = t["model"]["vocab"], t["model"]["merges"]
bs = list(range(ord("!"), ord("~") + 1)) + list(range(ord("¡"), ord("¬") + 1)) + list(range(ord("®"), ord("ÿ") + 1))
cs = bs[:]; n = 0
for b in range(256):
    if b not in bs:
        bs.append(b); cs.append(256 + n); n += 1
b2u = {b: chr(c) for b, c in zip(bs, cs)}
with open(os.path.join(out, "tok.txt"), "w") as f:
    for b in range(256):
        f.write("B %d %d\n" % (b, vocab[b2u[b]]))
    for a, b in merges:
        if isinstance(a, list): a, b = a
        f.write("M %d %d %d\n" % (vocab[a], vocab[b], vocab[a + b]))
print("ok", os.listdir(out))
