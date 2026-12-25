#!/usr/bin/env python3
"""Drives the Android app in an emulator: python3 android.py phone|tv OLD.apk NEW.apk. Temporary, not for main."""
import base64, json, re, subprocess, sys, time, urllib.request, xml.etree.ElementTree as ET
import uiautomator2 as u2

kind, OLD, NEW = sys.argv[1:4]; part = (sys.argv + ["all"])[4]
PKG = "app.orbo.tv" if kind == "tv" else "app.orbo.android"
S = "http://127.0.0.1:5399"
results, shots = [], []

def sh(*a, check=True):
    r = subprocess.run(["adb", *a], capture_output=True, text=True)
    if check and r.returncode: raise RuntimeError(" ".join(a) + ": " + r.stdout + r.stderr)
    return r.stdout
def server(path, data=None):
    r = urllib.request.Request(S + path, data=None if data is None else json.dumps(data).encode(), headers={"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=20))
def account(name): return next((p for p in server("/test/state")["profiles"] if p["name"] == name), None)
def note(what, v): print(f"INFO {what}: {v}", flush=True)
def check(what, ok, more=""):
    results.append((what, bool(ok))); print(f"{'PASS' if ok else 'FAIL'} {what} {more}", flush=True)

for i in range(5):
    try: d = u2.connect(); d.info; break
    except Exception as e: print("u2:", e); time.sleep(5)
d.settings["wait_timeout"] = 15
W, H = d.window_size()

def shot(name):
    p = f"shots/{kind}-{name}.jpg"; im = d.screenshot(); im.thumbnail((900, 900)); im.convert("RGB").save(p, quality=60); shots.append(p)
def nodes():
    out = []
    for _ in range(3):
        try: root = ET.fromstring(d.dump_hierarchy()); break
        except Exception as e: print("dump:", e); time.sleep(1)
    else: return out
    for n in root.iter("node"):
        m = re.findall(r"-?\d+", n.get("bounds", ""))
        if len(m) == 4: out.append((n, *map(int, m)))
    return out
def token(s):
    m = re.match(r"Mine ([A-J])\b", s)
    if m: return "M" + m[1]
    m = re.match(r"(Films|Shows) ([A-F])\b", s)
    if m: return m[1][0] + m[2]
    if "Netflix" in s: return None
    if re.match(r"Top 10 Films Today", s): return "T10F"
    if re.match(r"Top 10 Series Today", s): return "T10S"
    return None
def rows_now():
    r = []
    for n, l, t, rr, b in nodes():
        k = token(n.get("text") or "")
        if k and b > t and t < H and b > 0: r.append((t, k))
    out = []
    for _, k in sorted(r):
        if k not in out: out.append(k)
    return out
def text(s, wait=15, exact=True):
    e = d(text=s) if exact else d(textContains=s)
    if not e.wait(timeout=wait): shot("missing"); raise RuntimeError(f"no '{s}' on the screen; there is: " + " | ".join(n.get("text") for n, *_ in nodes() if n.get("text"))[:1500])
    return e
def start(first=False):
    sh("shell", "am", "force-stop", PKG); time.sleep(1)
    sh("shell", "monkey", "-p", PKG, "-c", "android.intent.category.LEANBACK_LAUNCHER" if kind == "tv" else "android.intent.category.LAUNCHER", "1")
def install(apk, again=False):
    sh("shell", "settings", "put", "global", "hide_error_dialogs", "1"); sh("install", "-r", "-g", apk); sh("reverse", "tcp:5399", "tcp:5399")
def device_key():
    x = sh("shell", "run-as", PKG, "cat", f"shared_prefs/orbo.xml", check=False)
    m = re.search(r'name="mdblistKey">([^<]*)<', x); return m[1] if m else ""

# ---------------------------------------------------------------- phone
def swipe(up=True, part=0.35):
    a, b = (0.72, 0.72 - part) if up else (0.72 - part, 0.72); d.swipe(0.5, a, 0.5, b, 0.25); time.sleep(0.9)
def collect(n=14):
    out, same = [], 0
    for _ in range(n):
        new = [k for k in rows_now() if k not in out]; out += new; same = 0 if new else same + 1
        if same >= 4: break
        swipe()
    return visible(out)
def visible(l): return [k for k in l if k[0] != 'M' or k == 'MG']   # the other personal rows are empty in a new profile, so Home leaves them out
def tab(name):
    for _ in range(6):   # the tab bar only shows on the first page of a tab; a page slides out slowly on the emulator, and one Back too many leaves the app
        if d(text="Library").wait(timeout=4): break
        note("[tab] no tab bar, going back from", [n.get("text") for n, *_ in nodes() if n.get("text")][:12]); back()
    e = max((x for x in nodes() if (x[0].get("text") or "") == name), key=lambda x: x[4]); d.click((e[1] + e[3]) // 2, (e[2] + e[4]) // 2); time.sleep(1.5)
def back(n=1):
    for _ in range(n): d.press("back"); time.sleep(0.8)
def no_keyboard():
    """An open keyboard would take the swipes for glide typing."""
    if "mInputShown=true" in sh("shell", "dumpsys", "input_method", check=False): back()
def pick(name): text("Choose profile", 40); time.sleep(1); text(name).click(); text("Library", 30); time.sleep(6)
def home_rows():
    tab("Home"); 
    for _ in range(9): swipe(False, 0.45)
    return collect()
def settings(*path):
    tab("Profile"); time.sleep(0.5)
    for p in path: text(p).click(); time.sleep(1.2)
def key_field():
    settings("Settings", "Appearance")
    for _ in range(4):
        e = d(className="android.widget.EditText")
        if e.exists: break
        swipe()
    v = e.get_text() or ""; has = not d(text="MDBList API key").exists and v not in ("", "MDBList API key"); return e, has, v
def shows_key(who, stage):
    e, has, v = key_field(); shot(f"{stage}-key-{who}"); back(2); note(f"[{stage}] key field of {who}", f"{'filled' if has else 'empty'}; on the device: '{device_key()}'"); return has
def cat_list():
    settings("Settings", "Content & Discovery", "Catalogs"); time.sleep(1); r = collect(14); 
    for _ in range(9): swipe(False, 0.45)
    return r
def move_above(what, target):
    """Taps the ▲ of a row until it stands directly above `target`."""
    for _ in range(20):
        ns = nodes(); pos = {token(n.get("text") or ""): (t + b) // 2 for n, l, t, r, b in ns if token(n.get("text") or "")}
        if what not in pos: swipe(part=0.15); continue
        order = sorted((y, k) for k, y in pos.items()); names = [k for _, k in order]
        if target in names and names.index(what) < names.index(target): return
        y = pos[what]; line = [x for x in ns if x[0].get("clickable") == "true" and abs((x[2] + x[4]) // 2 - y) < 45 and x[3] - x[1] < W * 0.3 and x[0].get("checkable") != "true"]
        a = max(line, key=lambda x: x[1]); d.click((a[1] + a[3]) // 2, (a[2] + a[4]) // 2); time.sleep(0.5)
        if y < H * 0.25: swipe(False, 0.15)
def new_profile(name):
    text("Add profile").click(); time.sleep(1.5); d(className="android.widget.EditText").set_text(name); time.sleep(1); no_keyboard()
    for _ in range(6):
        if d(text="Create").exists and d(text="Create").info["bounds"]["bottom"] < H - 20: break
        swipe()
    text("Create").click(); time.sleep(4)
def top_of_home(stage, what):
    """What Home shows right after opening it, without scrolling."""
    tab("Home"); seen = []
    for _ in range(4): time.sleep(2.5); seen.append(rows_now())
    shot(f"{stage}-top-{what}"); note(f"[{stage}] top of Home, {what}", seen); check(f"[{stage}] Home shows rows, {what}", bool(seen[-1]))
def switch(name): tab("Profile"); text("Switch profile").click(); pick(name)

def edit(what, *moves):
    """Moves rows in Settings, then compares the list with Home at once (no restart) and after a restart."""
    cat_list()
    for m in moves: move_above(*m)
    for _ in range(9): swipe(False, 0.45)
    l = collect(14); back(3); return what, l, home_rows()
def cane_cases(stage):
    """The two orders of Cane's photos of 25/12 (19:01 and 19:04): both Top 10 rows first; then the other way round, with the weekly row moved up."""
    out = []
    for what, moves in (("both Top 10 rows on top", (("T10F", "MA"), ("T10S", "MA"))), ("Top 10 swapped, weekly row up", (("T10S", "T10F"), ("MG", "MB")))):
        r = edit(what, *moves); out.append(r); shot(f"{stage}-home-{len(out)}"); note(f"[{stage}] {what}: list", r[1]); note(f"[{stage}] {what}: Home", r[2])
    return out
def phone_case(n):
    """One of the two orders of Cane's photos in the fixed version alone; a short run, because the emulator dies after about 15 minutes."""
    server("/test/reset"); install(NEW); start()
    text("Sign in", 60); f = d(className="android.widget.EditText"); f[0].set_text("cane@test.local"); f[1].set_text("test-only-1234"); time.sleep(0.5)
    text("Sign in").click(); text("Choose profile", 60); new_profile("Moi"); pick("Moi")
    moves = [("T10F", "MA"), ("T10S", "MA")] + ([("T10S", "T10F"), ("MG", "MB")] if n == 2 else [])
    _, l, h = edit("", *moves); shot(f"new-case{n}"); note(f"[new] case {n}: list", l); note(f"[new] case {n}: Home at once", h)
    check(f"case {n}: Home = the list, at once", l == h and l[:2] == (["T10F", "T10S"] if n == 1 else ["T10S", "T10F"])); time.sleep(5)
    start(); pick("Moi"); h = home_rows(); note(f"[new] case {n}: Home after a restart", h); check(f"case {n}: the same after a restart", l == h)
    if n == 1:
        tab("Profile"); text("Switch profile").click(); text("Choose profile", 20); new_profile("Ba"); pick("Ba"); h = home_rows(); note("[new] Home of another new profile", h)
        check("another new profile: default order", h[:4] == ["T10F", "MG", "T10S", "FA"])
def phone():
    if part in ("c1", "c2"): return phone_case(int(part[1]))
    server("/test/reset"); install(OLD); start()
    text("Sign in", 60); f = d(className="android.widget.EditText"); f[0].set_text("cane@test.local"); f[1].set_text("test-only-1234"); time.sleep(0.5)
    text("Sign in").click(); pick("Cane"); shot("old-home-cane"); note("[old] Home of Cane", home_rows())
    e, _, _ = key_field(); e.set_text("test-key-cane"); time.sleep(2); shot("old-key-typed"); back(2)
    tab("Profile"); text("Switch profile").click(); text("Choose profile", 20); new_profile("Moi"); pick("Moi"); top_of_home("old", "new profile")
    old_has = shows_key("Moi", "old"); check("old version shows the bug: Cane's key in the new profile", old_has)
    if part != "new":
        top_of_home("old", "in the new profile")
        for k in cane_cases("old"): check("old version shows the bug: Home differs from the list, " + k[0], k[1] != k[2])
        if part == "old": return
    time.sleep(6)

    install(NEW); start(); pick("Moi")
    check("update: Cane's key is gone from Moi", not shows_key("Moi", "new"))
    a = cat_list(); shot("new-list-before"); note("[new] list of Moi before moving", a); back(3); h = home_rows(); note("[new] Home of Moi before moving", h); check("Home = list before moving", a == h)
    switch("Cane"); check("update: Cane still has the key", shows_key("Cane", "new")); cane = home_rows(); note("[new] Home of Cane", cane); time.sleep(5); cane_saved = account("Cane").get("homeRows")
    switch("Moi"); cat_list(); move_above("T10S", "T10F"); move_above("SC", "FA"); time.sleep(1)
    for _ in range(9): swipe(False, 0.45)
    want = collect(14); shot("new-list-moved"); back(3); h = home_rows(); note("[new] list of Moi after moving", want); note("[new] Home of Moi after moving", h); shot("new-home-moi")
    check("the list changed", want != a); check("Home follows the moved rows", want == h)
    for k in cane_cases("new"): check("Home = the list, " + k[0], k[1] == k[2] and k[1][:2] == (["T10F", "T10S"] if k[0].startswith("both") else ["T10S", "T10F"]))
    want = k[1]; time.sleep(6); start(); pick("Moi"); check("still so after a restart", home_rows() == want)
    check("Moi still has no key after the restart", not shows_key("Moi", "restart"))
    switch("Cane"); check("Cane's order did not change", home_rows() == cane)
    tab("Profile"); text("Switch profile").click(); text("Choose profile", 20); new_profile("Ba"); pick("Ba"); check("a profile made in the new version has no key", not shows_key("Ba", "new"))
    ba = home_rows(); note("[new] Home of Ba", ba); check("and has the default order, not Moi's", ba != want); time.sleep(6)
    c, m, b3 = account("Cane"), account("Moi"), account("Ba")
    check("account: key only in Cane", c["prefs"].get("mdblistKey") == "test-key-cane" and "mdblistKey" not in (m.get("prefs") or {}) and "mdblistKey" not in (b3.get("prefs") or {}), str({p["name"]: p.get("prefs") for p in (c, m, b3)}))
    check("account: Cane's rows untouched", c.get("homeRows") == cane_saved)

# ---------------------------------------------------------------- TV
def row(k, who="moi"): return {"continue": "continue", "T10F": "topMovies", "T10S": "topSeries"}.get(k) or f"cat:community.cinesense.tok{who}|{'movie' if k[0] == 'F' else 'series'}|{'f' if k[0] == 'F' else 's'}{k[1]}"
def tv_profile(i, name, order, prefs):
    p = json.loads(json.dumps(server("/test/state")["profiles"][0])); p["addons"][0].update(id="community.cinesense.tok" + name.lower(), base=S + "/x/cinesense.cinesense.workers.dev/tok" + name.lower()); p.update(id=f"{i}" * 8 + "-1111-4111-8111-" + f"{i}" * 12, name=name, cinesenseToken="tok" + name.lower(), createdAt=1000 * i, prefs=prefs, homeRowsV=3, homeRows=[{"key": row(k, name.lower()), "on": True} for k in ["continue"] + order]); return p
def key(k, n=1):
    for _ in range(n): sh("shell", "input", "keyevent", {"up": "19", "down": "20", "center": "23"}[k]); time.sleep(0.45)
def tv_rows():
    out = []
    key("down"); time.sleep(1.5); note("[rows] after one step down from the hero", rows_now())
    for _ in range(34):
        time.sleep(0.8); out += [k for k in rows_now() if k not in out and k[0] != 'M']; key("down")
    return out
def tv_open(name):
    """Restart, then the picker: goes down until the name of the profile shows."""
    start()
    for i in range(60):
        t = [n.get("text") for n, *_ in nodes() if n.get("text")]
        if any("Choose your TV layout" in x for x in t): shot("chooser"); key("center"); time.sleep(3); continue
        if any("watching" in x for x in t): break
        time.sleep(1)
    else: shot("no-picker"); raise RuntimeError("no profile picker: " + str(t))
    time.sleep(4); key("up", 5); time.sleep(2)
    for _ in range(6):
        time.sleep(1.5); seen = [n.get("text") for n, *_ in nodes() if n.get("text")]; note("[picker]", seen)
        if name in seen: key("center"); time.sleep(12); return
        key("down")
    shot("no-profile"); raise RuntimeError("profile not found: " + name)
def tv():
    A = ["FB", "FA", "T10F", "T10S", "SA", "SB", "FC", "FD", "FE", "FF", "SC", "SD", "SE", "SF"]; B = ["T10S", "T10F", "SF", "SE", "SD", "SC", "SB", "SA", "FF", "FE", "FD", "FC", "FB", "FA"]
    for stage, apk in (("old", OLD), ("new", NEW)):
        server("/test/reset"); server("/test/profiles", [tv_profile(1, "Cane", A, {"rowsCustom": True, "mdblistKey": "test-key-cane", "subSize": 40}), tv_profile(2, "Moi", B, {"rowsCustom": True})])
        sh("uninstall", PKG, check=False); install(apk); tv_open("Cane"); shot(stage + "-cane"); a = tv_rows(); shot(stage + "-cane-rows"); note(f"[{stage}] Home of Cane", a); ka = device_key()
        tv_open("Moi"); shot(stage + "-moi"); b = tv_rows(); note(f"[{stage}] Home of Moi", b); kb = device_key(); time.sleep(6); m = account("Moi")
        note(f"[{stage}] key on the device", f"Cane '{ka}', Moi '{kb}'; Moi in the account: {m.get('prefs')}")
        if stage == "old": check("old version shows the bug: order not as set on the phone", a != A or b != B); continue
        check("Cane's rows as set on the phone", a == A); check("Moi's rows as set on the phone", b == B)
        check("Cane has the key, Moi none", ka == "test-key-cane" and kb == ""); check("nothing of Cane's went into Moi's account data", "mdblistKey" not in m["prefs"] and "subSize" not in m["prefs"], str(m["prefs"]))
        check("rows in the account untouched", [r["key"] for r in m["homeRows"] if r["on"]][:15] == [row(k) for k in ["continue"] + B])
        tv_open_new("Ba"); tv_open("Ba"); shot("new-ba"); c = tv_rows(); note("[new] Home of Ba, made on the TV", c); time.sleep(6); p = account("Ba"); p.setdefault("prefs", {})
        check("a profile made on the TV has no key and none of the others' settings", device_key() == "" and "mdblistKey" not in p["prefs"] and "subSize" not in p["prefs"], str(p.get("prefs"))); check("and its own default order", len(c) == 14 and c not in (A, B))
def tv_open_new(name):
    start(); time.sleep(3)
    for _ in range(60):
        if d(textContains="watching").exists: break
        time.sleep(1)
    time.sleep(2); key("down", 5); time.sleep(0.5); key("center"); time.sleep(2); d(className="android.widget.EditText").set_text(name); time.sleep(1); shot("new-profile")
    sh("shell", "input", "keyevent", "4"); time.sleep(1.5)   # the keyboard covers Create
    shot("new-profile-create"); sh("shell", "input", "keyevent", "66"); time.sleep(3)   # Enter = the keyboard's tick. The arrow keys of adb come from a virtual device, which a text field ignores
    if d(text="Create").exists: note("[picker] Enter did nothing", "tapping Create"); d(text="Create").click()
    time.sleep(8); note("[picker] after Create", [n.get("text") for n, *_ in nodes() if n.get("text")])

err = None
try: (tv if kind == "tv" else phone)()
except Exception as e:
    import traceback; traceback.print_exc(); err = e; shot("error"); print("AT", " | ".join(n.get("text") for n, *_ in nodes() if n.get("text"))[:2000]); print(sh("logcat", "-d", "-t", "60", "AndroidRuntime:E", "*:S", check=False)[-3000:])
for p in shots: print("SHOT", p, base64.b64encode(open(p, "rb").read()).decode())
bad = [w for w, ok in results if not ok]; print(f"RESULT {kind}: {len(results) - len(bad)} of {len(results)} ok" + (f"; failed: {bad}" if bad else "") + (f"; stopped: {err}" if err else "")); sys.exit(1 if bad or err else 0)
