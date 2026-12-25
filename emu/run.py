import subprocess,time,re,sys,os,random
import xml.etree.ElementTree as ET
OUT='out'; os.makedirs(OUT,exist_ok=True); P='app.orbo.tv'
def adb(*a,t=60):
    return subprocess.run(['adb',*a],capture_output=True,timeout=t).stdout
def key(*ks,gap=0.7):
    for k in ks: adb('shell','input','keyevent',{'U':'19','D':'20','L':'21','R':'22','OK':'23','B':'4'}[k]); time.sleep(gap)
n=0
def shot(name):
    global n; n+=1; f=f'{OUT}/{MODE}-{n:03d}-{name}.png'; open(f,'wb').write(adb('exec-out','screencap','-p'))
def bounds(e): return list(map(int,re.findall(r'-?\d+',e.get('bounds'))))
def dump():
    for _ in range(4):
        o=adb('exec-out','uiautomator','dump','/dev/tty').decode('utf8','ignore'); i=o.find('<?xml'); j=o.rfind('</hierarchy>')
        if i>=0 and j>0: return ET.fromstring(o[i:j+12])
        time.sleep(.5)
    return None
def texts(e): return [x.get('text') or x.get('content-desc') for x in e.iter() if x.get('text') or x.get('content-desc')]
def foc():
    """what holds focus: (label, bounds), or None. Rows / groups that hold it themselves have no frame: reported as GROUP."""
    r=dump()
    if r is None: return ('DUMPFAIL',[0]*4)
    l=[e for e in r.iter('node') if e.get('focused')=='true' and e.get('class')!='android.widget.FrameLayout' and 'ComposeView' not in (e.get('class') or '')]
    if not l: return None
    e=l[-1]; b=bounds(e)
    if e.get('clickable')!='true': return ('GROUP '+(e.get('class') or ''),b)
    return ('|'.join(texts(e))[:40] or '?',b)
bad=[]
def say(*a): print(*a,flush=True); open(f'{OUT}/{MODE}.log','a').write(' '.join(map(str,a))+'\n')
def step(ks,name,expect=None,diff=None):
    key(*ks); time.sleep(.6); f=foc(); shot(name); ok=f is not None and not f[0].startswith('GROUP') and (expect is None or re.search(expect,f[0])) and (diff is None or f!=diff)
    say(('ok  ' if ok else 'BAD '),name,'<',' '.join(ks),'>',f); 
    if not ok: bad.append(name)
    return f
def start():
    adb('shell','pm','clear',P); adb('shell','am','start','-n',f'{P}/app.orbo.android.MainActivity'); 
    for _ in range(40):
        time.sleep(1.5); r=dump()
        if r is not None and any('Spotlight' in x for x in texts(r)): break
    want='Spotlight' if MODE=='cine' else 'Cinema'
    for _ in range(12):
        f=foc()
        if f and want in f[0]: break
        key('R' if MODE=='full' else 'L')
    key('OK')
    for _ in range(40):
        time.sleep(1); f=foc()
        if f and f[1][0]<400 and any('watching' in x for x in texts(dump())): break
    time.sleep(1); shot('picker'); key('OK')
    for _ in range(20):
        time.sleep(1); f=foc()
        if f and f[0]=='Play': break
        if _%4==3 and any('watching' in x for x in texts(dump())): key('OK')   # the picker was still coming in
    time.sleep(3); f=foc(); shot('home'); say('home',f)
    return f
def scenario(name): say('=====',name); start()
M=None
PART=sys.argv[2]
for MODE in sys.argv[1:2]:
    cine=MODE=='cine'; menu=(lambda *k:k)
    if PART=='1':
        scenario('1 hero, down, up, down')
        step(['D'],'1-down'); step(['U'],'1-up','Play'); step(['D'],'1-down-again'); step(['D'],'1-row2'); step(['U'],'1-row1'); step(['U'],'1-hero','Play'); step(['D'],'1-down-3')
        scenario('2 row moved sideways, hero, down')
        step(['D'],'2-down'); a=step(['R']*5,'2-right5'); h=step(['U'],'2-hero','Play'); step(['D'],'2-down-back',re.escape(a[0]) if a else None,h); h=step(['U'],'2-hero2','Play'); step(['R'],'2-info','More'); step(['D'],'2-down-from-info',None,h)
    if PART=='3':
        scenario('3 other tab and back')
        films=['D','OK'] if cine else ['R','R','OK']; ser=['D','OK'] if cine else ['L','OK']; back2=['U','OK'] if cine else ['R','OK']
        step(['B'],'3-menu'); step(films,'3-films'); step(['D'],'3-films-row1'); w=step(['R']*4,'3-films-right'); f=step(['D','R','R'],'3-films-row2')
        step(['B'],'3-menu2'); step(ser,'3-series'); time.sleep(1); step(['B'],'3-menu3'); g=step(back2,'3-films-again',re.escape(f[0]) if f else None); 
        step(['U','U'],'3-films-hero','Play'); step(['D'],'3-films-down',w[0]); step(['D'],'3-films-down2'); 
        say('--- only looking at another tab, then right back in (the video)')
        step(['U','U'],'3-hero','Play'); step(['B'],'3-menu4'); step(['D'] if cine else ['L'],'3-peek'); time.sleep(1.5); step(['U'] if cine else ['R'],'3-peek-back'); time.sleep(1.5); h=step(['R'] if cine else ['D'],'3-in'); step(['D'],'3-in-down',w[0],h); step(['D'],'3-in-down2')
    if PART=='5':
        scenario('5 frames of the buttons coming in')
        adb('shell','settings','put','global','animator_duration_scale','3'); key('D'); time.sleep(4)
        p=subprocess.Popen(['adb','shell','screenrecord','--time-limit','8','--bit-rate','16000000','/sdcard/a.mp4']); time.sleep(2)
        key('U',gap=3); p.wait(); time.sleep(1); adb('pull','/sdcard/a.mp4','a.mp4')
        os.system(f"ffmpeg -v error -i a.mp4 -vf \"mpdecimate=hi=200:lo=100:frac=0.01,crop=760:420:190:190\" -fps_mode vfr {OUT}/f-%03d.png")
    if PART=='4':
        scenario('4 random walk')
        random.seed(7); prev=None; hist=[]
        for i in range(int(os.environ.get('STEPS','90'))):
            k=random.choice(['D','D','D','U','U','R','R','R','L','B']); hist.append(k); key(k,gap=.5); time.sleep(.5); f=foc()
            if f and 'Exit' in f[0] and 'Cancel' in str(texts(dump())): key('B')
            if f is None or f[0].startswith('GROUP') :
                time.sleep(1); f=foc()
                if f is None or f[0].startswith('GROUP'): bad.append(f'4-walk{i}'); shot(f'4-walk{i}'); say('BAD  walk',i,' '.join(hist[-12:]),f,'before',prev); key('B'); 
            else: say('walk',i,k,f)
            prev=f
    say('===== RESULT',MODE,'bad:',len(bad),bad); bad=[]
