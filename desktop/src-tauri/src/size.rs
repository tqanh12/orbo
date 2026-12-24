//! Linux: the window's size from one start to the next, as GTK counts it: without the title bar and shadow that it draws itself on Wayland.
use gtk::prelude::*;
use std::{fs, path::PathBuf};
use tauri::{AppHandle, Manager, WebviewWindow, Window};

fn file(app: &AppHandle) -> Option<PathBuf> { app.path().app_config_dir().ok().map(|d| d.join("window-size")) }
fn read(s: &str) -> Option<(i32, i32)> { let (w, h) = s.trim().split_once('x')?; Some((w.parse().ok()?, h.parse().ok()?)).filter(|(w, h)| (900..20_000).contains(w) && (600..20_000).contains(h)) }

/// The saved size, but never larger than what the screen has room for.
pub fn restore(w: &WebviewWindow) {
    let Some((mut x, mut y)) = file(w.app_handle()).and_then(|f| fs::read_to_string(f).ok()).and_then(|s| read(&s)) else { return };
    if let Ok(Some(m)) = w.primary_monitor().map(|p| p.or_else(|| w.current_monitor().ok().flatten())) {
        let (a, k) = (m.work_area().size, m.scale_factor()); x = x.min((a.width as f64 / k) as i32); y = y.min((a.height as f64 / k) as i32 - 40);   // 40: the title bar
    }
    if let Ok(g) = w.gtk_window() { g.resize(x.max(900), y.max(600)); }
}
pub fn keep(w: &Window) {
    let Ok(g) = w.gtk_window() else { return }; if g.is_maximized() || w.is_fullscreen().unwrap_or(false) { return; }
    if let Some(f) = file(w.app_handle()) { let (x, y) = g.size(); let _ = f.parent().map(fs::create_dir_all); let _ = fs::write(f, format!("{x}x{y}")); }
}

#[cfg(test)]
mod tests {
    #[test]
    fn sizes() { assert_eq!(super::read("1280x800\n"), Some((1280, 800))); for s in ["", "1280", "10x10", "-5x900", "axb", "99999x800"] { assert_eq!(super::read(s), None, "{s}"); } }
}
