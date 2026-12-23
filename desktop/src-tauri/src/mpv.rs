//! The built-in player on Windows: libmpv draws the film in a child window that lies under the page;
//! the page (transparent while a film plays) draws controls and subtitles on top. docs/APP_SPEC.md 19.4.
use std::{collections::HashMap, ffi::{c_char, c_int, c_void, CStr, CString}, path::PathBuf, ptr::null_mut, sync::{atomic::{AtomicIsize, AtomicU32, Ordering}, Mutex}, time::{Duration, Instant}};
use libloading::Library;
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};
use windows_sys::Win32::{Foundation::{HWND, RECT}, UI::WindowsAndMessaging::*};

#[repr(C)] struct Event { id: c_int, error: c_int, reply: u64, data: *mut c_void }
#[repr(C)] struct Prop { name: *const c_char, format: c_int, data: *mut c_void }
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
    destroy: unsafe extern "C" fn(Ctx),
    error: unsafe extern "C" fn(c_int) -> *const c_char,
    _lib: Library,
}
impl Api {
    fn load(path: &std::path::Path) -> Result<Self, String> {
        // SAFETY: our own copy of libmpv next to the program (full path); the types above are those of mpv/client.h
        unsafe {
            let lib = Library::new(path).map_err(|e| e.to_string())?;
            macro_rules! f { ($n:literal) => { *lib.get($n).map_err(|e| e.to_string())? } }
            Ok(Api { create: f!(b"mpv_create\0"), init: f!(b"mpv_initialize\0"), option: f!(b"mpv_set_option_string\0"), set: f!(b"mpv_set_property_string\0"), command: f!(b"mpv_command\0"),
                observe: f!(b"mpv_observe_property\0"), wait: f!(b"mpv_wait_event\0"), destroy: f!(b"mpv_terminate_destroy\0"), error: f!(b"mpv_error_string\0"), _lib: lib })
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
pub struct Mpv { run: Mutex<Option<Running>>, host: AtomicIsize, gen: AtomicU32 }
#[derive(Clone, serde::Serialize)]
struct Msg { gen: u32, name: String, value: serde_json::Value }

fn dll(app: &AppHandle) -> Option<PathBuf> { app.path().resource_dir().ok().map(|d| d.join("libmpv-2.dll")).filter(|p| p.is_file()) }
pub fn available(app: &AppHandle) -> bool { dll(app).is_some() }

/// The film's window: a plain child of the app window, under the page.
fn place(parent: HWND, host: HWND) {
    let mut r = RECT { left: 0, top: 0, right: 0, bottom: 0 };
    unsafe { GetClientRect(parent, &mut r); SetWindowPos(host, HWND_BOTTOM, 0, 0, r.right, r.bottom, SWP_NOACTIVATE); }
}
/// Windows leaves out what lies under a child window, see-through or not, unless that window says it is painted after its neighbours.
fn see_through(parent: HWND, host: HWND, on: bool) {
    unsafe {
        let mut w = GetWindow(parent, GW_CHILD);
        while !w.is_null() {
            if w != host { let s = GetWindowLongPtrW(w, GWL_EXSTYLE); let t = WS_EX_TRANSPARENT as isize; SetWindowLongPtrW(w, GWL_EXSTYLE, if on { s | t } else { s & !t }); }
            w = GetWindow(w, GW_HWNDNEXT);
        }
    }
}
pub fn resized(app: &AppHandle) {
    let host = app.state::<Mpv>().host.load(Ordering::Relaxed); if host == 0 { return; }
    if let Some(h) = app.get_webview_window("main").and_then(|w| w.hwnd().ok()) { place(h.0 as HWND, host as HWND); }
}
fn on_main<T: Send + 'static>(w: &WebviewWindow, f: impl FnOnce(&WebviewWindow) -> T + Send + 'static) -> Result<T, String> {
    let (tx, rx) = std::sync::mpsc::channel(); let w2 = w.clone();
    w.run_on_main_thread(move || { let _ = tx.send(f(&w2)); }).map_err(|e| e.to_string())?;
    rx.recv_timeout(Duration::from_secs(10)).map_err(|e| e.to_string())
}

const FLAG: c_int = 3; const DOUBLE: c_int = 5; const STRING: c_int = 1;
const WATCH: [(&str, c_int); 8] = [("time-pos", DOUBLE), ("duration", DOUBLE), ("pause", FLAG), ("paused-for-cache", FLAG), ("seeking", FLAG), ("eof-reached", FLAG), ("track-list", STRING), ("sub-text", STRING)];
/// What the page may change while a film plays.
const MAY_SET: [&str; 9] = ["pause", "speed", "panscan", "aid", "sid", "sub-visibility", "volume", "mute", "sub-delay"];

fn start(app: &AppHandle, w: &WebviewWindow) -> Result<Running, String> {
    static API: std::sync::OnceLock<Api> = std::sync::OnceLock::new();
    let api = match API.get() { Some(a) => a, None => { let a = Api::load(&dll(app).ok_or("libmpv-2.dll is missing")?)?; API.get_or_init(|| a) } };
    let host = on_main(w, |w| -> Result<isize, String> {
        let parent = w.hwnd().map_err(|e| e.to_string())?.0 as HWND; let class: Vec<u16> = "STATIC\0".encode_utf16().collect();
        let h = unsafe { CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_NOPARENTNOTIFY, class.as_ptr(), std::ptr::null(), WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN | WS_CLIPSIBLINGS | WS_DISABLED, 0, 0, 16, 16, parent, null_mut(), null_mut(), std::ptr::null()) };
        if h.is_null() { return Err("no window for the film".into()); }
        place(parent, h); see_through(parent, h, true); w.set_background_color(Some(tauri::window::Color(0, 0, 0, 0))).map_err(|e| e.to_string())?; Ok(h as isize)
    })??;
    app.state::<Mpv>().host.store(host, Ordering::Relaxed);
    let ctx = unsafe { (api.create)() }; if ctx.is_null() { return Err("libmpv did not start".into()); }
    let r = Running { ctx: ctx as usize, api };
    for (k, v) in [("wid", host.to_string().as_str()), ("config", "no"), ("load-scripts", "no"), ("ytdl", "no"), ("osc", "no"), ("osd-level", "0"), ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-cursor", "no"),
        ("terminal", "no"), ("idle", "yes"), ("keep-open", "yes"), ("force-window", "no"), ("hwdec", "auto-safe"), ("vo", "gpu-next,gpu"), ("network-timeout", "20"), ("sub-auto", "no"), ("audio-file-auto", "no"), ("cover-art-auto", "no"),
        ("sid", "no"), ("sub-visibility", "no"), ("blend-subtitles", "no"), ("cache", "yes"), ("cache-pause-initial", "no"), ("cache-pause-wait", "4"), ("cache-secs", "300"), ("demuxer-readahead-secs", "300"), ("demuxer-seekable-cache", "yes"), ("demuxer-max-bytes", "256MiB"), ("demuxer-max-back-bytes", "32MiB"),
        ("stream-buffer-size", "4MiB"), ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=8,multiple_requests=1"), ("background", "color"), ("audio-client-name", "Orbo"), ("volume-max", "100"), ("save-position-on-quit", "no")] {
        let (k, v) = (c(k)?, c(v)?); unsafe { (api.option)(ctx, k.as_ptr(), v.as_ptr()) };
    }
    let e = unsafe { (api.init)(ctx) }; if e < 0 { let m = text(unsafe { (api.error)(e) }); unsafe { (api.destroy)(ctx) }; close_host(app, w, host); return Err(m); }
    for (n, f) in WATCH { let n = c(n)?; unsafe { (api.observe)(ctx, 0, n.as_ptr(), f) }; }
    let (app, w, ctx) = (app.clone(), w.clone(), ctx as usize);
    std::thread::spawn(move || { listen(&app, api, ctx as Ctx); unsafe { (api.destroy)(ctx as Ctx) }; close_host(&app, &w, host); });
    Ok(r)
}
fn close_host(app: &AppHandle, w: &WebviewWindow, host: isize) {
    let _ = app.state::<Mpv>().host.compare_exchange(host, 0, Ordering::Relaxed, Ordering::Relaxed);
    let w2 = w.clone();
    let _ = w.run_on_main_thread(move || { if let Ok(p) = w2.hwnd() { see_through(p.0 as HWND, host as HWND, false); } unsafe { DestroyWindow(host as HWND); } });
}
fn listen(app: &AppHandle, api: &Api, ctx: Ctx) {
    let st = app.state::<Mpv>(); let mut timed = Instant::now() - Duration::from_secs(1);
    let send = |name: &str, value: serde_json::Value| { let _ = app.emit_to("main", "mpv", Msg { gen: st.gen.load(Ordering::Relaxed), name: name.into(), value }); };
    loop {
        let e = unsafe { &*(api.wait)(ctx, -1.0) };
        match e.id {
            1 => return,
            7 => { let d = unsafe { &*(e.data as *const EndFile) }; if d.reason == 4 { send("error", text(unsafe { (api.error)(d.error) }).into()); } }
            8 => send("loaded", true.into()),
            21 => send("restart", true.into()),
            22 => {
                let p = unsafe { &*(e.data as *const Prop) }; let n = text(p.name);
                if n == "time-pos" { if p.data.is_null() || timed.elapsed() < Duration::from_millis(100) { continue; } timed = Instant::now(); }
                let v = if p.data.is_null() { serde_json::Value::Null } else { match p.format {
                    FLAG => (unsafe { *(p.data as *const c_int) } != 0).into(), DOUBLE => unsafe { *(p.data as *const f64) }.into(),
                    STRING => { let s = text(unsafe { *(p.data as *const *const c_char) }); if n == "track-list" { serde_json::from_str(&s).unwrap_or_default() } else { s.into() } }
                    _ => serde_json::Value::Null } };
                send(&n, v);
            }
            _ => {}
        }
    }
}

/// Opens a film (or the next source in the same window). The number identifies its events.
#[tauri::command(async)]
pub fn mpv_open(app: AppHandle, window: WebviewWindow, st: State<Mpv>, url: String, start_at: f64, headers: HashMap<String, String>, paused: bool, stereo: bool) -> Result<u32, String> {
    if !crate::players::web_url(&url) { return Err("not a web link".into()); }
    let mut g = st.run.lock().map_err(|e| e.to_string())?; if g.is_none() { *g = Some(start(&app, &window)?); } let r = g.as_ref().unwrap();
    let _ = r.cmd(&["stop"]); let n = st.gen.fetch_add(1, Ordering::Relaxed) + 1;
    r.cmd(&["change-list", "http-header-fields", "clr", ""])?; r.set("user-agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36")?; r.set("referrer", "")?;
    for (k, v) in &headers { if !header_ok(k, v) { continue; } match k.to_ascii_lowercase().as_str() { "user-agent" => r.set("user-agent", v)?, "referer" => r.set("referrer", v)?, _ => r.cmd(&["change-list", "http-header-fields", "append", &format!("{k}: {v}")])? } }
    r.set("audio-channels", if stereo { "stereo" } else { "auto-safe" })?; r.set("audio-normalize-downmix", if stereo { "yes" } else { "no" })?;
    r.set("start", &format!("{:.2}", start_at.max(0.0)))?; r.set("pause", if paused { "yes" } else { "no" })?; r.set("aid", "auto")?; r.set("sid", "no")?; r.set("sub-visibility", "no")?;
    r.cmd(&["loadfile", &url, "replace"])?; Ok(n)
}
fn header_ok(k: &str, v: &str) -> bool { !k.is_empty() && k.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') && !v.contains(['\r', '\n', '\0']) && !k.eq_ignore_ascii_case("range") && !k.eq_ignore_ascii_case("host") }

#[tauri::command(async)]
pub fn mpv_set(st: State<Mpv>, name: String, value: String) -> Result<(), String> {
    if !MAY_SET.contains(&name.as_str()) { return Err("not allowed".into()); }
    st.run.lock().map_err(|e| e.to_string())?.as_ref().map_or(Ok(()), |r| r.set(&name, &value))
}
#[tauri::command(async)]
pub fn mpv_seek(st: State<Mpv>, to: f64) -> Result<(), String> { st.run.lock().map_err(|e| e.to_string())?.as_ref().map_or(Ok(()), |r| r.cmd(&["seek", &format!("{:.3}", to.max(0.0)), "absolute+exact"])) }
#[tauri::command(async)]
pub fn mpv_close(window: WebviewWindow, st: State<Mpv>) -> Result<(), String> {
    if let Some(r) = st.run.lock().map_err(|e| e.to_string())?.take() { let _ = r.cmd(&["quit"]); }
    let _ = window.set_background_color(Some(tauri::window::Color(0, 0, 0, 255))); Ok(())
}

#[cfg(test)]
mod tests {
    #[test]
    fn headers() { use super::header_ok; assert!(header_ok("Referer", "https://a.test/")); assert!(!header_ok("X", "a\r\nHost: b")); assert!(!header_ok("X Y", "a")); assert!(!header_ok("Range", "bytes=0-")); }
}
