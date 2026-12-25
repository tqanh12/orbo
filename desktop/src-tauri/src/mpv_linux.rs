//! Linux: libmpv draws into a GtkGLArea that lies under the page, both in one GtkOverlay; the same for X11 and Wayland. docs/APP_SPEC.md 19.4.
use std::{cell::{Cell, RefCell}, ffi::{c_char, c_int, c_void}, path::Path, ptr::null_mut, sync::atomic::{AtomicBool, Ordering::SeqCst}};
use gtk::{gdk, gio, glib, prelude::*};
use tauri::WebviewWindow;
use super::{Ctx, Library};

type Proc = unsafe extern "C" fn(*const c_char) -> *mut c_void;
#[repr(C)] struct Param { kind: c_int, data: *mut c_void }
#[repr(C)] struct GlInit { get: unsafe extern "C" fn(*mut c_void, *const c_char) -> *mut c_void, ctx: *mut c_void }
#[repr(C)] struct Fbo { fbo: c_int, w: c_int, h: c_int, format: c_int }
/// mpv/render.h
pub struct Render {
    create: unsafe extern "C" fn(*mut *mut c_void, Ctx, *mut Param) -> c_int,
    on_update: unsafe extern "C" fn(*mut c_void, Option<unsafe extern "C" fn(*mut c_void)>, *mut c_void),
    update: unsafe extern "C" fn(*mut c_void) -> u64,
    render: unsafe extern "C" fn(*mut c_void, *mut Param) -> c_int,
    swapped: unsafe extern "C" fn(*mut c_void),
    free: unsafe extern "C" fn(*mut c_void),
}
impl Render {
    pub fn load(lib: &Library) -> Result<Self, String> {
        macro_rules! f { ($n:literal) => { *lib.get($n).map_err(|e| e.to_string())? } }
        // SAFETY: the types are those of mpv/render.h
        unsafe { Ok(Render { create: f!(b"mpv_render_context_create\0"), on_update: f!(b"mpv_render_context_set_update_callback\0"), update: f!(b"mpv_render_context_update\0"), render: f!(b"mpv_render_context_render\0"), swapped: f!(b"mpv_render_context_report_swap\0"), free: f!(b"mpv_render_context_free\0") }) }
    }
}

/// In an AppImage: the system's own VA-API library first, because it has to match the system's graphics driver. Without one, the copy in the AppImage serves.
pub fn before_load() {
    if std::env::var_os("APPIMAGE").is_none() { return; }
    for l in ["libva.so.2", "libva-drm.so.2"] { for d in ["/usr/lib/x86_64-linux-gnu", "/usr/lib64", "/usr/lib"] {
        let p = Path::new(d).join(l); if !p.is_file() { continue; }
        // SAFETY: a system library that is kept for good
        if let Ok(x) = unsafe { Library::new(&p) } { std::mem::forget(x); break; }
    } }
}

struct Film { area: gtk::GLArea, api: Option<&'static Render>, rc: *mut c_void }
// everything here belongs to the main thread
thread_local! {
    static FILM: RefCell<Option<Film>> = const { RefCell::new(None) };
    static OVERLAY: RefCell<Option<gtk::Overlay>> = const { RefCell::new(None) };
    static AWAKE: Cell<u32> = const { Cell::new(0) };
}
static ASKED: AtomicBool = AtomicBool::new(false);
static WANT_AWAKE: AtomicBool = AtomicBool::new(false);

/// Called by libmpv from its own threads: a new picture may be there.
/// The next picture waits for the page's messages: a computer that draws slower than the film runs would otherwise only draw, and not even hear "close".
unsafe extern "C" fn wake(_: *mut c_void) {
    if !ASKED.swap(true, SeqCst) { glib::idle_add_full(glib::Priority::LOW, || { ASKED.store(false, SeqCst); FILM.with_borrow(|f| if let Some(Film { area, api: Some(a), rc }) = f { if unsafe { (a.update)(*rc) } & 1 != 0 { area.queue_render(); } }); glib::ControlFlow::Break }); }
}
fn symbol(lib: &str, name: &[u8]) -> Option<Proc> {
    // SAFETY: the two functions asked for have this type; the library stays loaded
    unsafe { let l = Library::new(lib).ok()?; let f = *l.get::<Proc>(name).ok()?; std::mem::forget(l); Some(f) }
}
/// GTK 3 uses EGL on Wayland and GLX on X11.
fn finder() -> Option<Proc> {
    let egl = symbol("libEGL.so.1", b"eglGetProcAddress\0"); if gdk::Display::default().is_some_and(|d| d.type_().name() == "GdkWaylandDisplay") { return egl; }
    symbol("libGLX.so.0", b"glXGetProcAddressARB\0").or_else(|| symbol("libGL.so.1", b"glXGetProcAddressARB\0")).or(egl)
}
unsafe extern "C" fn proc_address(f: *mut c_void, name: *const c_char) -> *mut c_void { std::mem::transmute::<*mut c_void, Proc>(f)(name) }
/// At start: the page moves into an overlay, so that a film can be put under it later.
pub fn prepare(w: &WebviewWindow) {
    let _ = w.with_webview(|v| {
        let page = v.inner(); let Some(vbox) = page.parent().and_then(|p| p.downcast::<gtk::Box>().ok()) else { return }; let o = gtk::Overlay::new(); vbox.remove(&page); o.add_overlay(&page); vbox.pack_start(&o, true, true, 0); o.show_all(); page.grab_focus(); OVERLAY.set(Some(o));
    });
}

/// Main thread: the area for the film, under the page.
pub fn open(w: &WebviewWindow) -> Result<isize, String> {
    let o = OVERLAY.with_borrow(|o| o.clone()).ok_or("no place for the film")?;
    let area = gtk::GLArea::new(); area.set_auto_render(false); area.set_has_alpha(false); area.set_can_focus(false); area.set_hexpand(true); area.set_vexpand(true);
    area.connect_render(|a, _| { draw(a); glib::Propagation::Stop });
    area.connect_resize(|a, _, _| a.queue_render());
    o.add(&area); area.show(); area.realize(); area.make_current();
    if let Some(e) = area.error() { o.remove(&area); return Err(format!("no OpenGL: {e}")); }
    let id = area.as_ptr() as isize; FILM.set(Some(Film { area, api: None, rc: null_mut() }));
    w.set_background_color(Some(tauri::window::Color(0, 0, 0, 0))).map_err(|e| e.to_string())?; Ok(id)
}
fn draw(a: &gtk::GLArea) {
    FILM.with_borrow(|f| {
        let Some(f) = f else { return }; if f.area != *a { return; } let Some(api) = f.api else { return };
        a.attach_buffers(); let mut fbo: c_int = 0;
        thread_local! { static GET: Cell<Option<unsafe extern "C" fn(u32, *mut c_int)>> = const { Cell::new(None) }; }
        // SAFETY: the area's context is current while GTK asks for a picture
        unsafe {
            if GET.get().is_none() { GET.set(finder().map(|p| p(c"glGetIntegerv".as_ptr())).filter(|p| !p.is_null()).map(|p| std::mem::transmute::<*mut c_void, unsafe extern "C" fn(u32, *mut c_int)>(p))); }
            if let Some(g) = GET.get() { g(0x8CA6, &mut fbo); }   // GL_DRAW_FRAMEBUFFER_BINDING
            let k = a.scale_factor(); let (mut to, mut flip, mut wait) = (Fbo { fbo, w: a.allocated_width() * k, h: a.allocated_height() * k, format: 0 }, 1 as c_int, 0 as c_int);
            // MPV_RENDER_PARAM_OPENGL_FBO, FLIP_Y, BLOCK_FOR_TARGET_TIME (off: this is the thread that carries the page's messages)
            let mut p = [Param { kind: 3, data: &mut to as *mut _ as *mut c_void }, Param { kind: 4, data: &mut flip as *mut _ as *mut c_void }, Param { kind: 12, data: &mut wait as *mut _ as *mut c_void }, Param { kind: 0, data: null_mut() }];
            (api.render)(f.rc, p.as_mut_ptr()); (api.swapped)(f.rc);
        }
    });
}
/// Main thread, after mpv_initialize: connects libmpv with the area.
pub fn attach(r: &'static Render, ctx: Ctx) -> Result<(), String> {
    FILM.with_borrow_mut(|f| {
        let f = f.as_mut().ok_or("the film was closed")?; f.area.make_current(); let get = finder().ok_or("no OpenGL")?;
        let (mut rc, mut init) = (null_mut(), GlInit { get: proc_address, ctx: get as *mut c_void }); 
        // API_TYPE, OPENGL_INIT_PARAMS
        let mut p = [Param { kind: 1, data: c"opengl".as_ptr() as *mut c_void }, Param { kind: 2, data: &mut init as *mut _ as *mut c_void }, Param { kind: 0, data: null_mut() }];
        // SAFETY: the context is current while libmpv sets itself up
        let e = unsafe { (r.create)(&mut rc, ctx, p.as_mut_ptr()) }; if e < 0 { return Err(format!("picture output: {e}")); }
        f.api = Some(r); f.rc = rc; unsafe { (r.on_update)(rc, Some(wake), null_mut()) }; Ok(())
    })
}
/// Main thread, before mpv_terminate_destroy.
pub fn close(w: &WebviewWindow, host: isize) {
    awake(false);
    let Some(f) = FILM.with_borrow_mut(|f| if f.as_ref().is_some_and(|f| f.area.as_ptr() as isize == host) { f.take() } else { None }) else { return };
    f.area.make_current(); if let (Some(a), false) = (f.api, f.rc.is_null()) { unsafe { (a.on_update)(f.rc, None, null_mut()); (a.free)(f.rc); } }
    let _ = w.set_background_color(Some(tauri::window::Color(0, 0, 0, 255)));
    if let Some(p) = f.area.parent().and_then(|p| p.downcast::<gtk::Container>().ok()) { p.remove(&f.area); }
}
/// GTK gives the area its new size by itself.
pub fn resized(_: &WebviewWindow, _: isize) {}

/// The screen stays on while a film plays. Any thread.
pub fn awake(on: bool) {
    if WANT_AWAKE.swap(on, SeqCst) == on { return; }
    glib::idle_add_once(|| {
        const N: &str = "org.freedesktop.ScreenSaver"; let on = WANT_AWAKE.load(SeqCst); let have = AWAKE.get(); if on == (have != 0) { return; }
        let ask = |bus: &gio::DBusConnection, m: &str, a: &glib::Variant| bus.call_sync(Some(N), "/org/freedesktop/ScreenSaver", N, m, Some(a), None, gio::DBusCallFlags::NONE, 1000, gio::Cancellable::NONE);
        let Ok(bus) = gio::bus_get_sync(gio::BusType::Session, gio::Cancellable::NONE) else { return };
        if on { if let Ok(r) = ask(&bus, "Inhibit", &("Orbo", "Film").to_variant()) { AWAKE.set(r.try_child_get::<u32>(0).ok().flatten().unwrap_or(0)); } } else { let _ = ask(&bus, "UnInhibit", &(have,).to_variant()); AWAKE.set(0); }
    });
}
/// Programs of the system must not be given the libraries an AppImage brings along.
pub fn clean(c: &mut std::process::Command) {
    let Some(dir) = std::env::var("APPDIR").ok().filter(|_| std::env::var_os("APPIMAGE").is_some()) else { return };
    for (k, v) in std::env::vars() {
        if !v.contains(&dir) { continue; } let left: Vec<&str> = v.split(':').filter(|p| !p.is_empty() && !p.contains(&dir)).collect();
        if left.is_empty() { c.env_remove(k); } else { c.env(k, left.join(":")); }
    }
    for k in ["GDK_BACKEND", "GTK_THEME", "GIO_EXTRA_MODULES", "APPDIR", "APPIMAGE", "ARGV0"] { c.env_remove(k); }
}
