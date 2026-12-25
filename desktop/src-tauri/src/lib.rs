//! Orbo for Windows, macOS and Linux: the web app in a window, plus what a browser cannot do
//! (open an installed player, fetch a subtitle file for it, come back from the Google sign-in).
mod players;
mod downloads;
mod files;
mod cast;
mod tune;
mod update;
#[cfg(windows)]
mod jumplist;
#[cfg(target_os = "macos")]
mod dockmenu;
#[cfg(any(windows, target_os = "macos", target_os = "linux"))]
#[cfg(target_os = "linux")]
mod size;
mod mpv;

use std::{io::Read, path::PathBuf, process::Command, sync::Mutex, time::Duration};
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};
use tauri_plugin_deep_link::DeepLinkExt;

/// Links that arrived before the page was listening: `orbo://auth…` (sign-in) and `orbo://open|title|resume/…`.
#[derive(Default)]
struct Pending { auth: Mutex<Option<String>>, link: Mutex<Option<String>> }
/// What a click on each notification opens.
#[derive(Default)]
struct Notes(Mutex<(i32, std::collections::HashMap<i32, String>)>);

#[derive(serde::Serialize)]
struct PlayerInfo { id: &'static str, name: &'static str }

#[tauri::command]
fn players(app: AppHandle) -> Vec<PlayerInfo> {
    let mut l: Vec<PlayerInfo> = players::installed().into_iter().map(|p| PlayerInfo { id: p.id, name: p.name }).collect();
    #[cfg(any(windows, target_os = "macos", target_os = "linux"))]
    if mpv::available(&app) { l.insert(0, PlayerInfo { id: "orbo", name: "Orbo" }); }
    let _ = &app;
    l
}

#[tauri::command]
fn play(app: AppHandle, player: String, url: String, sub: Option<String>, start: Option<u32>, title: Option<String>) -> Result<(), String> {
    let own = |u: &str| files::local(&app, u).filter(|f| f.is_file()).map(|f| f.to_string_lossy().into_owned());
    let url = if url.starts_with("orbo-file:") { own(&url).ok_or("the file is gone")? } else if players::web_url(&url) { url } else { return Err("not a web link".into()); };
    let p = players::installed().into_iter().find(|p| p.id == player).ok_or("player not found")?;
    // only a file this app wrote itself may be passed on
    let sub = sub.and_then(|s| if s.starts_with("orbo-file:") { own(&s) } else { Some(s).filter(|s| sub_dir().is_ok_and(|d| std::path::Path::new(s).parent() == Some(d.as_path()))) });
    let mut cmd = Command::new(&p.path);
    #[cfg(target_os = "linux")] mpv::surface::clean(&mut cmd);
    let mut child = cmd
        .args(players::args(p.id, &url, sub.as_deref(), start.unwrap_or(0), title.as_deref().unwrap_or("Orbo")))
        .current_dir(p.path.parent().unwrap_or(std::path::Path::new(".")))
        .spawn().map_err(|e| e.to_string())?;
    std::thread::spawn(move || { let _ = child.wait(); let _ = app.emit("player-closed", ()); });
    Ok(())
}

fn sub_dir() -> std::io::Result<PathBuf> {
    #[cfg(not(target_os = "linux"))] let d = std::env::temp_dir();
    // Linux: /tmp belongs to everybody and is hidden from players installed as Flatpak
    #[cfg(target_os = "linux")] let d = std::env::var_os("XDG_CACHE_HOME").map(PathBuf::from).filter(|p| p.is_absolute()).or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".cache"))).unwrap_or_else(std::env::temp_dir);
    let d = d.join("orbo-subtitles");
    std::fs::create_dir_all(&d)?;
    Ok(d)
}

/// VLC draws <b> as a heavy bold: drop the tag and keep the text (same rule as web/functions/s).
fn drop_bold(t: &str) -> String {
    let mut s = t.to_string();
    for tag in ["<b>", "</b>", "<B>", "</B>", "<strong>", "</strong>", "{\\b1}", "{\\b0}", "{\\b}"] { s = s.replace(tag, ""); }
    s
}

fn file_name(name: &str, url: &str, body: &[u8]) -> String {
    let path = url.split(['?', '#']).next().unwrap_or("").to_ascii_lowercase();
    let ext = if body.strip_prefix(b"\xef\xbb\xbf").unwrap_or(body).starts_with(b"WEBVTT") { "vtt" } else { ["ass", "ssa", "vtt", "sub"].into_iter().find(|e| path.ends_with(&format!(".{e}"))).unwrap_or("srt") };
    let base: String = name.chars().map(|c| if c.is_ascii_alphanumeric() || c == '-' { c } else { '_' }).take(60).collect();
    format!("{}.{ext}", if base.trim_matches('_').is_empty() { "subtitle" } else { &base })
}

fn download(url: &str) -> Result<Vec<u8>, String> { download_part(url, "").map(|x| x.1) }
/// ("206 bytes 0-9/100", body)
fn download_part(url: &str, range: &str) -> Result<(String, Vec<u8>), String> {
    if !players::web_url(url) { return Err("not a web link".into()); }
    let r = ureq::AgentBuilder::new().timeout(Duration::from_secs(20)).build().get(url).set("user-agent", "Mozilla/5.0");
    let r = if range.is_empty() { r } else { r.set("range", range) }.call().map_err(|e| e.to_string())?;
    let head = format!("{} {}", r.status(), r.header("content-range").unwrap_or("")); let mut body = vec![];
    r.into_reader().take(2_000_001).read_to_end(&mut body).map_err(|e| e.to_string())?;
    if body.is_empty() || body.len() > 2_000_000 { return Err("empty or too large".into()); }
    Ok((head, body))
}

/// A subtitle, or the first and last bytes of a film (its fingerprint), for the built-in player's page:
/// one line with status and Content-Range, then the bytes.
#[tauri::command(async)]
fn fetch_part(app: AppHandle, url: String, range: String) -> Result<tauri::ipc::Response, String> {
    if !range.is_empty() && !range.strip_prefix("bytes=").is_some_and(|r| r.bytes().all(|b| b.is_ascii_digit() || b == b'-')) { return Err("bad range".into()); }
    let (head, body) = if url.starts_with("orbo-file:") { downloads::read_part(&files::local(&app, &url).ok_or("no such file")?, &range)? } else { download_part(&url, &range)? };
    Ok(tauri::ipc::Response::new([head.as_bytes(), b"\n", &body].concat()))
}

/// The user's own debrid service (their key, their account): these four answer apps, not pages. First line = status, then the body.
#[tauri::command(async)]
fn fetch_api(method: String, url: String, auth: String, body: String) -> Result<tauri::ipc::Response, String> {
    if !["https://api.torbox.app/", "https://api.real-debrid.com/", "https://api.alldebrid.com/", "https://www.premiumize.me/"].iter().any(|h| url.starts_with(h)) { return Err("unknown service".into()); }
    if !["GET", "POST", "DELETE"].contains(&method.as_str()) { return Err("bad method".into()); }
    let mut r = ureq::AgentBuilder::new().timeout(Duration::from_secs(40)).build().request(&method, &url).set("user-agent", "Orbo");
    if !auth.is_empty() { r = r.set("authorization", &auth); }
    let r = if body.is_empty() { r.call() } else { r.set("content-type", "application/x-www-form-urlencoded").send_string(&body) };
    let r = match r { Ok(r) | Err(ureq::Error::Status(_, r)) => r, Err(ureq::Error::Transport(e)) => return Err(e.kind().to_string()) };   // not the address: some services put the key in it
    let mut out = format!("{}\n", r.status()).into_bytes();
    r.into_reader().take(4_000_000).read_to_end(&mut out).map_err(|e| e.to_string())?;
    Ok(tauri::ipc::Response::new(out))
}

/// An add-on answer for the page when the add-on sends no CORS headers (the web app asks its own server: web/functions/px.ts).
#[tauri::command(async)]
fn fetch_json(url: String) -> Result<serde_json::Value, String> {
    if !url.split(['?', '#']).next().unwrap_or("").to_ascii_lowercase().ends_with(".json") { return Err("json only".into()); }
    serde_json::from_slice(&download(&url)?).map_err(|e| e.to_string())
}

/// Subtitle hosts rarely allow pages to read them, so the app fetches the file and stores it for the player.
#[tauri::command(async)]
fn fetch_sub(url: String, name: String, keep_bold: bool) -> Result<String, String> {
    let mut body = download(&url)?;
    let file = file_name(&name, &url, &body);
    if !keep_bold && (file.ends_with(".srt") || file.ends_with(".vtt")) { if let Ok(t) = std::str::from_utf8(&body) { body = drop_bold(t).into_bytes(); } }
    let f = sub_dir().map_err(|e| e.to_string())?.join(file);
    std::fs::write(&f, body).map_err(|e| e.to_string())?;
    Ok(f.to_string_lossy().into_owned())
}

#[tauri::command]
fn open_link(url: String) -> Result<(), String> {
    if !players::web_url(&url) { return Err("not a web link".into()); }
    open_outside(url)
}
/// A link, file or folder in the program the system has for it.
#[cfg(not(target_os = "linux"))]
pub(crate) fn open_outside(what: String) -> Result<(), String> { tauri_plugin_opener::open_url(what, None::<&str>).map_err(|e| e.to_string()) }
#[cfg(target_os = "linux")]
pub(crate) fn open_outside(what: String) -> Result<(), String> {
    let mut c = Command::new("xdg-open"); mpv::surface::clean(&mut c); let mut child = c.arg(what).spawn().map_err(|e| format!("xdg-open: {e}"))?; std::thread::spawn(move || { let _ = child.wait(); }); Ok(())
}

#[tauri::command]
fn notify(app: AppHandle, notes: State<Notes>, title: String, body: String, href: Option<String>) -> Result<(), String> {
    use tauri_plugin_notification::NotificationExt;
    let cut = |s: &str| s.chars().take(200).collect::<String>();
    let id = { let mut n = notes.0.lock().map_err(|e| e.to_string())?; n.0 += 1; let id = n.0; if let Some(h) = href.filter(|h| h.starts_with("#/") && h.len() < 300) { n.1.insert(id, h); } id };
    app.notification().builder().id(id).title(cut(&title)).body(cut(&body)).show().map_err(|e| e.to_string())
}

#[tauri::command]
fn toggle_fullscreen(window: WebviewWindow) -> Result<bool, String> {
    let on = !window.is_fullscreen().map_err(|e| e.to_string())?;
    window.set_fullscreen(on).map_err(|e| e.to_string())?;
    Ok(on)
}

/// The sign-in link that opened the app, once.
#[tauri::command]
fn take_auth(p: State<Pending>) -> Option<String> { p.auth.lock().ok()?.take() }
/// The link (shortcut, notification, another program) the page should open, once.
#[tauri::command]
fn take_link(p: State<Pending>) -> Option<String> { p.link.lock().ok()?.take() }
fn open_in_page(app: &AppHandle, link: String) {
    if let Ok(mut p) = app.state::<Pending>().link.lock() { *p = Some(link); }
    front(app); let _ = app.emit("deep-link", ());
}
/// Search, Continue watching and Downloads in the menu of the taskbar button or Dock icon (iOS: long press on the app icon). Named by the page, in its language.
#[tauri::command]
fn shortcuts(app: AppHandle, items: Vec<(String, String)>) -> Result<(), String> {
    #[cfg(windows)]
    { let _ = &app; return std::thread::spawn(move || jumplist::set(&items)).join().map_err(|_| "jump list".to_string())?; }
    #[cfg(target_os = "macos")]
    return dockmenu::set(&app, items);
    #[cfg(target_os = "linux")]   // they are in the menu of the installed program (orbo.desktop)
    { let _ = (app, items); Ok(()) }
}

fn front(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") { let _ = w.unminimize(); let _ = w.show(); let _ = w.set_focus(); }
}

pub fn run() {
    // a proxy named in the environment is for the net, not for this program's own servers on 127.0.0.1 (tune.rs, cast.rs)
    #[cfg(unix)]
    if std::env::var_os("http_proxy").is_some() { let old = std::env::var("no_proxy").unwrap_or_default(); std::env::set_var("no_proxy", if old.is_empty() { "127.0.0.1".to_string() } else { format!("127.0.0.1,{old}") }); }
    // NVIDIA's own driver: the page stays empty or the window closes with WebKit's fast way of handing over pictures (tauri-apps/tauri#9394)
    #[cfg(target_os = "linux")]
    if std::path::Path::new("/proc/driver/nvidia/version").exists() { for (k, v) in [("WEBKIT_DISABLE_DMABUF_RENDERER", "1"), ("__NV_DISABLE_EXPLICIT_SYNC", "1")] { if std::env::var_os(k).is_none() { std::env::set_var(k, v); } } }
    // WSL: when Orbo is what starts Ubuntu, its window comes before the Wayland server has a mouse. GTK 3 never takes one that comes later, so no click
    // would arrive, not even on the window's X. Under X11 there always is one. (Waiting for the mouse on a connection of our own made WSL's server crash.)
    #[cfg(target_os = "linux")]
    if std::env::var_os("GDK_BACKEND").is_none() && std::env::var_os("DISPLAY").is_some() && std::fs::read_to_string("/proc/sys/kernel/osrelease").is_ok_and(|s| s.to_lowercase().contains("microsoft")) { std::env::set_var("GDK_BACKEND", "x11,wayland"); }
    tauri::Builder::default()
        // must be the first plugin: a second start (also by an orbo:// link) hands over to the running window
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| front(app)))
        .plugin(tauri_plugin_deep_link::init())
        .plugin(tauri_plugin_notification::init())
        .plugin({ let b = tauri_plugin_window_state::Builder::default();
            // Linux: the size is kept by size.rs. This plugin's grows by the title bar and the shadow at every start on Wayland.
            #[cfg(target_os = "linux")] let b = b.with_state_flags(tauri_plugin_window_state::StateFlags::all() - tauri_plugin_window_state::StateFlags::SIZE);
            b.build() })
        .plugin(tauri_plugin_dialog::init())
        .manage(Pending::default())
        .manage(downloads::Downloads::default())
        .manage(files::Files::default())
        .manage(cast::Cast::default())
        .manage(tune::Tune::default())
        .manage(Notes::default())
        .invoke_handler(tauri::generate_handler![players, play, fetch_sub, fetch_json, fetch_part, fetch_api, open_link, update::update_how, update::update_get, update::update_stop, notify, toggle_fullscreen, take_auth, take_link, shortcuts,
            cast::cast_find, cast::cast_find_end, cast::cast_orbo, cast::cast_open, cast::cast_do, tune::tune_get, tune::tune_on, tune::tune_run,
            downloads::dl_list, downloads::dl_start, downloads::dl_toggle, downloads::dl_remove, downloads::dl_folder, downloads::dl_show,
            files::files_roots, files::files_add, files::files_forget, files::files_list, files::files_open, files::fetch_server,
            #[cfg(any(windows, target_os = "macos", target_os = "linux"))] mpv::mpv_open, #[cfg(any(windows, target_os = "macos", target_os = "linux"))] mpv::mpv_set, #[cfg(any(windows, target_os = "macos", target_os = "linux"))] mpv::mpv_seek, #[cfg(any(windows, target_os = "macos", target_os = "linux"))] mpv::mpv_why, #[cfg(any(windows, target_os = "macos", target_os = "linux"))] mpv::mpv_sub, #[cfg(any(windows, target_os = "macos", target_os = "linux"))] mpv::mpv_close])
        .setup(|app| {
            // a screen smaller than the window (13" laptop with large text): fit it in
            if let Some(w) = app.get_webview_window("main") { if let (Ok(Some(m)), Ok(s)) = (w.current_monitor(), w.outer_size()) { let (o, a, k) = (m.work_area().position, m.work_area().size, m.scale_factor());
                // Linux says 0 until the window is on the screen, which put its left edge in the middle: count with the size it is going to have
                #[cfg(target_os = "linux")] let s = tauri::PhysicalSize::new(s.width.max((1280.0 * k) as u32), s.height.max((800.0 * k) as u32));
                if (a.width as f64) < 1290.0 * k || (a.height as f64) < 850.0 * k {
                let (x, y) = (s.width.min(a.width), s.height.min(a.height.saturating_sub((40.0 * k) as u32))); let _ = w.set_size(tauri::PhysicalSize::new(x, y));
                let _ = w.set_position(tauri::PhysicalPosition::new(o.x + ((a.width - x) / 2) as i32, o.y)); } } }   // macOS may already have made it smaller, but leaves it where 1280 x 800 would have been centred
            #[cfg(target_os = "linux")]
            if let Some(w) = app.get_webview_window("main") { size::restore(&w); mpv::surface::prepare(&w); }
            downloads::begin(app.handle());
            #[cfg(any(windows, target_os = "macos", target_os = "linux"))]
            app.manage(mpv::Mpv::default());
            #[cfg(all(windows, debug_assertions))]
            app.deep_link().register_all()?;
            // an AppImage is not installed, so nobody told the system about orbo:// links
            #[cfg(target_os = "linux")]
            if app.env().appimage.is_some() { let _ = app.deep_link().register_all(); }
            let h = app.handle().clone();
            { use tauri_plugin_notification::NotificationExt; let h = h.clone();
              app.notification().on_action(move |a| { let to = a.notification().and_then(|n| h.state::<Notes>().0.lock().ok()?.1.get(&n.id()).cloned()); match to { Some(t) if a.action_id() == "tap" => open_in_page(&h, t), _ => front(&h) } })?; }
            let got = move |u: String| {
                if !u.starts_with("orbo://auth") { if u.starts_with("orbo://") && u.len() < 300 { open_in_page(&h, u); } return; }
                if let Ok(mut p) = h.state::<Pending>().auth.lock() { *p = Some(u); }
                front(&h);
                let _ = h.emit("auth-link", ());
            };
            if let Ok(Some(urls)) = app.deep_link().get_current() { for u in urls { got(u.to_string()); } }
            app.deep_link().on_open_url(move |e| { for u in e.urls() { got(u.to_string()); } });
            Ok(())
        })
        .on_page_load(|w, _| {
            // no graphics card to draw with (WSL, many virtual machines): pictures that move all the time would keep every core busy
            #[cfg(target_os = "linux")]
            if !std::fs::read_dir("/dev/dri").is_ok_and(|d| d.flatten().any(|f| f.file_name().to_string_lossy().starts_with("renderD"))) { let _ = w.eval("document.documentElement.classList.add('soft')"); }
            let _ = w;
        })
        .on_window_event(|w, e| {
            #[cfg(target_os = "linux")]
            if matches!(e, tauri::WindowEvent::CloseRequested { .. }) { size::keep(w); }
            #[cfg(any(windows, target_os = "macos", target_os = "linux"))]
            if matches!(e, tauri::WindowEvent::Resized(_) | tauri::WindowEvent::ScaleFactorChanged { .. }) { mpv::resized(w.app_handle()); }
            let _ = (w, e);
        })
        .run(tauri::generate_context!())
        .expect("Orbo could not start");
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn subtitle_names() {
        assert_eq!(file_name("sub_1", "https://a.test/x.ass?k=1", b"[Script"), "sub_1.ass");
        assert_eq!(file_name("../..\\a b", "https://a.test/x", b"1\n"), "______a_b.srt");
        assert_eq!(file_name("", "https://a.test/x.srt", b"\xef\xbb\xbfWEBVTT"), "subtitle.vtt");
    }
    #[test]
    fn bold_goes_text_stays() { assert_eq!(drop_bold("<b>Hi</b> <i>you</i> {\\b1}x"), "Hi <i>you</i> x"); }
}
