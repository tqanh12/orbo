"""Sends a checkout's outside hosts to the made-up server. prepare.py FOLDER"""
import pathlib, sys
root = pathlib.Path(sys.argv[1]); L = "http://127.0.0.1:5399"
for f in [*(root / "android/app/src").rglob("*.kt"), *(root / "Sources/Orbo").glob("*.swift")]:
    s = t = f.read_text()
    for h in ("cinesense.cinesense.workers.dev", "api.mdblist.com", "v3-cinemeta.strem.io"): t = t.replace("https://" + h, f"{L}/x/{h}")
    if f.name == "Config.swift": t = t.replace("__SUPABASE_URL__", L).replace("__SUPABASE_ANON_KEY__", "test")
    if s != t: f.write_text(t); print("changed", f)
g = root / "android/app/build.gradle.kts"; s = g.read_text(); a = 'abiFilters += listOf("arm64-v8a", "armeabi-v7a")'; assert a in s
g.write_text(s.replace(a, 'abiFilters += listOf("x86", "x86_64")'))
