//! Finds the video players installed on this computer and builds their command lines.
use std::path::PathBuf;

pub struct Player {
    pub id: &'static str,
    pub name: &'static str,
    pub path: PathBuf,
}

/// Only plain web links reach a player: anything else could be read as an option or a local program.
pub fn web_url(u: &str) -> bool {
    let l = u.to_ascii_lowercase();
    (l.starts_with("https://") || l.starts_with("http://")) && !u.chars().any(|c| c.is_control() || c == '"')
}

fn clock(s: u32) -> String {
    format!("{:02}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60)
}

/// Arguments for one player. `sub` is a file written by this app, `start` is in seconds.
pub fn args(id: &str, url: &str, sub: Option<&str>, start: u32, title: &str) -> Vec<String> {
    let title: String = title.chars().filter(|c| !c.is_control() && *c != '"').collect();
    let mut a = vec![];
    match id {
        "vlc" => {
            if start > 0 { a.push(format!("--start-time={start}")); }
            if let Some(s) = sub { a.push(format!("--sub-file={s}")); }
            a.push(format!("--meta-title={title}"));
            a.push(url.into());
        }
        "mpv" | "iina" | "celluloid" => {
            let p = if id != "mpv" { "--mpv-" } else { "--" };
            if start > 0 { a.push(format!("{p}start={start}")); }
            if let Some(s) = sub { a.push(format!("{p}sub-file={s}")); }
            a.push(format!("{p}force-media-title={title}"));
            if id == "mpv" { a.push("--".into()); }
            a.push(url.into());
        }
        "potplayer" => {
            a.push(url.into());
            if start > 0 { a.push(format!("/seek={}", clock(start))); }
            if let Some(s) = sub { a.push(format!("/sub={s}")); }
        }
        _ => a.push(url.into()),
    }
    a
}

#[cfg(windows)]
pub fn installed() -> Vec<Player> {
    use winreg::{enums::*, RegKey};
    // what the installers register: "App Paths\<exe>", then the usual folders
    let app_path = |exe: &str| -> Option<PathBuf> {
        for root in [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE] {
            let key = format!("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\App Paths\\{exe}");
            if let Ok(p) = RegKey::predef(root).open_subkey(key).and_then(|k| k.get_value::<String, _>("")) {
                let p = PathBuf::from(p.trim_matches('"'));
                if p.is_file() { return Some(p); }
            }
        }
        None
    };
    let folders: Vec<PathBuf> = ["ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA", "USERPROFILE"].iter().filter_map(std::env::var_os).map(PathBuf::from).collect();
    let on_path: Vec<PathBuf> = std::env::var_os("PATH").map(|p| std::env::split_paths(&p).collect()).unwrap_or_default();
    let find = |exes: &[&str], subs: &[&str]| -> Option<PathBuf> {
        exes.iter().find_map(|e| app_path(e))
            .or_else(|| folders.iter().flat_map(|f| subs.iter().flat_map(move |s| exes.iter().map(move |e| f.join(s).join(e)))).find(|p| p.is_file()))
            .or_else(|| on_path.iter().filter(|p| p.is_absolute()).flat_map(|d| exes.iter().map(move |e| d.join(e))).find(|p| p.is_file()))
    };
    let mut out = vec![];
    let mut add = |id, name, path: Option<PathBuf>| if let Some(path) = path { out.push(Player { id, name, path }) };
    add("vlc", "VLC", find(&["vlc.exe"], &["VideoLAN\\VLC"]));
    add("mpv", "mpv", find(&["mpv.exe"], &["mpv", "MPV Player", "Programs\\mpv", "scoop\\apps\\mpv\\current"]));
    add("potplayer", "PotPlayer", find(&["PotPlayerMini64.exe", "PotPlayerMini.exe"], &["DAUM\\PotPlayer", "Programs\\DAUM\\PotPlayer"]));
    out
}

#[cfg(target_os = "macos")]
pub fn installed() -> Vec<Player> {
    let mut roots = vec![PathBuf::from("/Applications")];
    if let Some(h) = std::env::var_os("HOME") { roots.push(PathBuf::from(h).join("Applications")); }
    let app = |inner: &str| roots.iter().map(|r| r.join(inner)).find(|p| p.is_file());
    let mut out = vec![];
    let mut add = |id, name, path: Option<PathBuf>| if let Some(path) = path { out.push(Player { id, name, path }) };
    add("vlc", "VLC", app("VLC.app/Contents/MacOS/VLC"));
    add("iina", "IINA", app("IINA.app/Contents/MacOS/iina-cli"));
    add("mpv", "mpv", ["/opt/homebrew/bin/mpv", "/usr/local/bin/mpv"].iter().map(PathBuf::from).find(|p| p.is_file()).or_else(|| app("mpv.app/Contents/MacOS/mpv")));
    out
}

/// Programs of the system, then those installed as Flatpak or Snap (small start scripts with these names).
#[cfg(target_os = "linux")]
pub fn installed() -> Vec<Player> {
    let mut dirs: Vec<PathBuf> = std::env::var_os("PATH").map(|p| std::env::split_paths(&p).filter(|p| p.is_absolute()).collect()).unwrap_or_default();
    dirs.extend(["/usr/bin", "/usr/local/bin", "/snap/bin", "/var/lib/flatpak/exports/bin"].map(PathBuf::from)); if let Some(h) = std::env::var_os("HOME") { dirs.push(PathBuf::from(h).join(".local/share/flatpak/exports/bin")); }
    let find = |names: &[&str]| names.iter().flat_map(|n| dirs.iter().map(move |d| d.join(n))).find(|p| p.is_file());
    let mut out = vec![];
    let mut add = |id, name, path: Option<PathBuf>| if let Some(path) = path { out.push(Player { id, name, path }) };
    add("vlc", "VLC", find(&["vlc", "org.videolan.VLC"]));
    add("mpv", "mpv", find(&["mpv", "io.mpv.Mpv"]));
    add("celluloid", "Celluloid", find(&["celluloid", "io.github.celluloid_player.Celluloid"]));
    out
}

/// Request headers a page may set for a film.
pub fn header_ok(k: &str, v: &str) -> bool { !k.is_empty() && k.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') && !v.contains(['\r', '\n', '\0']) && !k.eq_ignore_ascii_case("range") && !k.eq_ignore_ascii_case("host") }

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn headers() { assert!(header_ok("Referer", "https://a.test/")); assert!(!header_ok("X", "a\r\nHost: b")); assert!(!header_ok("X Y", "a")); assert!(!header_ok("Range", "bytes=0-")); }
    const U: &str = "https://a.test/film.mp4?x=1&y=2";

    #[test]
    fn only_web_links() {
        assert!(web_url(U) && web_url("HTTP://a.test/x"));
        for bad in ["file:///c:/x.exe", "--intf=rc", "C:\\x.mp4", "smb://a/b", "https://a.test/\"x", "https://a.test/\nx", ""] { assert!(!web_url(bad), "{bad}"); }
    }
    #[test]
    fn vlc() {
        assert_eq!(args("vlc", U, Some("C:\\t\\a b.srt"), 95, "Big \"Buck\""), ["--start-time=95", "--sub-file=C:\\t\\a b.srt", "--meta-title=Big Buck", U]);
        assert_eq!(args("vlc", U, None, 0, "A"), ["--meta-title=A", U]);
    }
    #[test]
    fn mpv_and_iina() {
        assert_eq!(args("mpv", U, None, 10, "A"), ["--start=10", "--force-media-title=A", "--", U]);
        assert_eq!(args("iina", U, Some("/t/a.srt"), 0, "A"), ["--mpv-sub-file=/t/a.srt", "--mpv-force-media-title=A", U]);
        assert_eq!(args("celluloid", U, None, 5, "A"), ["--mpv-start=5", "--mpv-force-media-title=A", U]);
    }
    #[test]
    fn potplayer() {
        assert_eq!(args("potplayer", U, Some("C:\\t\\a.srt"), 3725, "A"), [U, "/seek=01:02:05", "/sub=C:\\t\\a.srt"]);
    }
}
