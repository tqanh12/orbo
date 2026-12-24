//! macOS: Search, Continue watching and Downloads in the menu of the Dock icon (jumplist.rs on Windows).
use std::{mem::transmute, sync::{Mutex, Once, OnceLock}};
use objc2::{class, ffi::class_addMethod, msg_send, runtime::{AnyClass, AnyObject, Imp, Sel}, sel};
use objc2_foundation::NSString;
use tauri::AppHandle;

static ITEMS: Mutex<Vec<(String, String)>> = Mutex::new(vec![]);
static APP: OnceLock<AppHandle> = OnceLock::new();
fn items() -> Vec<(String, String)> { ITEMS.lock().unwrap_or_else(|e| e.into_inner()).clone() }

/// AppKit asks for the menu each time it is opened.
unsafe extern "C-unwind" fn menu(me: *mut AnyObject, _: Sel, _: *mut AnyObject) -> *mut AnyObject {
    let m: *mut AnyObject = msg_send![class!(NSMenu), alloc]; let m: *mut AnyObject = msg_send![m, init];
    for (n, (name, _)) in items().iter().enumerate() {
        let (title, none) = (NSString::from_str(name), NSString::from_str(""));
        let i: *mut AnyObject = msg_send![class!(NSMenuItem), alloc]; let i: *mut AnyObject = msg_send![i, initWithTitle: &*title, action: sel!(orboShortcut:), keyEquivalent: &*none];
        let _: () = msg_send![i, setTarget: me]; let _: () = msg_send![i, setTag: n as isize]; let _: () = msg_send![m, addItem: i]; let _: () = msg_send![i, release];
    }
    msg_send![m, autorelease]
}
unsafe extern "C-unwind" fn clicked(_: *mut AnyObject, _: Sel, item: *mut AnyObject) {
    let n: isize = msg_send![item, tag]; if let (Some(app), Some((_, link))) = (APP.get(), items().into_iter().nth(n.max(0) as usize)) { crate::open_in_page(app, link); }
}

/// (name, link) of each entry.
pub fn set(app: &AppHandle, list: Vec<(String, String)>) -> Result<(), String> {
    *ITEMS.lock().unwrap_or_else(|e| e.into_inner()) = list.into_iter().filter(|i| i.1.starts_with("orbo://open/")).collect(); let _ = APP.set(app.clone());
    static ONCE: Once = Once::new();
    app.run_on_main_thread(|| ONCE.call_once(|| {
        // SAFETY: main thread; two methods the app's delegate does not have, with the signatures AppKit expects
        unsafe {
            let ns: *mut AnyObject = msg_send![class!(NSApplication), sharedApplication]; let d: *mut AnyObject = msg_send![ns, delegate]; let Some(me) = d.as_ref() else { return };
            let c = me.class() as *const AnyClass as *mut AnyClass;
            class_addMethod(c, sel!(orboShortcut:), transmute::<unsafe extern "C-unwind" fn(*mut AnyObject, Sel, *mut AnyObject), Imp>(clicked), c"v@:@".as_ptr());
            class_addMethod(c, sel!(applicationDockMenu:), transmute::<unsafe extern "C-unwind" fn(*mut AnyObject, Sel, *mut AnyObject) -> *mut AnyObject, Imp>(menu), c"@@:@".as_ptr());
        }
    })).map_err(|e| e.to_string())
}
