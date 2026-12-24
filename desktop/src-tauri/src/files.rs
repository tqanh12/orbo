//! Films on this computer and the user's own media server (iOS: MediaSources.swift, Plex.swift). docs/APP_SPEC.md 19.6.
//! The page only knows folders and files the user picked in the system's dialog, by id and by path inside the folder.
use std::{collections::HashMap, fs, io::Read, path::{Component, Path, PathBuf}, sync::{Mutex, MutexGuard}, time::Duration};
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Manager, State};
use tauri_plugin_dialog::DialogExt;

const PLAYS: [&str; 25] = ["mkv", "mp4", "m4v", "mov", "avi", "wmv", "flv", "webm", "ts", "m2ts", "mts", "ogm", "ogv", "mpg", "mpeg", "vob", "m3u8", "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "3gp"];
const SUBS: [&str; 4] = ["srt", "vtt", "ass", "ssa"];
#[derive(Clone, Serialize, Deserialize)]
struct Folder { id: String, name: String, path: PathBuf }
#[derive(Default)]
pub struct Files { folders: Mutex<Option<Vec<Folder>>>, single: Mutex<HashMap<String, PathBuf>> }
#[derive(Serialize)]
pub struct Entry { name: String, path: String, dir: bool, size: u64, subs: Vec<String> }
#[derive(Serialize)]
pub struct Picked { id: String, name: String, url: String, subs: Vec<String> }
#[derive(Serialize)]
pub struct Root { id: String, name: String, path: String, there: bool }

fn book(app: &AppHandle) -> Option<PathBuf> { app.path().app_data_dir().ok().map(|d| d.join("folders.json")) }
fn folders<'a>(app: &AppHandle, st: &'a Files) -> MutexGuard<'a, Option<Vec<Folder>>> {
    let mut g = st.folders.lock().unwrap_or_else(|e| e.into_inner()); if g.is_none() { *g = Some(book(app).and_then(|f| fs::read(f).ok()).and_then(|t| serde_json::from_slice(&t).ok()).unwrap_or_default()); } g
}
fn save(app: &AppHandle, l: &[Folder]) { if let (Some(f), Ok(t)) = (book(app), serde_json::to_vec(l)) { if let Some(d) = f.parent() { let _ = fs::create_dir_all(d); } let _ = fs::write(f, t); } }
/// The same folder gives the same id, so the place in a film is found again.
fn id_of(p: &Path) -> String { let mut h: u64 = 5381; for b in p.to_string_lossy().bytes() { h = h.wrapping_mul(33).wrapping_add(b as u64); } format!("{h:x}") }
fn kind(p: &Path, l: &[&str]) -> bool { p.extension().is_some_and(|e| l.contains(&e.to_string_lossy().to_ascii_lowercase().as_str())) }
fn name(p: &Path) -> String { p.file_name().map_or_else(|| p.to_string_lossy().into_owned(), |n| n.to_string_lossy().into_owned()) }
/// Only down into the folder, never up or elsewhere (a link inside it counts by where it leads).
fn inside(root: &Path, rel: &str) -> Option<PathBuf> {
    let r = Path::new(rel); if !r.components().all(|c| matches!(c, Component::Normal(_))) { return None; }
    let (p, root) = (root.join(r).canonicalize().ok()?, root.canonicalize().ok()?); p.starts_with(&root).then_some(p)
}
/// Subtitle files next to a film that begin with its name.
fn subs_of(film: &Path) -> Vec<PathBuf> {
    let (Some(d), Some(s)) = (film.parent(), film.file_stem()) else { return vec![] }; let s = s.to_string_lossy().to_lowercase();
    let mut l: Vec<PathBuf> = fs::read_dir(d).map(|r| r.flatten().map(|e| e.path()).filter(|p| kind(p, &SUBS) && name(p).to_lowercase().starts_with(&s)).collect()).unwrap_or_default(); l.sort(); l.truncate(20); l
}
fn enc(s: &str) -> String { s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-_.~/".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect() }
fn dec(s: &str) -> Option<String> {
    let (b, mut o, mut i) = (s.as_bytes(), vec![], 0); while i < b.len() { if b[i] == b'%' { o.push(u8::from_str_radix(s.get(i + 1..i + 3)?, 16).ok()?); i += 3; } else { o.push(b[i]); i += 1; } } String::from_utf8(o).ok()
}

/// `orbo-file://dir/<folder>/<path>`, `orbo-file://one/<id>`, `orbo-file://one/<id>/<name of a subtitle beside it>`, `orbo-file://dl/…` (downloads.rs)
pub fn local(app: &AppHandle, url: &str) -> Option<PathBuf> {
    if url.starts_with("orbo-file://dl/") { return crate::downloads::local(app, url); } let st = app.state::<Files>();
    if let Some(r) = url.strip_prefix("orbo-file://dir/") {
        let (id, rel) = r.split_once('/')?; let root = folders(app, &st).as_ref()?.iter().find(|f| f.id == id)?.path.clone(); return inside(&root, &dec(rel)?).filter(|p| kind(p, &PLAYS) || kind(p, &SUBS));
    }
    let r = url.strip_prefix("orbo-file://one/")?; let (id, sub) = r.split_once('/').map_or((r, None), |(a, b)| (a, Some(b)));
    let f = st.single.lock().unwrap_or_else(|e| e.into_inner()).get(id)?.clone(); match sub { None => Some(f), Some(s) => { let s = dec(s)?; subs_of(&f).into_iter().find(|p| name(p) == s) } }
}

#[tauri::command(async)]
pub fn files_roots(app: AppHandle, st: State<Files>) -> Vec<Root> { folders(&app, &st).as_ref().map(|l| l.iter().map(|f| Root { id: f.id.clone(), name: f.name.clone(), path: f.path.to_string_lossy().into_owned(), there: f.path.is_dir() }).collect()).unwrap_or_default() }
#[tauri::command(async)]
pub fn files_add(app: AppHandle, st: State<Files>) -> bool {
    let Some(p) = app.dialog().file().blocking_pick_folder().and_then(|p| p.into_path().ok()) else { return false }; let id = id_of(&p);
    let mut g = folders(&app, &st); let l = g.get_or_insert_with(Vec::new); if !l.iter().any(|f| f.id == id) { l.push(Folder { id, name: name(&p), path: p }); save(&app, l); } true
}
/// Forgets the folder; nothing on the disk changes.
#[tauri::command(async)]
pub fn files_forget(app: AppHandle, st: State<Files>, id: String) { let mut g = folders(&app, &st); let l = g.get_or_insert_with(Vec::new); l.retain(|f| f.id != id); save(&app, l); }
#[tauri::command(async)]
pub fn files_list(app: AppHandle, st: State<Files>, id: String, path: String) -> Result<Vec<Entry>, String> {
    let root = folders(&app, &st).as_ref().and_then(|l| l.iter().find(|f| f.id == id).map(|f| f.path.clone())).ok_or("unknown folder")?; let d = if path.is_empty() { root.clone() } else { inside(&root, &path).ok_or("not in the folder")? };
    let at = |n: &str| if path.is_empty() { n.to_string() } else { format!("{path}/{n}") }; let all: Vec<_> = fs::read_dir(d).map_err(|e| e.to_string())?.flatten().collect(); let subs: Vec<String> = all.iter().map(|e| e.path()).filter(|p| kind(p, &SUBS)).map(|p| name(&p)).collect();
    let mut l: Vec<Entry> = all.iter().filter_map(|e| {
        let (p, n) = (e.path(), name(&e.path())); if n.starts_with('.') || n.starts_with('$') || n == "System Volume Information" { return None; } let m = fs::metadata(&p).ok()?; if !m.is_dir() && !kind(&p, &PLAYS) { return None; }
        let stem = p.file_stem().map(|s| s.to_string_lossy().to_lowercase()).unwrap_or_default(); let url = |n: &str| format!("orbo-file://dir/{id}/{}", enc(&at(n)));
        Some(Entry { path: if m.is_dir() { at(&n) } else { url(&n) }, dir: m.is_dir(), size: m.len(), subs: if m.is_dir() { vec![] } else { subs.iter().filter(|s| s.to_lowercase().starts_with(&stem)).map(|s| url(s)).collect() }, name: n })
    }).collect();
    l.sort_by_key(|e| (!e.dir, natural(&e.name))); Ok(l)
}
/// "Episode 2" before "Episode 10".
fn natural(s: &str) -> Vec<(u64, String)> {
    let (mut out, mut num, mut txt) = (vec![], String::new(), String::new());
    for c in s.to_lowercase().chars() { if c.is_ascii_digit() { if !txt.is_empty() { out.push((u64::MAX, std::mem::take(&mut txt))); } num.push(c); } else { if !num.is_empty() { out.push((num.parse().unwrap_or(0), String::new())); num.clear(); } txt.push(c); } }
    if !num.is_empty() { out.push((num.parse().unwrap_or(0), String::new())); } if !txt.is_empty() { out.push((u64::MAX, txt)); } out
}
/// One film from anywhere, for this run of the app.
#[tauri::command(async)]
pub fn files_open(app: AppHandle, st: State<Files>) -> Option<Picked> {
    let p = app.dialog().file().add_filter("Video", &PLAYS).blocking_pick_file()?.into_path().ok()?; let id = id_of(&p); st.single.lock().unwrap_or_else(|e| e.into_inner()).insert(id.clone(), p.clone());
    Some(Picked { url: format!("orbo-file://one/{id}"), subs: subs_of(&p).iter().map(|s| format!("orbo-file://one/{id}/{}", enc(&name(s)))).collect(), name: name(&p), id })
}

/// The user's own Jellyfin / Emby / Plex server (often http on the home network) and WeTrakr: they send no headers for web pages. First line = status and the next page's mark, then the body.
#[tauri::command(async)]
pub fn fetch_server(method: String, url: String, headers: HashMap<String, String>, body: String, secs: u64) -> Result<tauri::ipc::Response, String> {
    if !crate::players::web_url(&url) || !["GET", "POST"].contains(&method.as_str()) { return Err("bad request".into()); }
    let mut r = ureq::AgentBuilder::new().timeout(Duration::from_secs(secs.clamp(1, 60))).build().request(&method, &url);
    for (k, v) in &headers { let n = k.to_ascii_lowercase(); if crate::players::header_ok(k, v) && (["accept", "authorization", "content-type", "x-emby-authorization"].contains(&n.as_str()) || n.starts_with("x-plex-") || n.starts_with("wetrakr-api-")) { r = r.set(k, v); } }
    let r = match if body.is_empty() { r.call() } else { r.send_string(&body) } { Ok(r) | Err(ureq::Error::Status(_, r)) => r, Err(ureq::Error::Transport(e)) => return Err(e.kind().to_string()) };
    let next: String = r.header("x-pagination-next").unwrap_or("").chars().filter(char::is_ascii_graphic).collect();
    let mut out = format!("{} {next}\n", r.status()).into_bytes(); r.into_reader().take(32_000_000).read_to_end(&mut out).map_err(|e| e.to_string())?; Ok(tauri::ipc::Response::new(out))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn stays_inside() {
        let d = std::env::temp_dir().join("orbo-files-test"); fs::create_dir_all(d.join("a b")).unwrap(); fs::write(d.join("a b/Film é.mkv"), b"x").unwrap(); fs::write(d.join("a b/Film é.vi.srt"), b"x").unwrap(); fs::write(d.join("a b/other.srt"), b"x").unwrap(); fs::write(std::env::temp_dir().join("orbo-outside.mkv"), b"x").unwrap();
        assert!(inside(&d, "a b/Film é.mkv").is_some()); for bad in ["../orbo-outside.mkv", "a b/../../orbo-outside.mkv", "/etc/passwd", "C:\\Windows\\win.ini", "missing.mkv"] { assert!(inside(&d, bad).is_none(), "{bad}"); }
        assert_eq!(subs_of(&d.join("a b/Film é.mkv")).len(), 1); assert_eq!(dec(&enc("a b/Film é%.mkv")).unwrap(), "a b/Film é%.mkv"); let _ = fs::remove_dir_all(&d);
    }
    #[test]
    fn order() { let mut l = ["Ep 10", "Ep 2", "Ep 1 b", "Ep 1"]; l.sort_by_key(|s| natural(s)); assert_eq!(l, ["Ep 1", "Ep 1 b", "Ep 2", "Ep 10"]); }
}
