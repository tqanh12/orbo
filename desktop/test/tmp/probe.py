import ctypes as C, sys, time, os
lib=C.CDLL(os.path.abspath('desktop/src-tauri/mpv/libmpv.dylib')); lib.mpv_create.restype=C.c_void_p
class Ev(C.Structure): _fields_=[('id',C.c_int),('error',C.c_int),('reply',C.c_uint64),('data',C.c_void_p)]
lib.mpv_wait_event.restype=C.POINTER(Ev); lib.mpv_wait_event.argtypes=[C.c_void_p,C.c_double]
for f in ('mpv_set_option_string',): getattr(lib,f).argtypes=[C.c_void_p,C.c_char_p,C.c_char_p]
lib.mpv_initialize.argtypes=[C.c_void_p]; lib.mpv_command.argtypes=[C.c_void_p,C.POINTER(C.c_char_p)]; lib.mpv_terminate_destroy.argtypes=[C.c_void_p]
base=dict([("config","no"),("load-scripts","no"),("ytdl","no"),("idle","yes"),("keep-open","yes"),("force-window","no"),("hwdec","auto-safe"),("vo","null"),("network-timeout","20"),("sid","no"),("cache","yes"),("cache-pause-initial","no"),("cache-pause-wait","4"),("cache-secs","300"),("demuxer-readahead-secs","300"),("demuxer-seekable-cache","yes"),("demuxer-max-bytes","256MiB"),("demuxer-max-back-bytes","32MiB"),("stream-buffer-size","4MiB"),("stream-lavf-o","reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=8,multiple_requests=1"),("audio-client-name","Orbo"),("terminal","yes"),("msg-level","all=v")])
name,url=sys.argv[1:3]; o=dict(base); o.update(a.split('=',1) for a in sys.argv[3:])
c=lib.mpv_create()
for k,v in o.items():
    e=lib.mpv_set_option_string(c,k.encode(),v.encode())
    if e<0: print('OPT',k,e)
assert lib.mpv_initialize(c)>=0; t=time.time(); lib.mpv_command(c,(C.c_char_p*4)(b'loadfile',url.encode(),b'replace',None)); got=None
while time.time()-t<25 and not got:
    e=lib.mpv_wait_event(c,0.5).contents
    if e.id in(7,21): got={7:'ENDFILE',21:'RESTART'}[e.id]
print(f'\nRESULT {name}: {got} after {time.time()-t:.1f}s',flush=True); os._exit(0)
