//! The built-in player: libmpv draws the film under the page (mpv_win.rs: a child window, mpv_mac.rs: an OpenGL layer, mpv_linux.rs: a GtkGLArea);
//! the page (transparent while a film plays) draws controls and subtitles on top. docs/APP_SPEC.md 19.4.
use std::{collections::{HashMap, VecDeque}, ffi::{c_char, c_int, c_void, CStr, CString}, path::PathBuf, sync::{atomic::{AtomicBool, AtomicIsize, AtomicU32, Ordering}, Mutex}, time::{Duration, Instant}};
use libloading::Library;
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};
#[cfg(windows)] #[path = "mpv_win.rs"] mod surface;
#[cfg(target_os = "macos")] #[path = "mpv_mac.rs"] mod surface;
#[cfg(target_os = "linux")] #[path = "mpv_linux.rs"] pub mod surface;

#[repr(C)] struct Event { id: c_int, error: c_int, reply: u64, data: *mut c_void }
#[repr(C)] struct Prop { name: *const c_char, format: c_int, data: *mut c_void }
#[repr(C)] struct LogLine { prefix: *const c_char, level: *const c_char, text: *const c_char }
#[repr(C)] struct Hook { name: *const c_char, id: u64 }
#[repr(C)] struct EndFile { reason: c_int, error: c_int }
type Ctx = *mut c_void;
struct Api {
    create: unsafe extern "C" fn() -> Ctx,
    init: unsafe extern "C" fn(Ctx) -> c_int,
    option: unsafe extern "C" fn(Ctx, *const c_char, *const c_char) -> c_int,
    set: unsafe extern "C" fn(Ctx, *const c_char, *const c_char) -> c_int,
    command: unsafe extern "C" fn(Ctx, *const *const c_char) -> c_int,
    observe: unsafe extern "C" fn(Ctx, u64, *const c_char, c_int) -> c_int,
    wait: unsafe extern "C" fn(Ctx, f64) -> *mut Event,
    log: unsafe extern "C" fn(Ctx, *const c_char) -> c_int,
    hook: unsafe extern "C" fn(Ctx, u64, *const c_char, c_int) -> c_int,
    go: unsafe extern "C" fn(Ctx, u64) -> c_int,
    destroy: unsafe extern "C" fn(Ctx),
    error: unsafe extern "C" fn(c_int) -> *const c_char,
    #[cfg(not(windows))] render: surface::Render,
    _lib: Library,
}
impl Api {
    fn load(path: &std::path::Path) -> Result<Self, String> {
        // SAFETY: our own copy of libmpv next to the program (full path); the types above are those of mpv/client.h
        unsafe {
            let lib = Library::new(path).map_err(|e| e.to_string())?;
            macro_rules! f { ($n:literal) => { *lib.get($n).map_err(|e| e.to_string())? } }
            Ok(Api { create: f!(b"mpv_create\0"), init: f!(b"mpv_initialize\0"), option: f!(b"mpv_set_option_string\0"), set: f!(b"mpv_set_property_string\0"), command: f!(b"mpv_command\0"),
                observe: f!(b"mpv_observe_property\0"), wait: f!(b"mpv_wait_event\0"), log: f!(b"mpv_request_log_messages\0"), hook: f!(b"mpv_hook_add\0"), go: f!(b"mpv_hook_continue\0"), destroy: f!(b"mpv_terminate_destroy\0"), error: f!(b"mpv_error_string\0"), #[cfg(not(windows))] render: surface::Render::load(&lib)?, _lib: lib })
        }
    }
}
struct Running { ctx: usize, api: &'static Api }
impl Running {
    fn set(&self, k: &str, v: &str) -> Result<(), String> { let (k, v) = (c(k)?, c(v)?); self.check(unsafe { (self.api.set)(self.ctx as Ctx, k.as_ptr(), v.as_ptr()) }) }
    fn cmd(&self, a: &[&str]) -> Result<(), String> {
        let s: Vec<CString> = a.iter().map(|x| c(x)).collect::<Result<_, _>>()?; let mut p: Vec<*const c_char> = s.iter().map(|x| x.as_ptr()).collect(); p.push(std::ptr::null());
        self.check(unsafe { (self.api.command)(self.ctx as Ctx, p.as_ptr()) })
    }
    fn check(&self, r: c_int) -> Result<(), String> { if r >= 0 { Ok(()) } else { Err(text(unsafe { (self.api.error)(r) })) } }
}
fn c(s: &str) -> Result<CString, String> { CString::new(s).map_err(|e| e.to_string()) }
fn text(p: *const c_char) -> String { if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() } }

#[derive(Default)]
pub struct Mpv { run: Mutex<Option<Running>>, host: AtomicIsize, gen: AtomicU32, last: Mutex<Option<std::thread::JoinHandle<()>>>, log: Mutex<VecDeque<String>>, /** the newest film that really started */ shown: AtomicU32, /** the newest one that mpv gave up */ failed: AtomicU32, relay: AtomicBool, /** the page chose the subtitle track of the newest film */ picked: AtomicBool }
/// What the player did last, for the error screen and player.txt. Of an address only the host is kept: the rest may carry the user's keys.
fn note(app: &AppHandle, line: &str) { let line = line.trim(); if line.is_empty() { return; } if let Ok(mut l) = app.state::<Mpv>().log.lock() { if l.len() > 400 { l.pop_front(); } l.push_back(format!("{:.1} {}", began().elapsed().as_secs_f64(), hosts(line))); } }
fn began() -> Instant { static T: std::sync::OnceLock<Instant> = std::sync::OnceLock::new(); *T.get_or_init(Instant::now) }
fn hosts(s: &str) -> String { s.split_inclusive(char::is_whitespace).map(|w| match w.find("://") { Some(i) => { let rest = &w[i + 3..]; let n = rest.find(|c: char| c == '/' || c == '?' || c == '\'' || c == '"' || c.is_whitespace()).unwrap_or(rest.len()); let host = rest[..n].rsplit('@').next().unwrap_or(""); format!("{}{host} ", &w[..i + 3]) } None => w.to_string() }).collect::<String>().trim_end().to_string() }
#[derive(Clone, serde::Serialize)]
struct Msg { gen: u32, name: String, value: serde_json::Value }

#[cfg(target_os = "macos")]
fn dll(_: &AppHandle) -> Option<PathBuf> { Some(std::env::current_exe().ok()?.parent()?.parent()?.join("Frameworks/libmpv.dylib")).filter(|p| p.is_file()) }
#[cfg(windows)]
fn dll(app: &AppHandle) -> Option<PathBuf> { app.path().resource_dir().ok().map(|d| d.join("libmpv-2.dll")).filter(|p| p.is_file()) }
#[cfg(target_os = "linux")]
fn dll(app: &AppHandle) -> Option<PathBuf> { app.path().resource_dir().ok().map(|d| d.join("libmpv.so.2")).filter(|p| p.is_file()) }
pub fn available(app: &AppHandle) -> bool { dll(app).is_some() }

pub fn resized(app: &AppHandle) {
    let host = app.state::<Mpv>().host.load(Ordering::Relaxed); if host == 0 { return; }
    if let Some(w) = app.get_webview_window("main") { surface::resized(&w, host); }
}
fn on_main<T: Send + 'static>(w: &WebviewWindow, f: impl FnOnce(&WebviewWindow) -> T + Send + 'static) -> Result<T, String> {
    let (tx, rx) = std::sync::mpsc::channel(); let w2 = w.clone();
    w.run_on_main_thread(move || { let _ = tx.send(f(&w2)); }).map_err(|e| e.to_string())?;
    rx.recv_timeout(Duration::from_secs(10)).map_err(|e| e.to_string())
}

#[cfg(windows)] const VO: &str = "gpu-next,gpu";
#[cfg(not(windows))] const VO: &str = "libmpv";
#[cfg(windows)] const AGENT: &str = "Windows NT 10.0; Win64; x64";
#[cfg(target_os = "macos")] const AGENT: &str = "Macintosh; Intel Mac OS X 10_15_7";
#[cfg(target_os = "linux")] const AGENT: &str = "X11; Linux x86_64";
const FLAG: c_int = 3; const DOUBLE: c_int = 5; const STRING: c_int = 1;
const WATCH: [(&str, c_int); 9] = [("video-out-params/aspect", DOUBLE), ("time-pos", DOUBLE), ("duration", DOUBLE), ("pause", FLAG), ("paused-for-cache", FLAG), ("seeking", FLAG), ("eof-reached", FLAG), ("track-list", STRING), ("sub-text", STRING)];
/// What the page may change while a film plays.
const MAY_SET: [&str; 9] = ["pause", "speed", "panscan", "aid", "sid", "sub-visibility", "volume", "mute", "sub-delay"];

fn start(app: &AppHandle, w: &WebviewWindow) -> Result<Running, String> {
    note(app, "step: libmpv"); static API: std::sync::OnceLock<Api> = std::sync::OnceLock::new();
    #[cfg(target_os = "linux")] surface::before_load();
    let api = match API.get() { Some(a) => a, None => { let a = Api::load(&dll(app).ok_or("libmpv is missing")?)?; API.get_or_init(|| a) } };
    // the film before this one has to be gone first: there is one place for a film, and its clean-up would take the new one down
    let last = app.state::<Mpv>().last.lock().map_err(|e| e.to_string())?.take(); if let Some(t) = last { let _ = t.join(); }
    note(app, "step: window"); let host = on_main(w, surface::open)??;
    app.state::<Mpv>().host.store(host, Ordering::Relaxed);
    let ctx = unsafe { (api.create)() }; if ctx.is_null() { close_host(app, w, host); return Err("libmpv did not start".into()); }
    let r = Running { ctx: ctx as usize, api };
    #[cfg(windows)]
    { let (k, v) = (c("wid")?, c(&host.to_string())?); unsafe { (api.option)(ctx, k.as_ptr(), v.as_ptr()) }; }
    for (k, v) in [("config", "no"), ("load-scripts", "no"), ("ytdl", "no"), ("osc", "no"), ("osd-level", "0"), ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-cursor", "no"),
        ("terminal", "no"), ("idle", "yes"), ("keep-open", "yes"), ("force-window", "no"), ("hwdec", "auto-safe"), ("vo", VO), ("network-timeout", "20"), ("sub-auto", "no"), ("audio-file-auto", "no"), ("cover-art-auto", "no"),
        ("sid", "no"), ("sub-visibility", "no"), ("blend-subtitles", "no"), ("cache", "yes"), ("cache-pause-initial", "no"), ("cache-pause-wait", "4"), ("cache-secs", "300"), ("demuxer-readahead-secs", "300"), ("demuxer-seekable-cache", "yes"), ("demuxer-max-bytes", "256MiB"), ("demuxer-max-back-bytes", "32MiB"),
        ("stream-buffer-size", "4MiB"), ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=8,multiple_requests=1"), ("background", "color"), ("audio-client-name", "Orbo"), ("volume-max", "100"), ("save-position-on-quit", "no")] {
        let (k, v) = (c(k)?, c(v)?); unsafe { (api.option)(ctx, k.as_ptr(), v.as_ptr()) };
    }
    #[cfg(not(windows))]   // the test on GitHub's Mac keeps the player's own report
    if option_env!("ORBO_TEST").is_some() { let (k, v) = (c("log-file")?, c("/tmp/orbo-mpv.log")?); unsafe { (api.option)(ctx, k.as_ptr(), v.as_ptr()) }; }
    let e = unsafe { (api.init)(ctx) }; if e < 0 { let m = text(unsafe { (api.error)(e) }); unsafe { (api.destroy)(ctx) }; close_host(app, w, host); return Err(m); }
    { let v = c("v")?; unsafe { (api.log)(ctx, v.as_ptr()) }; } note(app, "step: picture");
    #[cfg(not(windows))]
    { let p = ctx as usize; if let Err(e) = on_main(w, move |_| surface::attach(&api.render, p as Ctx)).and_then(|x| x) { finish(app, w, host, api, p); return Err(e); } }
    { let n = c("on_preloaded")?; unsafe { (api.hook)(ctx, 0, n.as_ptr(), 0) }; }
    for (n, f) in WATCH { let n = c(n)?; unsafe { (api.observe)(ctx, 0, n.as_ptr(), f) }; }
    let (app2, w, ctx) = (app.clone(), w.clone(), ctx as usize);
    let t = std::thread::spawn(move || { listen(&app2, api, ctx as Ctx); finish(&app2, &w, host, api, ctx); });
    if let Ok(mut l) = app.state::<Mpv>().last.lock() { *l = Some(t); }
    Ok(r)
}
/// Ends libmpv. On Mac and Linux its picture output has to go first, on the main thread; when that thread no longer answers (the app is closing) nothing is freed.
fn finish(app: &AppHandle, w: &WebviewWindow, host: isize, api: &'static Api, ctx: usize) {
    if cfg!(not(windows)) { if close_host(app, w, host) { unsafe { (api.destroy)(ctx as Ctx) }; } } else { unsafe { (api.destroy)(ctx as Ctx) }; close_host(app, w, host); }
}
fn close_host(app: &AppHandle, w: &WebviewWindow, host: isize) -> bool {
    let _ = app.state::<Mpv>().host.compare_exchange(host, 0, Ordering::Relaxed, Ordering::Relaxed);
    on_main(w, move |w| surface::close(w, host)).is_ok()
}
fn listen(app: &AppHandle, api: &Api, ctx: Ctx) {
    let st = app.state::<Mpv>(); let mut timed = Instant::now() - Duration::from_secs(1);
    let send = |name: &str, value: serde_json::Value| { let _ = app.emit_to("main", "mpv", Msg { gen: st.gen.load(Ordering::Relaxed), name: name.into(), value }); };
    // mpv waits here between reading the film's index and its first jump, until the page chose a subtitle track (`mpv_set`): chosen later, mpv goes back 11 seconds and loads that part again
    let mut held: Option<(u64, Instant)> = None;
    loop {
        if let Some((id, since)) = held { if st.picked.load(Ordering::Relaxed) || since.elapsed() > Duration::from_millis(300) { held = None; unsafe { (api.go)(ctx, id) }; } }
        let e = unsafe { &*(api.wait)(ctx, if held.is_some() { 0.02 } else { -1.0 }) };
        match e.id {
            1 => return,
            2 => { let m = unsafe { &*(e.data as *const LogLine) }; note(app, &format!("{}: {}", text(m.prefix), text(m.text))); }
            7 => { let d = unsafe { &*(e.data as *const EndFile) }; if d.reason == 4 { st.failed.store(st.gen.load(Ordering::Relaxed), Ordering::Relaxed); send("error", text(unsafe { (api.error)(d.error) }).into()); } }
            8 => send("loaded", true.into()),
            25 => held = Some((unsafe { &*(e.data as *const Hook) }.id, Instant::now())),
            21 => { st.shown.store(st.gen.load(Ordering::Relaxed), Ordering::Relaxed); note(app, "step: playing"); send("restart", true.into()); }
            22 => {
                let p = unsafe { &*(e.data as *const Prop) }; let n = text(p.name);
                if n == "time-pos" { if p.data.is_null() || timed.elapsed() < Duration::from_millis(100) { continue; } timed = Instant::now(); }
                let v = if p.data.is_null() { serde_json::Value::Null } else { match p.format {
                    FLAG => (unsafe { *(p.data as *const c_int) } != 0).into(), DOUBLE => unsafe { *(p.data as *const f64) }.into(),
                    STRING => { let s = text(unsafe { *(p.data as *const *const c_char) }); if n == "track-list" { serde_json::from_str(&s).unwrap_or_default() } else { s.into() } }
                    _ => serde_json::Value::Null } };
                #[cfg(not(windows))]
                if n == "pause" { surface::awake(v == false); }
                send(&n, v);
            }
            _ => {}
        }
    }
}

/// Opens a film (or the next source in the same window). The number identifies its events.
#[tauri::command(async)]
pub fn mpv_open(app: AppHandle, window: WebviewWindow, st: State<Mpv>, url: String, start_at: f64, headers: HashMap<String, String>, paused: bool, stereo: bool, debrid: bool) -> Result<u32, String> {
    let url = if url.starts_with("orbo-file:") { crate::files::local(&app, &url).filter(|f| f.is_file()).ok_or("the file is gone")?.to_string_lossy().into_owned() } else if crate::players::web_url(&url) { url } else { return Err("not a web link".into()); };
    let url = if debrid { crate::tune::debrid(&app, &url, &headers).unwrap_or(url) } else { url };
    let own = url.clone(); let url = if url.starts_with("http") && !url.starts_with("http://127.0.0.1:") && by_relay(&app, &st) { note(&app, "step: relay at once"); crate::tune::relay(&url, &headers, false, start_at < 30.0).unwrap_or(url) } else { url };
    note(&app, "step: open"); let mut g = st.run.lock().map_err(|e| e.to_string())?; if g.is_none() { *g = Some(start(&app, &window)?); } let r = g.as_ref().unwrap();
    let _ = r.cmd(&["stop"]); st.picked.store(false, Ordering::Relaxed); let n = st.gen.fetch_add(1, Ordering::Relaxed) + 1;
    r.cmd(&["change-list", "http-header-fields", "clr", ""])?; r.set("user-agent", &format!("Mozilla/5.0 ({AGENT}) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"))?; r.set("referrer", "")?;
    for (k, v) in &headers { if !crate::players::header_ok(k, v) { continue; } match k.to_ascii_lowercase().as_str() { "user-agent" => r.set("user-agent", v)?, "referer" => r.set("referrer", v)?, _ => r.cmd(&["change-list", "http-header-fields", "append", &format!("{k}: {v}")])? } }
    r.set("audio-channels", if stereo { "stereo" } else { "auto-safe" })?; r.set("audio-normalize-downmix", if stereo { "yes" } else { "no" })?;
    r.set("start", &format!("{:.2}", start_at.max(0.0)))?; r.set("pause", if paused { "yes" } else { "no" })?; r.set("aid", "auto")?; r.set("sid", "no")?; r.set("sub-visibility", "no")?;
    note(&app, "step: load"); r.cmd(&["loadfile", &url, "replace"])?; note(&app, "step: loading"); if own == url && url.starts_with("http") { let app = app.clone(); std::thread::spawn(move || rescue(&app, n, &url, &headers)); } Ok(n)
}

/// Whether films go through `tune::relay` at once: it helped here in the last 30 days, or the Mac's web filter (Screen Time) is on, which blocks mpv's second connection. The filter still sees and decides everything.
fn by_relay(app: &AppHandle, st: &Mpv) -> bool {
    if st.relay.load(Ordering::Relaxed) { return true; }
    let kept = relay_file(app).and_then(|f| f.metadata().ok()?.modified().ok()?.elapsed().ok()).is_some_and(|t| t < Duration::from_secs(30 * 86400)); if kept { st.relay.store(true, Ordering::Relaxed); }
    kept || cfg!(target_os = "macos") && std::process::Command::new("/usr/bin/pgrep").args(["-x", "webfilterproxyd"]).output().is_ok_and(|o| o.status.success())
}
fn relay_file(app: &AppHandle) -> Option<PathBuf> { app.path().app_data_dir().ok().map(|d| d.join("relay")) }
/// A film that has not started after a while is tried once more through `tune::relay` (why: see there). When that helps, the next films go that way at once.
fn rescue(app: &AppHandle, n: u32, url: &str, headers: &HashMap<String, String>) {
    let st = app.state::<Mpv>(); let waiting = || st.gen.load(Ordering::Relaxed) == n && st.shown.load(Ordering::Relaxed) != n && st.failed.load(Ordering::Relaxed) != n;
    let wait = |secs: u64| { for _ in 0..secs * 5 { if !waiting() { return; } std::thread::sleep(Duration::from_millis(200)); } };
    let cmd = |a: &[&str]| { if let Ok(g) = st.run.lock() { if waiting() { if let Some(r) = g.as_ref() { return r.cmd(a).is_ok(); } } } false };
    wait(7); if !cmd(&["stop"]) { return; }   // first of all mpv's own connections go
    note(app, "step: relay"); let other = crate::tune::relay(url, headers, true, false);
    if cmd(&["loadfile", other.as_deref().unwrap_or(url), "replace"]) && other.is_some() { wait(30); if st.shown.load(Ordering::Relaxed) == n { note(app, "step: the relay helped"); st.relay.store(true, Ordering::Relaxed); if let Some(f) = relay_file(app) { let _ = f.parent().map(std::fs::create_dir_all); let _ = std::fs::write(f, ""); } } }
}

#[tauri::command(async)]
pub fn mpv_set(st: State<Mpv>, name: String, value: String) -> Result<(), String> {
    if !MAY_SET.contains(&name.as_str()) { return Err("not allowed".into()); }
    st.run.lock().map_err(|e| e.to_string())?.as_ref().map_or(Ok(()), |r| r.set(&name, &value))?;
    if name == "sid" { st.picked.store(true, Ordering::Relaxed); } Ok(())
}
/// A subtitle file this app fetched itself (`fetch_sub`) or one of the user's own.
#[tauri::command(async)]
pub fn mpv_sub(app: AppHandle, st: State<Mpv>, path: String) -> Result<(), String> {
    let f = if path.starts_with("orbo-file:") { crate::files::local(&app, &path) } else { Some(PathBuf::from(&path)).filter(|p| crate::sub_dir().is_ok_and(|d| p.parent() == Some(d.as_path()))) }.filter(|f| f.is_file()).ok_or("not a subtitle of this app")?;
    st.run.lock().map_err(|e| e.to_string())?.as_ref().map_or(Ok(()), |r| r.cmd(&["sub-add", &f.to_string_lossy(), "select"]))
}
fn keep_log(app: &AppHandle, st: &Mpv) -> Vec<String> {
    let l: Vec<String> = st.log.lock().map(|l| l.iter().cloned().collect()).unwrap_or_default();
    if let Ok(d) = app.path().app_log_dir() { let _ = std::fs::create_dir_all(&d); let _ = std::fs::write(d.join("player.txt"), l.join("\n")); } l
}
/// Why a film did not start: the last steps for the error screen; all of them go to player.txt in the app's log folder. Never waits for the player itself, which may be what hangs.
#[tauri::command(async)]
pub fn mpv_why(app: AppHandle, st: State<Mpv>) -> String {
    let l = keep_log(&app, &st);
    l[l.len().saturating_sub(5)..].iter().map(|x| x.chars().take(140).collect::<String>()).collect::<Vec<_>>().join("\n")
}
#[tauri::command(async)]
pub fn mpv_seek(st: State<Mpv>, to: f64) -> Result<(), String> { st.run.lock().map_err(|e| e.to_string())?.as_ref().map_or(Ok(()), |r| r.cmd(&["seek", &format!("{:.3}", to.max(0.0)), "absolute+exact"])) }
#[tauri::command(async)]
pub fn mpv_close(app: AppHandle, window: WebviewWindow, st: State<Mpv>) -> Result<(), String> {
    keep_log(&app, &st);   // with times, so that a slow start can be looked up
    if let Some(r) = st.run.lock().map_err(|e| e.to_string())?.take() { let _ = r.cmd(&["quit"]); }
    if cfg!(windows) { let _ = window.set_background_color(Some(tauri::window::Color(0, 0, 0, 255))); } Ok(())
}

#[cfg(test)]
mod tests {
    #[test] fn only_hosts_in_the_log() { assert_eq!(super::hosts("ffmpeg: Opening https://me:pw@a.example/x/key?t=1"), "ffmpeg: Opening https://a.example"); assert_eq!(super::hosts("url=\"http://b.c/key\", flags=1"), "url=\"http://b.c flags=1"); assert_eq!(super::hosts("no address"), "no address"); }
}
