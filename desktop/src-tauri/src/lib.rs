//! Orbo for Windows and macOS: the web app in a window, plus what a browser cannot do
//! (open an installed player, fetch a subtitle file for it, come back from the Google sign-in).
mod players;
mod downloads;
mod files;
#[cfg(any(windows, target_os = "macos"))]
mod mpv;

use std::{io::Read, path::PathBuf, process::Command, sync::Mutex, time::Duration};
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};
use tauri_plugin_deep_link::DeepLinkExt;

/// An `orbo://auth` link that arrived before the page was listening.
#[derive(Default)]
struct Pending(Mutex<Option<String>>);

#[derive(serde::Serialize)]
struct PlayerInfo { id: &'static str, name: &'static str }

#[tauri::command]
fn players(app: AppHandle) -> Vec<PlayerInfo> {
    let mut l: Vec<PlayerInfo> = players::installed().into_iter().map(|p| PlayerInfo { id: p.id, name: p.name }).collect();
    #[cfg(any(windows, target_os = "macos"))]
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
    let mut child = Command::new(&p.path)
        .args(players::args(p.id, &url, sub.as_deref(), start.unwrap_or(0), title.as_deref().unwrap_or("Orbo")))
        .current_dir(p.path.parent().unwrap_or(std::path::Path::new(".")))
        .spawn().map_err(|e| e.to_string())?;
    std::thread::spawn(move || { let _ = child.wait(); let _ = app.emit("player-closed", ()); });
    Ok(())
}

fn sub_dir() -> std::io::Result<PathBuf> {
    let d = std::env::temp_dir().join("orbo-subtitles");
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
    tauri_plugin_opener::open_url(url, None::<&str>).map_err(|e| e.to_string())
}

#[tauri::command]
fn notify(app: AppHandle, title: String, body: String) -> Result<(), String> {
    use tauri_plugin_notification::NotificationExt;
    let cut = |s: &str| s.chars().take(200).collect::<String>();
    app.notification().builder().title(cut(&title)).body(cut(&body)).show().map_err(|e| e.to_string())
}

#[tauri::command]
fn toggle_fullscreen(window: WebviewWindow) -> Result<bool, String> {
    let on = !window.is_fullscreen().map_err(|e| e.to_string())?;
    window.set_fullscreen(on).map_err(|e| e.to_string())?;
    Ok(on)
}

/// The sign-in link that opened the app, once.
#[tauri::command]
fn take_auth(p: State<Pending>) -> Option<String> { p.0.lock().ok()?.take() }

fn front(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") { let _ = w.unminimize(); let _ = w.show(); let _ = w.set_focus(); }
}

pub fn run() {
    tauri::Builder::default()
        // must be the first plugin: a second start (also by an orbo:// link) hands over to the running window
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| front(app)))
        .plugin(tauri_plugin_deep_link::init())
        .plugin(tauri_plugin_notification::init())
        .plugin(tauri_plugin_window_state::Builder::default().build())
        .plugin(tauri_plugin_dialog::init())
        .manage(Pending::default())
        .manage(downloads::Downloads::default())
        .manage(files::Files::default())
        .invoke_handler(tauri::generate_handler![players, play, fetch_sub, fetch_json, fetch_part, fetch_api, open_link, notify, toggle_fullscreen, take_auth,
            downloads::dl_list, downloads::dl_start, downloads::dl_toggle, downloads::dl_remove, downloads::dl_folder, downloads::dl_show,
            files::files_roots, files::files_add, files::files_forget, files::files_list, files::files_open, files::fetch_server,
            #[cfg(any(windows, target_os = "macos"))] mpv::mpv_open, #[cfg(any(windows, target_os = "macos"))] mpv::mpv_set, #[cfg(any(windows, target_os = "macos"))] mpv::mpv_seek, #[cfg(any(windows, target_os = "macos"))] mpv::mpv_close])
        .setup(|app| {
            downloads::begin(app.handle());
            #[cfg(any(windows, target_os = "macos"))]
            app.manage(mpv::Mpv::default());
            #[cfg(all(windows, debug_assertions))]
            app.deep_link().register_all()?;
            let h = app.handle().clone();
            let got = move |u: String| {
                if !u.starts_with("orbo://auth") { return; }
                if let Ok(mut p) = h.state::<Pending>().0.lock() { *p = Some(u); }
                front(&h);
                let _ = h.emit("auth-link", ());
            };
            if let Ok(Some(urls)) = app.deep_link().get_current() { for u in urls { got(u.to_string()); } }
            app.deep_link().on_open_url(move |e| { for u in e.urls() { got(u.to_string()); } });
            Ok(())
        })
        .on_window_event(|w, e| {
            #[cfg(any(windows, target_os = "macos"))]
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
