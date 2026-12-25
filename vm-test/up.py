import base64, subprocess, sys, time, urllib.request, xml.etree.ElementTree as ET
import uiautomator2 as u2
kind, APK = sys.argv[1:3]; PKG = "app.orbo.tv" if kind == "tv" else "app.orbo.android"; S = "http://127.0.0.1:5399"; bad = []; shots = []
def sh(*a):
    r = subprocess.run(["adb", *a], capture_output=True, text=True); return r.stdout + r.stderr
def get(p): return urllib.request.urlopen(S + p, timeout=20).read()
for i in range(5):
    try: d = u2.connect(); d.info; break
    except Exception as e: print("u2", e); time.sleep(5)
def shot(n):
    p = f"/tmp/{kind}-{n}.jpg"; im = d.screenshot(); im.thumbnail((1000, 1000)); im.convert("RGB").save(p, quality=65); shots.append(p)
def texts():
    try: return [n.get("text") for n in ET.fromstring(d.dump_hierarchy()).iter("node") if n.get("text")]
    except Exception: return []
def check(w, ok, more=""):
    print("PASS" if ok else "FAIL", w, more, flush=True)
    if not ok: bad.append(w)
def see(s, wait=30):
    end = time.time() + wait
    while time.time() < end:
        t = texts()
        if any(s in x for x in t): return True
        time.sleep(0.5)
    print("AT", t); return False
def key(k, n=1):
    for _ in range(n): sh("shell", "input", "keyevent", str(k)); time.sleep(0.5)
def press(s):
    if kind == "tv": key(23)
    else: d(text=s).click()
def code():
    import re; return int(re.search(r"versionCode=(\d+)", sh("shell", "dumpsys", "package", PKG))[1])
def start(): sh("shell", "am", "force-stop", PKG); time.sleep(1); sh("shell", "monkey", "-p", PKG, "-c", "android.intent.category.LEANBACK_LAUNCHER" if kind == "tv" else "android.intent.category.LAUNCHER", "1")
def enter():
    if kind == "tv":
        for _ in range(60):
            t = texts()
            if any("Choose your TV layout" in x for x in t): key(23); time.sleep(3)
            elif any("watching" in x for x in t): break
            time.sleep(1)
        time.sleep(4); key(19, 5); time.sleep(1); key(23)
    else:
        see("Choose profile", 60); time.sleep(1); d(text="Cane").click()
sh("shell", "settings", "put", "global", "hide_error_dialogs", "1"); sh("logcat", "-c"); print(sh("install", "-r", "-g", APK)); sh("reverse", "tcp:5399", "tcp:5399")
try:
    before = code(); get("/test/reset"); get("/test/bad?1"); start()
    if kind == "phone":
        see("Sign in", 60); f = d(className="android.widget.EditText"); f[0].set_text("cane@test.local"); f[1].set_text("test-only-1234"); time.sleep(0.5); d(text="Sign in").click()
    enter(); check("asks by itself", see("New version of Orbo", 60)); t = texts(); shot("1-ask"); check("version and notes", any("1.0.9" in x for x in t) and any("Subtitles start on time again." == x for x in t), str(t))
    time.sleep(1); press("Update"); check("shows progress", see("Downloading", 10)); shot("2-loading")
    check("a file with another SHA-256 is refused", see("did not match", 60)); shot("3-refused"); check("no installer", "packageinstaller" not in sh("shell", "dumpsys", "activity", "activities").split("ResumedActivity")[1][:200])
    get("/test/bad?0"); start(); enter(); check("asks again after a restart", see("New version of Orbo", 60)); time.sleep(1)
    if kind == "tv": key(22); key(23)
    else: press("Later")
    time.sleep(1); check("Later closes it", not any("New version" in x for x in texts())); shot("4-home"); start(); enter(); check("and it stays quiet today", not see("New version of Orbo", 15))
    sh("shell", "run-as", PKG, "rm", "shared_prefs/orbo-update.xml"); start(); enter(); see("New version of Orbo", 60); time.sleep(1); press("Update"); see("Downloading", 10); time.sleep(12); shot("5-installer"); t = texts(); print("INFO after download", t)
    for i in range(25):
        if code() == 900: break
        t = texts()
        if any('Downloading' in x for x in t): time.sleep(4); continue
        print("INFO", t, flush=True); shot(f"6-step{i}")
        b = next((x for x in t if x.lower() in ("settings", "update", "install", "update anyway", "install anyway", "more details")), None)
        if kind == 'tv' and any('Install unknown apps' == x for x in t):
            if 'Not allowed' in t: d(text='Orbo').click(); time.sleep(3); print('INFO toggled', texts(), 'pid', sh('shell', 'pidof', PKG))
            key(4); time.sleep(3); continue
        if kind == 'tv' and any('watching' in x for x in t): time.sleep(3); key(19, 3); key(23); see('New version of Orbo', 40); time.sleep(1); print('INFO second try'); press('Update'); time.sleep(5); continue
        if kind == 'phone' and 'Install unknown apps' in t:
            if not d(checkable=True).info['checked']: d(checkable=True).click(); time.sleep(3); print('INFO toggled, pid', sh('shell', 'pidof', PKG))
            key(4); time.sleep(4); continue
        if kind == 'phone' and 'Choose profile' in t: d(text='Cane').click(); see('New version of Orbo', 40); time.sleep(1); continue
        if d(checkable=True).exists and not d(checkable=True).info["checked"]: d(checkable=True).click(); time.sleep(2); key(4)
        elif b and b in t and not any("New version of Orbo" == x for x in t): d(text=b).click()
        elif any("Orbo" == x for x in t) and any("Allow from this source" in x for x in t): d(textContains="Allow from this source").click(); time.sleep(2); key(4)
        elif any("New version of Orbo" == x for x in t): time.sleep(2); t = texts(); b = next((x for x in t if x in ("Open the installer again", "Update")), None); b and any("New version of Orbo" == x for x in t) and press(b)
        elif any(x == "Orbo" for x in t): d(text="Orbo").click(); time.sleep(2); key(4)
        time.sleep(5)
    check("the new version is installed", code() == 900, f"{before} -> {code()}"); shot("7-after"); print("INFO", texts())
    if d(text="Open").exists: d(text="Open").click()
    else: start()
    check("the account is still there", see("watching" if kind == "tv" else "Choose profile", 60)); enter(); check("up to date: no question", not see("New version of Orbo", 15)); shot("8-new")
except Exception as e:
    import traceback; traceback.print_exc(); bad.append(str(e)); shot("error"); print("AT", texts())
print(sh("logcat", "-d", "-t", "60", "AndroidRuntime:E", "*:S")[-2500:])
for p in shots: print("SHOT", p, base64.b64encode(open(p, "rb").read()).decode())
print("RESULT", kind, "failed: " + str(bad) if bad else "all ok"); sys.exit(bool(bad))
