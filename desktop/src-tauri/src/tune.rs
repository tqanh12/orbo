//! Debrid speed test and parallel download (iOS: DebridTune.swift; docs/APP_SPEC.md 6.14). Large films come faster over several range requests than over the one connection mpv opens.
//! The test finds the best (connections x piece) on the user's own link; when clearly faster, debrid links play through a server on this computer that fetches the pieces side by side and hands them to mpv in order.
use std::{collections::HashMap, io::{BufRead, BufReader, Read, Write}, net::{TcpListener, TcpStream}, sync::{atomic::{AtomicBool, AtomicU64, Ordering::Relaxed}, mpsc::{channel, Receiver, RecvTimeoutError, Sender}, Arc, Mutex, OnceLock}, time::{Duration, Instant}};
use tauri::{AppHandle, Emitter, Manager, State};

type Headers = HashMap<String, String>;
#[derive(Clone, Copy, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Tuned { conns: usize, chunk_mb: u64, mbps: f64, base: f64 }
#[derive(Clone, Copy, serde::Serialize, serde::Deserialize)]
pub struct Saved { on: bool, best: Option<Tuned> }
impl Default for Saved { fn default() -> Self { Saved { on: true, best: None } } }
impl Saved { fn active(&self) -> Option<Tuned> { self.best.filter(|t| self.on && t.conns > 1 && t.base > 0.0 && t.mbps / t.base >= 1.25) } }
#[derive(Default)]
pub struct Tune { last: Mutex<Option<(String, Headers, Instant)>>, busy: AtomicBool }

const MAX_MB: u64 = 96;   // connections x piece held in memory
fn file(app: &AppHandle) -> Option<std::path::PathBuf> { app.path().app_data_dir().ok().map(|d| d.join("tune.json")) }
fn saved(app: &AppHandle) -> Saved { file(app).and_then(|f| std::fs::read(f).ok()).and_then(|t| serde_json::from_slice(&t).ok()).unwrap_or_default() }
fn save(app: &AppHandle, s: Saved) { if let Some(f) = file(app) { let _ = f.parent().map(std::fs::create_dir_all); let _ = std::fs::write(f, serde_json::to_vec(&s).unwrap_or_default()); } }

fn agent() -> &'static ureq::Agent { static A: OnceLock<ureq::Agent> = OnceLock::new(); A.get_or_init(|| ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(10)).timeout_read(Duration::from_secs(30)).max_idle_connections_per_host(16).build()) }
fn ask(url: &str, h: &Headers, a: u64, b: u64) -> Option<ureq::Response> {
    ask_for(url, h, &format!("bytes={a}-{b}"))
}
fn ask_for(url: &str, h: &Headers, range: &str) -> Option<ureq::Response> {
    let mut r = agent().get(url); for (k, v) in h { if crate::players::header_ok(k, v) { r = r.set(k, v); } } r.set("range", range).call().ok().filter(|r| r.status() == 206)
}
/// Bytes a..=b, exactly that many; tried three times. `count` grows as they arrive.
fn fetch(url: &str, h: &Headers, a: u64, b: u64, stop: &AtomicBool, count: Option<&AtomicU64>) -> Option<Vec<u8>> {
    let want = (b - a + 1) as usize;
    for _ in 0..3 {
        if stop.load(Relaxed) { return None; } let Some(r) = ask(url, h, a, b) else { continue }; let (mut from, mut v, mut buf) = (r.into_reader(), Vec::with_capacity(want), [0u8; 65536]);
        loop { if stop.load(Relaxed) { return None; } match from.read(&mut buf) { Ok(0) | Err(_) => break, Ok(n) => { v.extend(&buf[..n]); if let Some(c) = count { c.fetch_add(n as u64, Relaxed); } if v.len() > want { break; } } } }
        if v.len() == want { return Some(v); }
    }
    None
}
/// The same bytes handed on as they arrive; a broken answer goes on where it stopped. None in the channel = the piece is complete.
fn flow(url: &str, h: &Headers, mut a: u64, b: u64, stop: &AtomicBool, to: &Sender<Option<Vec<u8>>>) {
    for _ in 0..3 {
        if stop.load(Relaxed) { return; } let Some(r) = ask(url, h, a, b) else { continue }; let (mut from, mut buf) = (r.into_reader().take(b - a + 1), [0u8; 65536]);
        loop { if stop.load(Relaxed) { return; } match from.read(&mut buf) { Ok(0) | Err(_) => break, Ok(n) => { a += n as u64; if to.send(Some(buf[..n].to_vec())).is_err() { return; } } } }
        if a > b { let _ = to.send(None); return; }
    }
}
/// Size and type, when the server lets one ask for a part.
fn probe(url: &str, h: &Headers) -> Option<(u64, String)> { about(&ask(url, h, 0, 0)?) }
fn about(r: &ureq::Response) -> Option<(u64, String)> { let n = r.header("content-range")?.rsplit('/').next()?.parse().ok().filter(|n| *n > 0)?; Some((n, r.header("content-type").unwrap_or("application/octet-stream").to_string())) }

fn benchmark(url: &str, h: &Headers, min: u64, secs: f64, say: impl Fn(String)) -> Option<Tuned> {
    let (total, _) = probe(url, h)?; if total <= min { return None; } let mut at = total / 5;   // every try reads bytes nobody has asked for yet
    let mut measure = |conns: usize, mb: u64| {
        let (chunk, base, sum, stop, t0) = (mb << 20, at, AtomicU64::new(0), AtomicBool::new(false), Instant::now()); at = (at + conns as u64 * chunk * 16) % (total * 4 / 5).max(1);
        std::thread::scope(|s| { for c in 0..conns as u64 { let (sum, stop) = (&sum, &stop); s.spawn(move || { let mut off = base + c * chunk * 16; while !stop.load(Relaxed) { if off + chunk >= total { off %= total.saturating_sub(chunk).max(1); } if fetch(url, h, off, off + chunk - 1, stop, Some(sum)).is_none() { break; } off += chunk; } }); }
            std::thread::sleep(Duration::from_secs_f64(secs)); stop.store(true, Relaxed); });
        sum.load(Relaxed) as f64 / 1_048_576.0 / t0.elapsed().as_secs_f64().max(0.5)
    };
    let (mut best, mut base) = ((1usize, 8u64, 0.0f64), 0.0);
    for c in [1, 2, 4, 8] { say(format!("{c} × 8 MB…")); let v = measure(c, 8); if c == 1 { base = v; } if v > best.2 { best = (c, 8, v); } }
    let c = best.0; for mb in [2, 32] { if c as u64 * mb > MAX_MB { continue; } say(format!("{c} × {mb} MB…")); let v = measure(c, mb); if v > best.2 { best = (c, mb, v); } }
    (best.2 > 0.0).then_some(Tuned { conns: best.0, chunk_mb: best.1, mbps: best.2, base })
}

// ---- the server on this computer
#[derive(Clone)]
struct Target { url: String, headers: Headers, /** 0 = not asked yet */ total: u64, kind: String, conns: usize, chunk: u64, /** pieces are handed on as they arrive */ flow: bool, /** how much of its start to ask for with the first question */ first: u64, /** that start, as far as it is here */ head: Arc<Head>, /** its end, asked for together with the start: players look there next, for the index */ tail: Arc<Mutex<Tail>> }
/// `size` bytes are coming; `true` = no more will.
#[derive(Default)]
struct Head { size: u64, data: Mutex<(Vec<u8>, bool)> }
impl Head {
    /// What is here from `at` on: None = never here, empty = still coming.
    fn from(&self, at: u64) -> Option<Vec<u8>> { if at >= self.size { return None; } let d = self.data.lock().unwrap_or_else(|e| e.into_inner()); match d.0.get(at as usize..) { Some(x) if !x.is_empty() => Some(x[..x.len().min(1 << 20)].to_vec()), _ if d.1 => None, _ => Some(vec![]) } }
    fn clear(&self) { *self.data.lock().unwrap_or_else(|e| e.into_inner()) = (vec![], true); }
}
#[derive(Clone, Default)]
enum Tail { #[default] None, Coming, Here(u64, Arc<Vec<u8>>) }
type Targets = Mutex<Vec<(String, Target)>>;
fn server() -> Option<(u16, &'static Targets)> {
    static S: OnceLock<Option<u16>> = OnceLock::new(); static T: Targets = Mutex::new(vec![]);
    let port = (*S.get_or_init(|| { let l = TcpListener::bind("127.0.0.1:0").ok()?; let p = l.local_addr().ok()?.port(); std::thread::spawn(move || { for c in l.incoming().flatten() { std::thread::spawn(move || { let _ = serve(c, &T); }); } }); Some(p) }))?; Some((port, &T))
}
const TAIL: u64 = 1 << 20;
/// For `mpv.rs`, when a film does not start over mpv's own connections: the same server, two pieces at a time. A connection to the film's host is then always read to its end.
/// Some programs that sit between this computer and the net (VPN, ad blocker) answer nothing new while an earlier connection waits unread, and mpv leaves one waiting at every jump.
/// `wait` = ask the film's host now and answer None when it cannot work; otherwise that happens once the player asks, which is sent on to the host itself when it cannot work.
/// `start` = the film begins at its beginning, so more of that is wanted at once.
pub fn relay(url: &str, h: &Headers, wait: bool, start: bool) -> Option<String> {
    let path = url.split(['?', '#']).next()?.to_ascii_lowercase(); if !url.starts_with("http") || path.ends_with(".m3u8") || path.ends_with(".mpd") { return None; }
    let first = if start { 8 << 20 } else { 3 << 19 }; if wait { let (total, kind, head) = begin(url, h, first)?; return serve_as(url, h, total, kind, 2, 8 << 20, true, first, head); }
    serve_as(url, h, 0, String::new(), 2, 8 << 20, true, first, Default::default())
}
/// Size, type and first bytes; None = a playlist, or no parts to be had.
fn begin(url: &str, h: &Headers, first: u64) -> Option<(u64, String, Arc<Head>)> {
    let r = ask(url, h, 0, first - 1)?; let (total, kind) = about(&r)?; if kind.to_ascii_lowercase().contains("mpegurl") { return None; }
    let head = Arc::new(Head { size: first.min(total), ..Default::default() }); let (mut from, to) = (r.into_reader().take(first.min(total)), head.clone());
    std::thread::spawn(move || { let mut buf = [0u8; 65536]; loop { let n = from.read(&mut buf).unwrap_or(0); let mut d = to.data.lock().unwrap_or_else(|e| e.into_inner()); if n == 0 || d.1 { d.1 = true; return; } d.0.extend(&buf[..n]); } });
    Some((total, kind, head))
}
fn wrap(url: &str, h: &Headers, t: Tuned) -> Option<String> { let (total, kind) = probe(url, h)?; serve_as(url, h, total, kind, t.conns, t.chunk_mb << 20, false, 0, Default::default()) }
fn serve_as(url: &str, h: &Headers, total: u64, kind: String, conns: usize, chunk: u64, flow: bool, first: u64, head: Arc<Head>) -> Option<String> {
    let (port, all) = server()?; let mut k = [0u8; 16]; #[allow(deprecated)] rustls::crypto::ring::default_provider().secure_random.fill(&mut k).ok()?; let token: String = k.iter().map(|b| format!("{b:02x}")).collect();
    let mut l = all.lock().unwrap_or_else(|e| e.into_inner()); if l.len() > 7 { l.remove(0); } for (_, t) in l.iter() { t.head.clear(); } l.push((token.clone(), Target { url: url.into(), headers: h.clone(), total, kind, conns, chunk, flow, first, head, tail: Default::default() })); Some(format!("http://127.0.0.1:{port}/t/{token}"))
}
/// "bytes=a-b", "a-", "-n" within `total`: (first, last), None = not satisfiable.
fn range(r: &str, total: u64) -> Option<(u64, u64)> {
    let (a, b) = r.trim().strip_prefix("bytes=")?.split_once('-')?; let (a, b) = (a.trim(), b.trim());
    let (a, b) = if a.is_empty() { (total.saturating_sub(b.parse().ok()?), total - 1) } else { (a.parse().ok()?, if b.is_empty() { total - 1 } else { b.parse::<u64>().ok()?.min(total - 1) }) }; (a <= b && a < total).then_some((a, b))
}
fn serve(mut c: TcpStream, all: &Targets) -> std::io::Result<()> {
    c.set_read_timeout(Some(Duration::from_secs(10)))?; let mut r = BufReader::new(c.try_clone()?).take(16384); let (mut first, mut want) = (String::new(), None); r.read_line(&mut first)?;
    loop { let mut l = String::new(); if r.read_line(&mut l)? == 0 || l.trim().is_empty() { break; } if let Some((k, v)) = l.split_once(':') { if k.eq_ignore_ascii_case("range") { want = Some(v.trim().to_string()); } } }
    let mut w = first.split(' '); let (method, path) = (w.next().unwrap_or(""), w.next().unwrap_or("")); let t = all.lock().unwrap_or_else(|e| e.into_inner()).iter().find(|(k, _)| path.strip_prefix("/t/") == Some(k)).map(|(_, t)| t.clone());
    let Some(mut t) = t else { return write!(c, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") };
    if t.total == 0 {
        end(&t);
        let Some((total, kind, head)) = begin(&t.url, &t.headers, t.first) else { return write!(c, "HTTP/1.1 302 Found\r\nLocation: {}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", t.url.replace(['\r', '\n'], "")) };
        t = Target { total, kind, head, ..t }; if let Some(x) = all.lock().unwrap_or_else(|e| e.into_inner()).iter_mut().find(|(k, _)| path.strip_prefix("/t/") == Some(k)) { x.1 = t.clone(); }
    }
    let (a, b) = match &want { None => (0, t.total - 1), Some(x) => match range(x, t.total) { Some(x) => x, None => return write!(c, "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", t.total) } };
    write!(c, "HTTP/1.1 {}\r\nContent-Type: {}\r\nAccept-Ranges: bytes\r\nContent-Length: {}\r\n{}Connection: close\r\n\r\n", if want.is_some() { "206 Partial Content" } else { "200 OK" }, t.kind, b - a + 1, if want.is_some() { format!("Content-Range: bytes {a}-{b}/{}\r\n", t.total) } else { String::new() })?;
    if method.eq_ignore_ascii_case("HEAD") { return Ok(()); }
    let stop = Arc::new(AtomicBool::new(false)); struct End(Arc<AtomicBool>); impl Drop for End { fn drop(&mut self) { self.0.store(true, Relaxed); } } let _end = End(stop.clone());   // mpv went elsewhere: the pieces under way are dropped
    if let Some(d) = in_tail(&t, a, &c) { return c.write_all(&d[..(b - a + 1) as usize]); }
    // the start that is on its way already; the pieces after it are asked for meanwhile, or, when the player only looks at the start before it jumps, once it stays
    let (mut at, mut next) = if t.head.from(a).is_some() { (a, t.head.size.min(b + 1)) } else { (u64::MAX, a) }; let mut look = at < t.head.size && t.first < t.chunk;
    let t = Arc::new(t); let mut window: std::collections::VecDeque<Receiver<Option<Vec<u8>>>> = Default::default();
    loop {
        while next <= b && window.len() < t.conns && !look {
            let (lo, hi) = (next, (next + t.chunk - 1).min(b)); let (tx, rx) = channel(); let (t, stop) = (t.clone(), stop.clone()); window.push_back(rx); next = hi + 1;
            std::thread::spawn(move || { if t.flow { flow(&t.url, &t.headers, lo, hi, &stop, &tx); } else if let Some(d) = fetch(&t.url, &t.headers, lo, hi, &stop, None) { let _ = tx.send(Some(d)); let _ = tx.send(None); } });
        }
        while at < t.head.size.min(b + 1) { match t.head.from(at) {
            Some(d) if d.is_empty() => { if gone(&c) { return Ok(()); } std::thread::sleep(Duration::from_millis(10)); }
            Some(d) => { let n = d.len().min((b + 1 - at) as usize); c.write_all(&d[..n])?; at += n as u64; } None => return Ok(()),   // it broke off: the player asks again from there
        } }
        if look { look = false; for _ in 0..30 { if gone(&c) { return Ok(()); } std::thread::sleep(Duration::from_millis(10)); } if next <= b { continue; } }
        let Some(rx) = window.pop_front() else { return Ok(()) };
        loop { match rx.recv_timeout(Duration::from_millis(100)) { Ok(Some(d)) => c.write_all(&d)?, Ok(None) => break, Err(RecvTimeoutError::Timeout) => if gone(&c) { return Ok(()); }, Err(_) => return Ok(()) } }
    }
}
/// Fetches the film's last part at the side.
fn end(t: &Target) {
    { let mut s = t.tail.lock().unwrap_or_else(|e| e.into_inner()); if !matches!(*s, Tail::None) { return; } *s = Tail::Coming; } let t = t.clone();
    std::thread::spawn(move || {
        let get = || { let r = ask_for(&t.url, &t.headers, &format!("bytes=-{TAIL}"))?; let (a, rest) = r.header("content-range")?.trim().strip_prefix("bytes ")?.split_once('-')?; let (b, n) = rest.split_once('/')?; let (a, b, n): (u64, u64, u64) = (a.parse().ok()?, b.parse().ok()?, n.parse().ok()?);
            if b + 1 != n || a > b || b - a >= TAIL { return None; } let mut d = vec![]; r.into_reader().take(TAIL).read_to_end(&mut d).ok()?; (d.len() as u64 == n - a).then_some(Tail::Here(a, Arc::new(d))) };
        let got = get().unwrap_or(Tail::None); *t.tail.lock().unwrap_or_else(|e| e.into_inner()) = got;
    });
}
/// The bytes from `a` to the film's end, when that part is here or on its way.
fn in_tail(t: &Target, a: u64, c: &TcpStream) -> Option<Vec<u8>> {
    if a < t.head.size || t.total - a > TAIL { return None; }
    for _ in 0..500 { match &*t.tail.lock().unwrap_or_else(|e| e.into_inner()) { Tail::None => return None, Tail::Here(from, d) => return (*from + d.len() as u64 == t.total && a >= *from).then(|| d[(a - from) as usize..].to_vec()), Tail::Coming => {} } if gone(c) { return None; } std::thread::sleep(Duration::from_millis(20)); }
    None
}
/// Whether the player closed this connection: noticed while waiting for the net, so that the piece under way does not hold up the one it wants now.
fn gone(c: &TcpStream) -> bool { let _ = c.set_nonblocking(true); let r = c.peek(&mut [0u8; 1]); let _ = c.set_nonblocking(false); match r { Ok(n) => n == 0, Err(e) => e.kind() != std::io::ErrorKind::WouldBlock } }

/// Called for every debrid link that is about to play: remembers it for the test; answers the address mpv should open.
pub fn debrid(app: &AppHandle, url: &str, h: &Headers) -> Option<String> {
    *app.state::<Tune>().last.lock().unwrap_or_else(|e| e.into_inner()) = Some((url.into(), h.clone(), Instant::now())); wrap(url, h, saved(app).active()?)
}
#[tauri::command]
pub fn tune_get(app: AppHandle) -> Saved { saved(&app) }
#[tauri::command]
pub fn tune_on(app: AppHandle, on: bool) { save(&app, Saved { on, ..saved(&app) }); }
/// Errors: "none" = no debrid film played in the last 3 hours, "no" = this link does not allow it.
#[tauri::command(async)]
pub fn tune_run(app: AppHandle, st: State<Tune>) -> Result<Saved, String> {
    let (url, h, at) = st.last.lock().unwrap_or_else(|e| e.into_inner()).clone().ok_or("none")?; if at.elapsed() > Duration::from_secs(3 * 3600) { return Err("none".into()); }
    if st.busy.swap(true, Relaxed) { return Err("busy".into()); } let test = crate::cast::testing(); let r = benchmark(&url, &h, if test { 0 } else { 512 << 20 }, if test { 0.4 } else { 4.0 }, |s| { let _ = app.emit_to("main", "tune", s); }); st.busy.store(false, Relaxed);
    let s = Saved { best: Some(r.ok_or("no")?), ..saved(&app) }; save(&app, s); Ok(s)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn ranges() { assert_eq!(range("bytes=0-", 10), Some((0, 9))); assert_eq!(range("bytes=2-4", 10), Some((2, 4))); assert_eq!(range("bytes=-3", 10), Some((7, 9))); assert_eq!(range("bytes=5-99", 10), Some((5, 9))); assert_eq!(range("bytes=10-", 10), None); assert_eq!(range("x", 10), None); }
    #[test] fn only_when_worth_it() { let t = |mbps, conns| Saved { on: true, best: Some(Tuned { conns, chunk_mb: 8, mbps, base: 10.0 }) }; assert!(t(13.0, 4).active().is_some()); assert!(t(12.0, 4).active().is_none()); assert!(t(20.0, 1).active().is_none()); assert!(Saved { on: false, ..t(30.0, 4) }.active().is_none()); }
    /// A film of 3 MB from a small server, through the parallel one: every byte in its place, also from the middle.
    #[test] fn pieces_come_in_order() {
        let film: Arc<Vec<u8>> = Arc::new((0..3_000_000u32).map(|i| (i.wrapping_mul(2_654_435_761) >> 13) as u8).collect()); let l = TcpListener::bind("127.0.0.1:0").unwrap(); let at = l.local_addr().unwrap(); let f = film.clone();
        std::thread::spawn(move || for c in l.incoming().flatten() { let f = f.clone(); std::thread::spawn(move || { let mut c = c; let mut r = BufReader::new(c.try_clone().unwrap()); loop { let mut want = None; loop { let mut s = String::new(); if r.read_line(&mut s).unwrap_or(0) == 0 { return; } if s.trim().is_empty() { break; } if let Some(v) = s.to_lowercase().strip_prefix("range:") { want = range(v, f.len() as u64); } }
            let (a, b) = want.unwrap(); if a % 3 == 0 { std::thread::sleep(Duration::from_millis(20)); } if write!(c, "HTTP/1.1 206 Partial Content\r\nContent-Length: {}\r\nContent-Range: bytes {a}-{b}/{}\r\n\r\n", b - a + 1, f.len()).and_then(|_| c.write_all(&f[a as usize..=b as usize])).is_err() { return; } } }); });
        let u = wrap(&format!("http://{at}/film.mkv"), &Headers::new(), Tuned { conns: 4, chunk_mb: 0, mbps: 9.0, base: 1.0 }); let u = u.unwrap(); { let (_, all) = server().unwrap(); for (_, t) in all.lock().unwrap().iter_mut() { t.chunk = 100_000; } }
        let get = |r: &str| { let mut v = vec![]; agent().get(&u).set("range", r).call().unwrap().into_reader().read_to_end(&mut v).unwrap(); v }; assert!(get("bytes=0-") == *film); assert!(get("bytes=1234567-2345678") == film[1234567..=2345678]); assert!(get("bytes=-10") == film[film.len() - 10..]);
        for (wait, start) in [(true, true), (true, false), (false, true), (false, false)] {
            let u = relay(&format!("http://{at}/film.mkv"), &Headers::new(), wait, start).unwrap(); let get = |r: &str| { let mut v = vec![]; agent().get(&u).set("range", r).call().unwrap().into_reader().read_to_end(&mut v).unwrap(); v };
            assert!(get("bytes=0-") == *film); assert!(get("bytes=2900000-") == film[2900000..]); assert!(get("bytes=100000-1500000") == film[100000..=1500000]); assert!(get("bytes=1000-1999") == film[1000..2000]); assert!(get("bytes=1234567-") == film[1234567..]); assert!(get("bytes=-10") == film[film.len() - 10..]);
        }
    }
}
