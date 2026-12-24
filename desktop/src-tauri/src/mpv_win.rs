//! Windows: libmpv draws in a child window that lies under the page.
use std::ptr::null_mut;
use tauri::WebviewWindow;
use windows_sys::Win32::{Foundation::{HWND, RECT}, UI::WindowsAndMessaging::*};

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
pub fn open(w: &WebviewWindow) -> Result<isize, String> {
    let parent = w.hwnd().map_err(|e| e.to_string())?.0 as HWND; let class: Vec<u16> = "STATIC\0".encode_utf16().collect();
    let h = unsafe { CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_NOPARENTNOTIFY, class.as_ptr(), std::ptr::null(), WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN | WS_CLIPSIBLINGS | WS_DISABLED, 0, 0, 16, 16, parent, null_mut(), null_mut(), std::ptr::null()) };
    if h.is_null() { return Err("no window for the film".into()); }
    place(parent, h); see_through(parent, h, true); w.set_background_color(Some(tauri::window::Color(0, 0, 0, 0))).map_err(|e| e.to_string())?; Ok(h as isize)
}
pub fn resized(w: &WebviewWindow, host: isize) { if let Ok(h) = w.hwnd() { place(h.0 as HWND, host as HWND); } }
pub fn close(w: &WebviewWindow, host: isize) { if let Ok(p) = w.hwnd() { see_through(p.0 as HWND, host as HWND, false); } unsafe { DestroyWindow(host as HWND); } }
