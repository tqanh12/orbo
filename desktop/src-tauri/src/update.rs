//! New version from inside the app (docs/APP_SPEC.md 19.7). The page asks GitHub which release is official and shows it; this fetches the file, checks it and starts it.
//! Only files of Orbo's own releases, only when their SHA-256 is the one GitHub names. Windows: the installer, which closes and reopens the app. Linux: an AppImage is replaced
//! where it lies. Everything else (.deb, .rpm, the .msi, Mac) belongs to the system: the page opens the download.
use std::{fs, io::{Read, Write}, path::{Path, PathBuf}, sync::atomic::{AtomicU32, Ordering::Relaxed}, time::{Duration, Instant}};
use tauri::{AppHandle, Emitter};
#[cfg(windows)] use tauri::Manager;

const FROM: &str = "https://github.com/tqanh12/orbo/releases/download/";
const MOST: u64 = 600_000_000;
/// Counts up with every start and stop: a download whose number is no longer the current one ends.
static RUN: AtomicU32 = AtomicU32::new(0);

fn ours(url: &str) -> bool { let ok = |p: &str| url.strip_prefix(p).is_some_and(|r| !r.is_empty() && !r.contains("..") && r.bytes().all(|b| b.is_ascii_alphanumeric() || b"/-_.".contains(&b))); ok(FROM) || option_env!("ORBO_TEST").is_some_and(|t| ok(&format!("{t}/update/"))) }

/// The file this copy of the app was started from, when it can be replaced by itself.
#[cfg(target_os = "linux")]
fn appimage() -> Option<PathBuf> {
    let f = std::env::var_os("APPIMAGE").map(PathBuf::from).filter(|f| f.is_file())?; let probe = f.with_file_name(format!(".orbo-write-{}", std::process::id()));
    fs::write(&probe, b"").ok()?; let _ = fs::remove_file(&probe); Some(f)
}

/// "self" = `update_get` can do it, "link" = the page opens the download.
#[tauri::command]
pub fn update_how() -> &'static str {
    #[cfg(windows)]   // the .msi has no uninstall.exe beside the program; the setup would put a second copy next to it
    if std::env::current_exe().ok().and_then(|e| Some(e.parent()?.join("uninstall.exe").is_file())).unwrap_or(false) { return "self"; }
    #[cfg(target_os = "linux")]
    if appimage().is_some() { return "self"; }
    "link"
}
#[tauri::command]
pub fn update_stop() { RUN.fetch_add(1, Relaxed); }

/// Err("stopped"), Err("mismatch") or what went wrong.
#[tauri::command(async)]
pub fn update_get(app: AppHandle, url: String, sha256: String) -> Result<(), String> {
    if !ours(&url) || sha256.len() != 64 { return Err("not a release of Orbo".into()); }
    let run = RUN.fetch_add(1, Relaxed) + 1;
    #[cfg(windows)]
    {
        let d = app.path().app_cache_dir().map_err(|e| e.to_string())?.join("update"); let _ = fs::remove_dir_all(&d); fs::create_dir_all(&d).map_err(|e| e.to_string())?; let f = d.join("Orbo-setup.exe");
        fetch(&app, &url, &sha256, &f, run)?;
        // /P = only a progress bar, /R = open Orbo again, /UPDATE = keep shortcuts as they are (what Tauri's own updater passes)
        std::process::Command::new(&f).args(["/P", "/R", "/UPDATE"]).spawn().map_err(|e| e.to_string())?;
        app.exit(0); return Ok(());
    }
    #[cfg(target_os = "linux")]
    {
        let f = appimage().ok_or("not an AppImage")?; let part = f.with_file_name(".orbo-update.part");
        let done = fetch(&app, &url, &sha256, &part, run).and_then(|()| swap(&part, &f)); if done.is_err() { let _ = fs::remove_file(&part); } done?;
        // a second start would hand over to this window: wait until it is gone
        let mut c = std::process::Command::new("sh"); crate::mpv::surface::clean(&mut c); use std::os::unix::process::CommandExt;
        c.args(["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep .2; done; exec \"$0\""]).arg(&f).arg(std::process::id().to_string()).process_group(0).spawn().map_err(|e| e.to_string())?;
        app.exit(0); return Ok(());
    }
    #[allow(unreachable_code)]
    { let _ = (app, run); Err("the system installs this app".into()) }
}

/// The new file takes the place and the rights of the old one in one step; the running app keeps the old one open.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn swap(new: &Path, old: &Path) -> Result<(), String> { fs::set_permissions(new, fs::metadata(old).map_err(|e| e.to_string())?.permissions()).and_then(|()| fs::rename(new, old)).map_err(|e| e.to_string()) }

#[cfg_attr(target_os = "macos", allow(dead_code))]
fn fetch(app: &AppHandle, url: &str, sha256: &str, to: &Path, run: u32) -> Result<(), String> {
    let r = ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(20)).timeout_read(Duration::from_secs(45)).build().get(url).set("accept-encoding", "identity").call().map_err(|e| e.to_string())?;
    let size: u64 = r.header("content-length").and_then(|v| v.parse().ok()).unwrap_or(0); if size > MOST { return Err("too large".into()); }
    let mut told = Instant::now(); copy(&mut r.into_reader(), to, sha256, |have| {
        if RUN.load(Relaxed) != run { return false; } if told.elapsed() > Duration::from_millis(150) { told = Instant::now(); let _ = app.emit_to("main", "update", (have, size)); } true
    })
}
/// Writes the stream to a file and keeps it only when it is the right one. `go` hears how far it is and may stop it.
fn copy(from: &mut dyn Read, to: &Path, sha256: &str, mut go: impl FnMut(u64) -> bool) -> Result<(), String> {
    let done = (|| {
        let mut f = fs::File::create(to).map_err(|e| e.to_string())?; let (mut sum, mut have, mut b) = (ring::digest::Context::new(&ring::digest::SHA256), 0u64, vec![0u8; 1 << 16]);
        loop {
            let n = from.read(&mut b).map_err(|e| e.to_string())?; if n == 0 { break; } have += n as u64; if have > MOST { return Err("too large".to_string()); }
            f.write_all(&b[..n]).map_err(|e| e.to_string())?; sum.update(&b[..n]); if !go(have) { return Err("stopped".into()); }
        }
        f.sync_all().map_err(|e| e.to_string())?; let got: String = sum.finish().as_ref().iter().map(|x| format!("{x:02x}")).collect();
        if got.eq_ignore_ascii_case(sha256) { Ok(()) } else { Err("mismatch".into()) }
    })();
    if done.is_err() { let _ = fs::remove_file(to); } done
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_own_releases() {
        assert!(ours("https://github.com/tqanh12/orbo/releases/download/windows/Orbo-windows-setup.exe"));
        for u in ["https://github.com/tqanh12/orbo/releases/download/", "https://github.com/tqanh12/orbo2/releases/download/windows/x.exe", "https://github.com/tqanh12/orbo/releases/download/../../../evil/x.exe", "http://github.com/tqanh12/orbo/releases/download/windows/x.exe", "https://github.com/tqanh12/orbo/releases/download/x.exe?y=1"] { assert!(!ours(u), "{u}"); }
    }
    #[test]
    fn only_the_right_file_stays() {
        let d = std::env::temp_dir().join(format!("orbo-up-{}", std::process::id())); fs::create_dir_all(&d).unwrap(); let (f, old) = (d.join("new"), d.join("old"));
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
        assert_eq!(copy(&mut &b"abd"[..], &f, abc, |_| true), Err("mismatch".into())); assert!(!f.exists());
        assert_eq!(copy(&mut &b"abc"[..], &f, abc, |_| false), Err("stopped".into())); assert!(!f.exists());
        copy(&mut &b"abc"[..], &f, &abc.to_uppercase(), |_| true).unwrap(); fs::write(&old, "before").unwrap(); swap(&f, &old).unwrap(); assert_eq!(fs::read(&old).unwrap(), b"abc"); assert!(!f.exists());
        let _ = fs::remove_dir_all(d);
    }
}
