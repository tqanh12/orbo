//! Films and episodes saved on the computer (iOS: Downloads.swift). docs/APP_SPEC.md 19.5.
//! The page names a download only by its id; paths are made and kept here, so a page can neither read nor delete other files.
use std::{collections::{BTreeMap, HashMap}, fs::{self, File, OpenOptions}, io::{Read, Seek, SeekFrom, Write}, path::{Path, PathBuf}, sync::{atomic::{AtomicBool, Ordering::Relaxed}, Arc, Mutex, MutexGuard}, time::{Duration, Instant}};
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Manager, State};

const AT_ONCE: usize = 3;
const FILMS: [&str; 14] = ["mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "mts", "wmv", "flv", "mpg", "mpeg", "ogv"];

#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Sub { lang: String, addon: String, url: String, file: String }
#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Item {
    pub id: String, url: String, headers: BTreeMap<String, String>, title: String, meta: serde_json::Value, video_id: String, season: Option<u32>, episode: Option<u32>, ep_name: String, auto: bool,
    /// filled in here
    subs: Vec<Sub>, dir: PathBuf, file: String, size: u64, have: u64, speed: u64, state: String, error: String, at: u64,
}
#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct Book { folder: Option<PathBuf>, items: Vec<Item> }
#[derive(Default)]
pub struct Downloads { book: Mutex<Book>, stop: Mutex<HashMap<String, Arc<AtomicBool>>>, told: Mutex<Option<Instant>> }
impl Downloads { fn book(&self) -> MutexGuard<'_, Book> { self.book.lock().unwrap_or_else(|e| e.into_inner()) } }

fn list_file(app: &AppHandle) -> Option<PathBuf> { app.path().app_data_dir().ok().map(|d| d.join("downloads.json")) }
fn save(app: &AppHandle, b: &Book) {
    let Some(f) = list_file(app) else { return }; if let Some(d) = f.parent() { let _ = fs::create_dir_all(d); }
    let tmp = f.with_extension("tmp"); if let Ok(t) = serde_json::to_vec(b) { if fs::write(&tmp, t).is_ok() { let _ = fs::rename(&tmp, &f); } }
}
fn folder(app: &AppHandle, b: &Book) -> PathBuf { b.folder.clone().unwrap_or_else(|| app.path().video_dir().or_else(|_| app.path().app_data_dir()).unwrap_or_default().join("Orbo")) }
fn part(i: &Item) -> PathBuf { i.dir.join(format!("{}.part", i.id)) }

/// At start: what was under way when the app closed carries on.
pub fn begin(app: &AppHandle) {
    let st = app.state::<Downloads>();
    if let Some(b) = list_file(app).and_then(|f| fs::read(f).ok()).and_then(|t| serde_json::from_slice::<Book>(&t).ok()) { *st.book() = b; }
    for i in st.book().items.iter_mut() { if i.state == "loading" { i.state = "waiting".into(); } if i.state != "done" { i.have = fs::metadata(part(i)).map_or(0, |m| m.len()); } i.speed = 0; }
    next(app);
}
/// Tells the page; progress alone at most twice a second.
fn tell(app: &AppHandle, always: bool) {
    let st = app.state::<Downloads>(); { let mut t = st.told.lock().unwrap_or_else(|e| e.into_inner()); if !always && t.is_some_and(|t| t.elapsed() < Duration::from_millis(500)) { return; } *t = Some(Instant::now()); }
    let l = st.book().items.clone();
    // the taskbar button (Windows) or Dock icon (Mac) shows how far they are
    let (have, size) = l.iter().filter(|i| i.state == "loading" && i.size > 0).fold((0, 0), |a, i| (a.0 + i.have, a.1 + i.size));
    if let Some(w) = app.get_webview_window("main") { use tauri::window::{ProgressBarState, ProgressBarStatus::*}; let _ = w.set_progress_bar(ProgressBarState { status: Some(if size > 0 { Normal } else { None }), progress: (size > 0).then(|| (have * 100 / size) as u64) }); }
    let _ = app.emit_to("main", "downloads", l);
}
fn change(app: &AppHandle, id: &str, f: impl FnOnce(&mut Item)) { let st = app.state::<Downloads>(); { let mut b = st.book(); if let Some(i) = b.items.iter_mut().find(|i| i.id == id) { f(i); } save(app, &b); } tell(app, true); }

/// Starts waiting downloads, oldest first.
fn next(app: &AppHandle) {
    let st = app.state::<Downloads>(); let mut go = vec![];
    { let mut b = st.book(); let mut n = b.items.iter().filter(|i| i.state == "loading").count();
      for i in b.items.iter_mut().rev() { if n >= AT_ONCE { break; } if i.state == "waiting" { i.state = "loading".into(); i.error.clear(); n += 1; go.push(i.clone()); } } }
    for i in go {
        let stop = Arc::new(AtomicBool::new(false)); st.stop.lock().unwrap_or_else(|e| e.into_inner()).insert(i.id.clone(), stop.clone()); let app = app.clone();
        std::thread::spawn(move || {
            let r = run(&app, &i, &stop); let st = app.state::<Downloads>();
            { let mut s = st.stop.lock().unwrap_or_else(|e| e.into_inner()); if s.get(&i.id).is_some_and(|x| Arc::ptr_eq(x, &stop)) { s.remove(&i.id); } }
            if stop.load(Relaxed) { next(&app); return; }   // paused or removed: that command wrote it down
            change(&app, &i.id, |x| { x.speed = 0; match r { Ok(file) => { x.file = file; x.state = "done".into(); x.have = x.size; } Err(e) => { x.state = "failed".into(); x.error = e; } } });
            next(&app);
        });
    }
}

enum Bad { Again(String), End(String) }
fn run(app: &AppHandle, i: &Item, stop: &AtomicBool) -> Result<String, String> {
    fs::create_dir_all(&i.dir).map_err(|e| e.to_string())?; let mut tries = 0;
    for (n, s) in i.subs.iter().enumerate() {
        if !s.file.is_empty() || stop.load(Relaxed) { continue; }
        if let Ok(body) = super::download(&s.url) {
            let lang: String = s.lang.chars().filter(|c| c.is_ascii_alphanumeric()).take(8).collect(); let ext = super::file_name("x", &s.url, &body); let ext = ext.rsplit('.').next().unwrap_or("srt");
            let name = format!("{}.{}{}.{ext}", stem(&i.file), if n > 0 { format!("{}.", n + 1) } else { String::new() }, if lang.is_empty() { "und" } else { &lang });
            if fs::write(i.dir.join(&name), body).is_ok() { change(app, &i.id, |x| if let Some(s) = x.subs.get_mut(n) { s.file = name; }); }
        }
    }
    loop {
        let before = fs::metadata(part(i)).map_or(0, |m| m.len());
        match fetch(app, i, stop) {
            Ok(ext) => {
                if stop.load(Relaxed) { return Err(String::new()); }
                let name = match ext { Some(e) => format!("{}.{e}", stem(&i.file)), None => i.file.clone() };
                let _ = fs::remove_file(i.dir.join(&name)); fs::rename(part(i), i.dir.join(&name)).map_err(|e| e.to_string())?; return Ok(name);
            }
            Err(Bad::End(e)) => return Err(e),
            Err(Bad::Again(e)) => {
                if fs::metadata(part(i)).map_or(0, |m| m.len()) > before { tries = 0; } tries += 1; if tries > 5 { return Err(e); }
                for _ in 0..(tries * tries * 4) { if stop.load(Relaxed) { return Err(String::new()); } std::thread::sleep(Duration::from_millis(500)); }
            }
        }
        if stop.load(Relaxed) { return Err(String::new()); }
    }
}
/// One connection, from where the file ends. Returns another ending for the name when the server knows better.
fn fetch(app: &AppHandle, i: &Item, stop: &AtomicBool) -> Result<Option<String>, Bad> {
    let have = fs::metadata(part(i)).map_or(0, |m| m.len());
    let mut r = ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(20)).timeout_read(Duration::from_secs(45)).build().get(&i.url).set("user-agent", "Mozilla/5.0").set("accept-encoding", "identity");
    for (k, v) in &i.headers { if crate::players::header_ok(k, v) { r = r.set(k, v); } }
    if have > 0 { r = r.set("range", &format!("bytes={have}-")); }
    let r = match r.call() {
        Ok(r) => r,
        Err(ureq::Error::Status(416, _)) if have > 0 && have == i.size => return Ok(None),
        Err(ureq::Error::Status(416, _)) => { let _ = fs::remove_file(part(i)); return Err(Bad::Again("HTTP 416".into())); }
        Err(ureq::Error::Status(c, _)) if c == 429 || c >= 500 => return Err(Bad::Again(format!("HTTP {c}"))),
        Err(ureq::Error::Status(c, _)) => return Err(Bad::End(format!("HTTP {c}"))),
        Err(ureq::Error::Transport(e)) => return Err(Bad::Again(e.kind().to_string())),
    };
    let kind = r.header("content-type").unwrap_or("").to_ascii_lowercase();
    if kind.starts_with("text/") || kind.contains("mpegurl") || kind.contains("dash+xml") || kind.contains("json") { return Err(Bad::End("not a file".into())); }   // an error page, or a stream made of thousands of pieces
    let on = r.status() == 206 && r.header("content-range").is_some_and(|c| c.starts_with(&format!("bytes {have}-"))); let have = if on { have } else { 0 };
    let size = if on { r.header("content-range").and_then(|c| c.rsplit('/').next()?.parse().ok()) } else { r.header("content-length").and_then(|c| c.parse().ok()) }.unwrap_or(0u64);
    let ext = ending(&i.url).is_none().then(|| r.header("content-disposition").and_then(|d| ending(d.trim_end_matches(['"', ';']))).or(if kind.contains("matroska") { Some("mkv".into()) } else { None })).flatten();
    let mut f = if on { OpenOptions::new().append(true).open(part(i)) } else { File::create(part(i)) }.map_err(|e| Bad::End(e.to_string()))?;
    let (mut n, mut buf, mut body, mut mark) = (have, vec![0u8; 1 << 18], r.into_reader(), (Instant::now(), have)); progress(app, i, n, size, 0);
    loop {
        if stop.load(Relaxed) { return Ok(None); }
        let k = body.read(&mut buf).map_err(|e| Bad::Again(e.to_string()))?; if k == 0 { break; }
        f.write_all(&buf[..k]).map_err(|e| Bad::End(e.to_string()))?; n += k as u64;
        let t = mark.0.elapsed(); if t >= Duration::from_secs(1) { progress(app, i, n, size, ((n - mark.1) as f64 / t.as_secs_f64()) as u64); mark = (Instant::now(), n); }
    }
    if size > 0 && n < size { return Err(Bad::Again("connection closed".into())); } if n == 0 { return Err(Bad::End("empty".into())); }
    progress(app, i, n, n, 0); Ok(ext)
}
fn progress(app: &AppHandle, i: &Item, have: u64, size: u64, speed: u64) {
    { let st = app.state::<Downloads>(); let mut b = st.book(); if let Some(x) = b.items.iter_mut().find(|x| x.id == i.id) { x.have = have; x.size = size; x.speed = speed; } } tell(app, false);
}

fn stem(f: &str) -> &str { f.rsplit_once('.').map_or(f, |x| x.0) }
fn ending(url: &str) -> Option<String> { let p = url.split(['?', '#']).next().unwrap_or(""); let e = p.rsplit_once('.')?.1.to_ascii_lowercase(); FILMS.contains(&e.as_str()).then_some(e) }
/// A name every system accepts.
fn clean(t: &str) -> String {
    let s: String = t.chars().map(|c| if c.is_control() || "\\/:*?\"<>|".contains(c) { ' ' } else { c }).take(110).collect(); let s = s.split_whitespace().collect::<Vec<_>>().join(" "); let s = s.trim_matches(['.', ' ']).to_string();
    let up = s.to_ascii_uppercase(); let dev = ["CON", "PRN", "AUX", "NUL"].contains(&up.as_str()) || (up.len() == 4 && (up.starts_with("COM") || up.starts_with("LPT")));
    if s.is_empty() { "Film".into() } else if dev { format!("{s}_") } else { s }
}
fn id_ok(id: &str) -> bool { (8..=40).contains(&id.len()) && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') }

#[tauri::command]
pub fn dl_list(st: State<Downloads>) -> Vec<Item> { st.book().items.clone() }
#[tauri::command(async)]
pub fn dl_start(app: AppHandle, st: State<Downloads>, mut item: Item) -> Result<(), String> {
    if !crate::players::web_url(&item.url) || !id_ok(&item.id) { return Err("not a web link".into()); }
    { let mut b = st.book(); if b.items.iter().any(|i| i.id == item.id || i.video_id == item.video_id) { return Ok(()); }
      item.dir = folder(&app, &b); fs::create_dir_all(&item.dir).map_err(|e| e.to_string())?;
      let (base, ext) = (clean(&item.title), ending(&item.url).unwrap_or("mp4".into())); let mut n = 1;
      item.file = loop { let f = if n == 1 { format!("{base}.{ext}") } else { format!("{base} ({n}).{ext}") }; if !item.dir.join(&f).exists() && !b.items.iter().any(|i| i.dir == item.dir && stem(&i.file) == stem(&f)) { break f; } n += 1; };
      item.subs.truncate(8); for s in item.subs.iter_mut() { s.file.clear(); } item.state = "waiting".into(); item.size = 0; item.have = 0; item.error.clear();
      item.at = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs()); b.items.insert(0, item); save(&app, &b); }
    next(&app); tell(&app, true); Ok(())
}
fn halt(st: &Downloads, id: &str) { if let Some(s) = st.stop.lock().unwrap_or_else(|e| e.into_inner()).remove(id) { s.store(true, Relaxed); } }
/// Pause, or carry on (also after a failure). A fresh link may come along: some expire.
#[tauri::command(async)]
pub fn dl_toggle(app: AppHandle, st: State<Downloads>, id: String, url: Option<String>) {
    let now = st.book().items.iter().find(|i| i.id == id).map(|i| i.state.clone()).unwrap_or_default();
    match now.as_str() {
        "loading" | "waiting" => { change(&app, &id, |i| { i.state = "paused".into(); i.speed = 0; }); halt(&st, &id); }
        "paused" | "failed" => change(&app, &id, |i| { i.state = "waiting".into(); if let Some(u) = url.filter(|u| crate::players::web_url(u)) { i.url = u; } }),
        _ => return,
    }
    next(&app); tell(&app, true);
}
#[tauri::command(async)]
pub fn dl_remove(app: AppHandle, st: State<Downloads>, id: String) -> Result<(), String> {
    halt(&st, &id); let Some(i) = st.book().items.iter().find(|i| i.id == id).cloned() else { return Ok(()) };
    if i.state == "done" { let f = i.dir.join(&i.file); if f.exists() { fs::remove_file(&f).map_err(|e| e.to_string())?; } }
    for s in &i.subs { if !s.file.is_empty() { let _ = fs::remove_file(i.dir.join(&s.file)); } }
    { let mut b = st.book(); b.items.retain(|x| x.id != id); save(&app, &b); } tell(&app, true); next(&app);
    for _ in 0..20 { if !part(&i).exists() || fs::remove_file(part(&i)).is_ok() { break; } std::thread::sleep(Duration::from_millis(250)); }   // its thread may still hold it
    Ok(())
}
/// The folder for new downloads; `pick` asks for another one first.
#[tauri::command(async)]
pub fn dl_folder(app: AppHandle, st: State<Downloads>, pick: bool) -> String {
    if pick { use tauri_plugin_dialog::DialogExt; if let Some(p) = app.dialog().file().set_directory(folder(&app, &st.book())).blocking_pick_folder().and_then(|p| p.into_path().ok()) { let mut b = st.book(); b.folder = Some(p); save(&app, &b); } }
    folder(&app, &st.book()).to_string_lossy().into_owned()
}
/// Shows the file, or the folder, in Explorer / Finder / the file manager.
#[tauri::command(async)]
pub fn dl_show(app: AppHandle, st: State<Downloads>, id: Option<String>) -> Result<(), String> {
    let f = { let b = st.book(); match id.and_then(|id| b.items.iter().find(|i| i.id == id && i.state == "done").map(|i| i.dir.join(&i.file))) { Some(f) => f, None => folder(&app, &b) } };
    if f.is_dir() { return crate::open_outside(f.to_string_lossy().into_owned()); } else if f.exists() { tauri_plugin_opener::reveal_item_in_dir(f) } else { return Err("the file is gone".into()) }.map_err(|e| e.to_string())
}

/// `orbo-file://dl/<id>` = the film, `orbo-file://dl/<id>/<n>` = its n-th subtitle.
pub fn local(app: &AppHandle, url: &str) -> Option<PathBuf> {
    let mut p = url.strip_prefix("orbo-file://dl/")?.split('/'); let id = p.next()?; let st = app.state::<Downloads>(); let b = st.book(); let i = b.items.iter().find(|i| i.id == id)?;
    let f = match p.next() { Some(n) => &i.subs.get(n.parse::<usize>().ok()?)?.file, None => { if i.state != "done" { return None; } &i.file } };
    if f.is_empty() { None } else { Some(i.dir.join(f)) }
}
/// The same answer as a web server's: ("206 bytes 0-9/100", body)
pub fn read_part(f: &Path, range: &str) -> Result<(String, Vec<u8>), String> {
    let e = |e: std::io::Error| e.to_string(); let mut f = File::open(f).map_err(e)?; let size = f.metadata().map_err(e)?.len(); let mut out = vec![];
    if range.is_empty() { f.take(2_000_001).read_to_end(&mut out).map_err(e)?; if out.len() > 2_000_000 { return Err("too large".into()); } return Ok(("200 ".into(), out)); }
    let (a, b) = range.trim_start_matches("bytes=").split_once('-').ok_or("bad range")?; let last = size.saturating_sub(1);
    let (a, b) = if a.is_empty() { (size.saturating_sub(b.parse().map_err(|_| "bad range")?), last) } else { (a.parse::<u64>().map_err(|_| "bad range")?, b.parse().unwrap_or(last).min(last)) };
    if a > b || b - a > 2_000_000 { return Err("bad range".into()); }
    f.seek(SeekFrom::Start(a)).map_err(e)?; f.take(b - a + 1).read_to_end(&mut out).map_err(e)?; Ok((format!("206 bytes {a}-{b}/{size}"), out))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn names() {
        assert_eq!(clean("A: B / C?  S1E2."), "A B C S1E2"); assert_eq!(clean("con"), "con_"); assert_eq!(clean("..."), "Film"); assert_eq!(clean("..\\..\\x"), "x".to_string().as_str().trim());
        assert_eq!(ending("https://a.test/x.MKV?k=1.mp4"), Some("mkv".into())); assert_eq!(ending("https://a.test/play"), None); assert_eq!(ending("attachment; filename=\"a.b.mkv"), Some("mkv".into()));
        assert!(id_ok("0123-abcd")); assert!(!id_ok("../../abcd"));
    }
    #[test]
    fn parts() {
        let f = std::env::temp_dir().join("orbo-part-test.bin"); fs::write(&f, b"0123456789").unwrap();
        assert_eq!(read_part(&f, "bytes=2-4").unwrap(), ("206 bytes 2-4/10".into(), b"234".to_vec())); assert_eq!(read_part(&f, "bytes=-3").unwrap().1, b"789"); assert_eq!(read_part(&f, "").unwrap().0, "200 "); let _ = fs::remove_file(&f);
    }
}
