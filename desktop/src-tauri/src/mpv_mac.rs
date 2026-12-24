//! macOS: libmpv draws into an OpenGL layer (`OrboFilmLayer`) of a view that lies under the page. docs/APP_SPEC.md 19.4.
use std::{ffi::{c_char, c_int, c_void}, ptr::null_mut, sync::{atomic::{AtomicIsize, AtomicUsize, Ordering::SeqCst}, Condvar, Mutex, MutexGuard, Once}};
use objc2::{class, msg_send, rc::Retained, runtime::{AnyClass, AnyObject, Bool, ClassBuilder, Sel}, sel};
use objc2_foundation::{NSRect, NSString};
use tauri::WebviewWindow;
use super::{Ctx, Library};

#[link(name = "OpenGL", kind = "framework")]
extern "C" {
    fn CGLChoosePixelFormat(attribs: *const c_int, out: *mut *mut c_void, n: *mut c_int) -> c_int;
    fn CGLCreateContext(pf: *mut c_void, share: *mut c_void, out: *mut *mut c_void) -> c_int;
    fn CGLRetainPixelFormat(pf: *mut c_void) -> *mut c_void;
    fn CGLRetainContext(c: *mut c_void) -> *mut c_void;
    fn CGLReleasePixelFormat(pf: *mut c_void);
    fn CGLReleaseContext(c: *mut c_void);
    fn CGLSetCurrentContext(c: *mut c_void) -> c_int;
    fn glGetIntegerv(what: u32, out: *mut c_int);
    fn glClearColor(r: f32, g: f32, b: f32, a: f32);
    fn glClear(what: u32);
    fn glFlush();
}
#[link(name = "QuartzCore", kind = "framework")] extern "C" {}
extern "C" { fn dlsym(lib: *mut c_void, name: *const c_char) -> *mut c_void; }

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

// One film at a time. The layer may be copied by Core Animation, so its state lives here and not in the object.
// Pictures are drawn on a thread of their own: a slow one (large film, weak graphics) must not hold up the main thread, which carries the page's messages.
// DRAW: held while libmpv draws or is let go. KEEP: held for the moment in which the layer is taken or given away. Neither is ever held during a Core Animation call.
static DRAW: Mutex<()> = Mutex::new(());
static KEEP: Mutex<()> = Mutex::new(());
static NEW: (Mutex<bool>, Condvar) = (Mutex::new(false), Condvar::new());
fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> { m.lock().unwrap_or_else(|e| e.into_inner()) }
static PF: AtomicUsize = AtomicUsize::new(0);
static GL: AtomicUsize = AtomicUsize::new(0);
static RC: AtomicUsize = AtomicUsize::new(0);
static API: AtomicUsize = AtomicUsize::new(0);
static LAYER: AtomicUsize = AtomicUsize::new(0);
static AWAKE: AtomicIsize = AtomicIsize::new(0);

fn api() -> Option<&'static Render> { unsafe { (API.load(SeqCst) as *const Render).as_ref() } }
unsafe extern "C" fn proc_address(_: *mut c_void, name: *const c_char) -> *mut c_void { dlsym(-2isize as *mut c_void, name) }   // RTLD_DEFAULT: OpenGL is linked
/// Called by libmpv from its own threads: a new picture is there.
unsafe extern "C" fn wake(_: *mut c_void) {
    *lock(&NEW.0) = true; NEW.1.notify_one();
}
fn drawer() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| { let _ = std::thread::Builder::new().name("orbo-film".into()).spawn(|| loop {
        { let mut n = lock(&NEW.0); while !*n { n = NEW.1.wait(n).unwrap_or_else(|e| e.into_inner()); } *n = false; }
        objc2::rc::autoreleasepool(|_| unsafe {
            let l = { let _k = lock(&KEEP); let l = LAYER.load(SeqCst) as *mut AnyObject; if l.is_null() { return; } let l: *mut AnyObject = msg_send![l, retain]; l };
            let _: () = msg_send![l, display]; let _: () = msg_send![class!(CATransaction), flush]; let _: () = msg_send![l, release];
        });
    }); });
}
unsafe extern "C-unwind" fn copy_pf(_: *mut AnyObject, _: Sel, _: u32) -> *mut c_void { CGLRetainPixelFormat(PF.load(SeqCst) as *mut c_void) }
unsafe extern "C-unwind" fn copy_gl(_: *mut AnyObject, _: Sel, _: *mut c_void) -> *mut c_void { CGLRetainContext(GL.load(SeqCst) as *mut c_void) }
unsafe extern "C-unwind" fn can_draw(_: *mut AnyObject, _: Sel, _: *mut c_void, _: *mut c_void, _: f64, _: *const c_void) -> Bool { Bool::YES }
unsafe extern "C-unwind" fn draw(_: *mut AnyObject, _: Sel, gl: *mut c_void, _: *mut c_void, _: f64, _: *const c_void) {
    let _d = lock(&DRAW); CGLSetCurrentContext(gl);
    let (mut fbo, mut v) = (0, [0; 4]); glGetIntegerv(0x8CA6, &mut fbo); glGetIntegerv(0x0BA2, v.as_mut_ptr());   // GL_DRAW_FRAMEBUFFER_BINDING, GL_VIEWPORT
    let rc = RC.load(SeqCst) as *mut c_void;
    match api() {
        Some(a) if !rc.is_null() => {
            (a.update)(rc);
            let (mut f, mut flip, mut wait) = (Fbo { fbo, w: v[2], h: v[3], format: 0 }, 1 as c_int, 0 as c_int);
            // MPV_RENDER_PARAM_OPENGL_FBO, FLIP_Y, BLOCK_FOR_TARGET_TIME (off: the main thread may wait for this one)
            let mut p = [Param { kind: 3, data: &mut f as *mut _ as *mut c_void }, Param { kind: 4, data: &mut flip as *mut _ as *mut c_void }, Param { kind: 12, data: &mut wait as *mut _ as *mut c_void }, Param { kind: 0, data: null_mut() }];
            (a.render)(rc, p.as_mut_ptr()); glFlush(); (a.swapped)(rc);
        }
        _ => { glClearColor(0.0, 0.0, 0.0, 1.0); glClear(0x4000); glFlush(); }
    }
}
fn layer_class() -> &'static AnyClass {
    static C: std::sync::OnceLock<&'static AnyClass> = std::sync::OnceLock::new();
    C.get_or_init(|| {
        let mut b = ClassBuilder::new(c"OrboFilmLayer", class!(CAOpenGLLayer)).expect("the layer class is made once");
        // SAFETY: the signatures of CAOpenGLLayer (a CVTimeStamp is only passed on as a pointer)
        unsafe {
            b.add_method(sel!(copyCGLPixelFormatForDisplayMask:), copy_pf as unsafe extern "C-unwind" fn(_, _, _) -> _);
            b.add_method(sel!(copyCGLContextForPixelFormat:), copy_gl as unsafe extern "C-unwind" fn(_, _, _) -> _);
            b.add_method(sel!(canDrawInCGLContext:pixelFormat:forLayerTime:displayTime:), can_draw as unsafe extern "C-unwind" fn(_, _, _, _, _, _) -> _);
            b.add_method(sel!(drawInCGLContext:pixelFormat:forLayerTime:displayTime:), draw as unsafe extern "C-unwind" fn(_, _, _, _, _, _));
        }
        b.register()
    })
}

/// kCGLPFAOpenGLProfile = 3.2 core, then: hardware and both graphics chips, any, and the old profile.
fn pixel_format() -> Option<*mut c_void> {
    for a in [&[99, 0x3200, 73, 96, 5, 0][..], &[99, 0x3200, 5, 0], &[99, 0x3200, 0], &[0]] {
        let (mut p, mut n) = (null_mut(), 0); if unsafe { CGLChoosePixelFormat(a.as_ptr(), &mut p, &mut n) } == 0 && !p.is_null() { return Some(p); }
    }
    None
}
/// Main thread: the view for the film, under the page.
pub fn open(w: &WebviewWindow) -> Result<isize, String> {
    let win = w.ns_window().map_err(|e| e.to_string())? as *mut AnyObject; let pf = pixel_format().ok_or("no OpenGL")?; let mut gl = null_mut();
    // SAFETY: plain AppKit calls on the main thread; the view and the layer are kept until close()
    unsafe {
        if CGLCreateContext(pf, null_mut(), &mut gl) != 0 || gl.is_null() { CGLReleasePixelFormat(pf); return Err("no OpenGL".into()); }
        PF.store(pf as usize, SeqCst); GL.store(gl as usize, SeqCst);
        let content: *mut AnyObject = msg_send![win, contentView]; let bounds: NSRect = msg_send![content, bounds]; let scale: f64 = msg_send![win, backingScaleFactor];
        let layer: *mut AnyObject = msg_send![layer_class(), alloc]; let layer: *mut AnyObject = msg_send![layer, init];
        let _: () = msg_send![layer, setAsynchronous: Bool::NO]; let _: () = msg_send![layer, setNeedsDisplayOnBoundsChange: Bool::YES]; let _: () = msg_send![layer, setContentsScale: scale]; let _: () = msg_send![layer, setOpaque: Bool::YES];
        let view: *mut AnyObject = msg_send![class!(NSView), alloc]; let view: *mut AnyObject = msg_send![view, initWithFrame: bounds];
        let _: () = msg_send![view, setAutoresizingMask: 18usize]; let _: () = msg_send![view, setLayer: layer]; let _: () = msg_send![view, setWantsLayer: Bool::YES];
        let _: () = msg_send![content, addSubview: view, positioned: -1isize, relativeTo: null_mut::<AnyObject>()];   // NSWindowBelow
        LAYER.store(layer as usize, SeqCst); drawer(); Ok(view as isize)
    }
}
/// Main thread, after mpv_initialize: connects libmpv with the layer.
pub fn attach(r: &'static Render, ctx: Ctx) -> Result<(), String> {
    let (mut rc, mut init) = (null_mut(), GlInit { get: proc_address, ctx: null_mut() });
    let mut p = [Param { kind: 1, data: c"opengl".as_ptr() as *mut c_void }, Param { kind: 2, data: &mut init as *mut _ as *mut c_void }, Param { kind: 0, data: null_mut() }];   // API_TYPE, OPENGL_INIT_PARAMS
    // SAFETY: the context is current while libmpv sets itself up
    unsafe {
        let _d = lock(&DRAW); CGLSetCurrentContext(GL.load(SeqCst) as *mut c_void); let e = (r.create)(&mut rc, ctx, p.as_mut_ptr()); if e < 0 { CGLSetCurrentContext(null_mut()); return Err(format!("picture output: {e}")); }
        API.store(r as *const _ as usize, SeqCst); RC.store(rc as usize, SeqCst); (r.on_update)(rc, Some(wake), null_mut()); CGLSetCurrentContext(null_mut());
    }
    Ok(())
}
/// Main thread, before mpv_terminate_destroy.
pub fn close(_: &WebviewWindow, host: isize) {
    awake(false);
    unsafe {
        let layer = { let _k = lock(&KEEP); LAYER.swap(0, SeqCst) as *mut AnyObject }; let view = host as *mut AnyObject; let _: () = msg_send![view, removeFromSuperview];
        let d = lock(&DRAW); let gl = GL.swap(0, SeqCst) as *mut c_void; let rc = RC.swap(0, SeqCst) as *mut c_void; CGLSetCurrentContext(gl);
        if let (Some(a), false) = (api(), rc.is_null()) { (a.on_update)(rc, None, null_mut()); (a.free)(rc); }
        CGLSetCurrentContext(null_mut()); drop(d); let _: () = msg_send![view, release]; let _: () = msg_send![layer, release]; CGLReleaseContext(gl); CGLReleasePixelFormat(PF.swap(0, SeqCst) as *mut c_void);
    }
}
/// Main thread: the window was resized or moved to a screen with another density.
pub fn resized(w: &WebviewWindow, _: isize) {
    let l = LAYER.load(SeqCst) as *mut AnyObject; if l.is_null() { return; }
    if let Ok(win) = w.ns_window() { unsafe { let s: f64 = msg_send![win as *mut AnyObject, backingScaleFactor]; let _: () = msg_send![l, setContentsScale: s]; let _: () = msg_send![l, setNeedsDisplay]; } }
}
/// The screen stays on while a film plays.
pub fn awake(on: bool) {
    unsafe {
        let info: *mut AnyObject = msg_send![class!(NSProcessInfo), processInfo];
        if on && AWAKE.load(SeqCst) == 0 {
            let why = NSString::from_str("Film"); let t: Option<Retained<AnyObject>> = msg_send![info, beginActivityWithOptions: 0x100_00FF_FFFFu64, reason: &*why];   // user initiated, display stays awake
            if let Some(t) = t { let old = AWAKE.swap(Retained::into_raw(t) as isize, SeqCst); end(info, old); }
        } else if !on { end(info, AWAKE.swap(0, SeqCst)); }
    }
}
unsafe fn end(info: *mut AnyObject, t: isize) { if let Some(t) = Retained::from_raw(t as *mut AnyObject) { let _: () = msg_send![info, endActivity: &*t]; } }
