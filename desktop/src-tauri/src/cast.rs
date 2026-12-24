//! "Cast to TV" (iOS: LanCast.swift, Cast.swift; docs/APP_SPEC.md 16.7, 17.5): Orbo TV and Chromecast on the same network.
//! The network is only asked while the list is open. The question goes out from an ordinary port (RFC 6762 6.7), so Windows has no reason to ask about its firewall.
use std::{collections::{BTreeMap, HashMap}, io::{Read, Write}, net::{IpAddr, Ipv4Addr, SocketAddr, TcpStream, ToSocketAddrs, UdpSocket}, sync::{atomic::{AtomicU32, Ordering::Relaxed}, mpsc::{channel, Receiver, Sender}, Arc, Mutex}, time::{Duration, Instant}};
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter, Manager, State};

const ORBO: &str = "_orbo._tcp.local"; const GOOGLE: &str = "_googlecast._tcp.local";
#[derive(Clone, serde::Serialize)]
pub struct Tv { id: String, kind: &'static str, name: String, #[serde(skip)] at: SocketAddr }
#[derive(Default)]
pub struct Cast { found: Mutex<Vec<Tv>>, round: AtomicU32, session: Mutex<Option<Session>> }
struct Session { say: Sender<Say>, now: Arc<Mutex<Now>> }
enum Say { Load(Value), Toggle, Seek(f64), Stop }
#[derive(Clone, Default)]
struct Now { playing: bool, pos: f64, at: Option<Instant> }
impl Now { fn pos(&self) -> f64 { self.pos + if self.playing { self.at.map_or(0.0, |a| a.elapsed().as_secs_f64()) } else { 0.0 } } }
fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> { m.lock().unwrap_or_else(|e| e.into_inner()) }

// ---- who is there (mDNS)
fn question(names: &[(&str, u16)]) -> Vec<u8> {
    let mut b = vec![0, 0, 0, 0, 0, names.len() as u8, 0, 0, 0, 0, 0, 0];
    for (n, kind) in names { for l in n.split('.') { b.push(l.len().min(63) as u8); b.extend(&l.as_bytes()[..l.len().min(63)]); } b.push(0); b.extend(kind.to_be_bytes()); b.extend([0x80, 1]); }   // 0x8001: answer me directly
    b
}
/// A name at `p`, following references; also where it ends.
fn name(b: &[u8], mut p: usize) -> Option<(Vec<String>, usize)> {
    let (mut l, mut end) = (vec![], None);
    for _ in 0..64 {
        let n = *b.get(p)? as usize;
        if n == 0 { return Some((l, end.unwrap_or(p + 1))); }
        if n >= 192 { end.get_or_insert(p + 2); p = (n & 63) << 8 | *b.get(p + 1)? as usize; continue; }
        l.push(String::from_utf8_lossy(b.get(p + 1..p + 1 + n)?).into_owned()); p += n + 1;
    }
    None
}
#[derive(Default)]
struct Heard { ptr: BTreeMap<String, &'static str>, srv: HashMap<String, (String, u16)>, txt: HashMap<String, HashMap<String, String>>, a: HashMap<String, Ipv4Addr> }
impl Heard {
    fn read(&mut self, b: &[u8]) -> Option<()> {
        let n = |p: usize| Some(u16::from_be_bytes([*b.get(p)?, *b.get(p + 1)?]) as usize);
        let mut p = 12; for _ in 0..n(4)? { p = name(b, p)?.1 + 4; }
        for _ in 0..n(6)? + n(8)? + n(10)? {
            let (who, q) = name(b, p)?; let who = who.join(".").to_lowercase(); let (kind, len) = (n(q)?, n(q + 8)?); let d = q + 10; b.get(d..d + len)?; p = d + len;
            match kind {
                12 => { let s = [ORBO, GOOGLE].into_iter().find(|s| *s == who); if let Some(s) = s { self.ptr.insert(name(b, d)?.0.join("."), s); } }
                33 => { self.srv.insert(who, (name(b, d + 6)?.0.join(".").to_lowercase(), n(d + 4)? as u16)); }
                16 => { let mut m = HashMap::new(); let mut i = d; while i < d + len { let l = b[i] as usize; if let Some((k, v)) = b.get(i + 1..i + 1 + l).and_then(|x| std::str::from_utf8(x).ok()).and_then(|x| x.split_once('=')) { m.insert(k.to_string(), v.to_string()); } i += l + 1; } self.txt.insert(who, m); }
                1 if len == 4 => { self.a.insert(who, Ipv4Addr::new(b[d], b[d + 1], b[d + 2], b[d + 3])); }
                _ => {}
            }
        }
        Some(())
    }
    /// What is still unknown about somebody who answered.
    fn missing(&self) -> Vec<(String, u16)> {
        let mut l = vec![]; for i in self.ptr.keys() { let k = i.to_lowercase(); if !self.txt.contains_key(&k) { l.push((i.clone(), 16)); } match self.srv.get(&k) { None => l.push((i.clone(), 33)), Some((h, _)) if !self.a.contains_key(h) => l.push((h.clone(), 1)), _ => {} } } l.truncate(12); l
    }
    fn tvs(&self, tag: &str) -> Vec<Tv> {
        let mut l: Vec<Tv> = self.ptr.iter().filter_map(|(i, s)| {
            let k = i.to_lowercase(); let ((host, port), t) = (self.srv.get(&k)?, self.txt.get(&k)?); let at = SocketAddr::new(IpAddr::V4(*self.a.get(host)?), *port); let first = i.split("._").next().unwrap_or(i).to_string();
            if *s == ORBO { if tag.is_empty() || t.get("a").map(String::as_str) != Some(tag) { return None; } Some(Tv { id: format!("orbo:{first}"), kind: "orbo", name: t.get("n").filter(|n| !n.is_empty()).cloned().unwrap_or(first), at }) }
            else { Some(Tv { id: format!("cast:{}", t.get("id").unwrap_or(&first)), kind: "cast", name: t.get("fn").filter(|n| !n.is_empty()).cloned().unwrap_or_else(|| "Chromecast".into()), at }) }
        }).collect();
        l.sort_by_key(|t| (t.kind != "orbo", t.name.clone())); l.dedup_by_key(|t| t.id.clone()); l
    }
}
/// A build for the tests in desktop/test.
pub fn testing() -> bool { cfg!(debug_assertions) || option_env!("ORBO_TEST").is_some() }
fn asked() -> SocketAddr { if testing() { if let Some(a) = std::env::var("ORBO_MDNS").ok().and_then(|a| a.parse().ok()) { return a; } } SocketAddr::from(([224, 0, 0, 251], 5353)) }
/// One socket for each network this computer is on (Wi-Fi, cable; a VPN often takes the default way out).
fn sockets(to: SocketAddr) -> Vec<UdpSocket> {
    let mut ips = vec![Ipv4Addr::UNSPECIFIED];
    if to.ip().is_multicast() {
        if let Ok(s) = UdpSocket::bind("0.0.0.0:0") { if s.connect("192.0.2.1:9").is_ok() { if let Ok(SocketAddr::V4(a)) = s.local_addr() { ips.push(*a.ip()); } } }
        let host = if cfg!(windows) { std::env::var("COMPUTERNAME").ok() } else { std::process::Command::new("/bin/hostname").output().ok().map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string()) };
        if let Some(l) = host.and_then(|h| (h, 0u16).to_socket_addrs().ok()) { for a in l { if let IpAddr::V4(a) = a.ip() { if !a.is_loopback() && !ips.contains(&a) { ips.push(a); } } } }
        if ips.len() > 1 { ips.remove(0); }
    }
    ips.into_iter().filter_map(|i| UdpSocket::bind((i, 0)).ok()).filter(|s| s.set_read_timeout(Some(Duration::from_millis(120))).is_ok()).collect()
}

/// Looks until `cast_find_end` (at most two minutes) and tells the page who answers. `tag`: only Orbo TVs of this account.
#[tauri::command]
pub fn cast_find(app: AppHandle, st: State<Cast>, tag: String) {
    let me = st.round.fetch_add(1, Relaxed) + 1; lock(&st.found).clear();
    std::thread::spawn(move || {
        let (st, to, t0) = (app.state::<Cast>(), asked(), Instant::now()); let socks = sockets(to); let (mut h, mut last, mut told, mut b) = (Heard::default(), None::<Instant>, usize::MAX, [0u8; 9000]);
        while st.round.load(Relaxed) == me && t0.elapsed() < Duration::from_secs(120) {
            if last.is_none_or(|l| l.elapsed() > Duration::from_secs(if t0.elapsed() < Duration::from_secs(8) { 2 } else { 6 })) {
                last = Some(Instant::now()); let q = question(&[(ORBO, 12), (GOOGLE, 12)]); let m = h.missing(); let more = (!m.is_empty()).then(|| question(&m.iter().map(|(n, k)| (n.as_str(), *k)).collect::<Vec<_>>()));
                for s in &socks { let _ = s.send_to(&q, to); if let Some(m) = &more { let _ = s.send_to(m, to); } }
            }
            if socks.is_empty() { std::thread::sleep(Duration::from_millis(300)); }
            let mut news = false; for s in &socks { while let Ok((n, _)) = s.recv_from(&mut b) { news = true; let before = h.missing().len(); h.read(&b[..n]); if h.missing().len() > before { last = None; } } }
            if news { let l = h.tvs(&tag); if l.len() != told && st.round.load(Relaxed) == me { told = l.len(); *lock(&st.found) = l.clone(); let _ = app.emit_to("main", "cast-found", l); } }
        }
    });
}
#[tauri::command]
pub fn cast_find_end(st: State<Cast>) { st.round.fetch_add(1, Relaxed); }
fn tv(st: &Cast, id: &str) -> Result<Tv, String> { lock(&st.found).iter().find(|t| t.id == id).cloned().ok_or_else(|| "gone".into()) }

/// One request to an Orbo TV that answered: [status, answer]. Status 0 = not reached.
#[tauri::command(async)]
pub fn cast_orbo(st: State<Cast>, id: String, at: Option<String>, path: String, body: Value) -> Result<(u16, Value, String), String> {
    if !["/play", "/cmd", "/stop", "/state"].contains(&path.as_str()) { return Err("path".into()); }
    let at = match tv(&st, &id) { Ok(t) => t.at, Err(e) => at.and_then(|a| a.parse::<SocketAddr>().ok()).filter(|a| matches!(a.ip(), IpAddr::V4(i) if i.is_private() || i.is_link_local() || i.is_loopback())).ok_or(e)? };
    let ask = || -> std::io::Result<(u16, Value)> {
        let mut s = TcpStream::connect_timeout(&at, Duration::from_secs(5))?; s.set_read_timeout(Some(Duration::from_secs(8)))?; s.set_write_timeout(Some(Duration::from_secs(5)))?; let b = body.to_string();
        write!(s, "{} {path} HTTP/1.0\r\nHost: orbo\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{b}", if path == "/state" { "GET" } else { "POST" }, b.len())?;
        let mut r = vec![]; let _ = s.take(100_000).read_to_end(&mut r); let r = String::from_utf8_lossy(&r); let (head, body) = r.split_once("\r\n\r\n").unwrap_or((&r, ""));
        Ok((head.split(' ').nth(1).and_then(|c| c.parse().ok()).unwrap_or(0), serde_json::from_str(body).unwrap_or(Value::Null)))
    };
    let (c, v) = ask().unwrap_or((0, Value::Null)); Ok((c, v, at.to_string()))
}

// ---- Chromecast (CASTv2: length + a small protobuf message with JSON inside, over TLS)
fn pack(to: &str, ns: &str, v: &Value) -> Vec<u8> {
    fn put(b: &mut Vec<u8>, field: u8, s: &str) { b.push(field << 3 | 2); let mut n = s.len(); while n > 127 { b.push(n as u8 | 128); n >>= 7; } b.push(n as u8); b.extend(s.as_bytes()); }
    let mut m = vec![8, 0]; put(&mut m, 2, "sender-orbo"); put(&mut m, 3, to); put(&mut m, 4, &format!("urn:x-cast:com.google.cast.{ns}")); m.extend([40, 0]); put(&mut m, 6, &v.to_string());
    let mut b = (m.len() as u32).to_be_bytes().to_vec(); b.extend(m); b
}
/// (sender, namespace, JSON) of one message.
fn unpack(b: &[u8]) -> Option<(String, String, Value)> {
    let (mut p, mut s) = (0, [const { String::new() }; 8]);
    let num = |p: &mut usize| { let (mut n, mut k) = (0usize, 0); loop { let x = *b.get(*p)?; *p += 1; n |= ((x & 127) as usize) << k; k += 7; if x < 128 { return Some(n); } if k > 28 { return None; } } };
    while p < b.len() { let t = num(&mut p)?; match t & 7 { 0 => { num(&mut p)?; } 2 => { let n = num(&mut p)?; let d = b.get(p..p + n)?; p += n; if t >> 3 < 8 { s[t >> 3] = String::from_utf8_lossy(d).into_owned(); } } _ => return None } }
    let [_, _, from, _, ns, _, body, _] = s; Some((from, ns.rsplit('.').next().unwrap_or("").into(), serde_json::from_str(&body).ok()?))
}
/// Chromecasts carry certificates of their own that no computer knows; every sender on a home network accepts them.
#[derive(Debug)]
struct Any(Arc<rustls::crypto::CryptoProvider>);
impl rustls::client::danger::ServerCertVerifier for Any {
    fn verify_server_cert(&self, _: &rustls::pki_types::CertificateDer, _: &[rustls::pki_types::CertificateDer], _: &rustls::pki_types::ServerName, _: &[u8], _: rustls::pki_types::UnixTime) -> Result<rustls::client::danger::ServerCertVerified, rustls::Error> { Ok(rustls::client::danger::ServerCertVerified::assertion()) }
    fn verify_tls12_signature(&self, m: &[u8], c: &rustls::pki_types::CertificateDer, d: &rustls::DigitallySignedStruct) -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> { rustls::crypto::verify_tls12_signature(m, c, d, &self.0.signature_verification_algorithms) }
    fn verify_tls13_signature(&self, m: &[u8], c: &rustls::pki_types::CertificateDer, d: &rustls::DigitallySignedStruct) -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> { rustls::crypto::verify_tls13_signature(m, c, d, &self.0.signature_verification_algorithms) }
    fn supported_verify_schemes(&self) -> Vec<rustls::SignatureScheme> { self.0.signature_verification_algorithms.supported_schemes() }
}
type Line = rustls::StreamOwned<rustls::ClientConnection, TcpStream>;
fn dial(at: SocketAddr) -> Result<Line, String> {
    let e = |e: &dyn std::fmt::Display| e.to_string(); let s = TcpStream::connect_timeout(&at, Duration::from_secs(6)).map_err(|x| e(&x))?; s.set_read_timeout(Some(Duration::from_millis(200))).map_err(|x| e(&x))?; s.set_write_timeout(Some(Duration::from_secs(6))).map_err(|x| e(&x))?;
    #[allow(deprecated)] let p = Arc::new(rustls::crypto::ring::default_provider());
    let c = rustls::ClientConfig::builder_with_provider(p.clone()).with_safe_default_protocol_versions().map_err(|x| e(&x))?.dangerous().with_custom_certificate_verifier(Arc::new(Any(p))).with_no_client_auth();
    let c = rustls::ClientConnection::new(Arc::new(c), rustls::pki_types::ServerName::IpAddress(at.ip().into())).map_err(|x| e(&x))?; Ok(rustls::StreamOwned::new(c, s))
}

/// Connects and starts Google's standard receiver; what follows is told with the event "cast".
#[tauri::command(async)]
pub fn cast_open(app: AppHandle, st: State<Cast>, id: String) -> Result<(), String> {
    let t = tv(&st, &id)?; let line = dial(t.at)?; let (say, hear) = channel(); let now = Arc::new(Mutex::new(Now::default()));
    if let Some(s) = lock(&st.session).replace(Session { say: say.clone(), now: now.clone() }) { let _ = s.say.send(Say::Stop); }
    std::thread::spawn(move || {
        let r = talk(&app, line, hear, &now); let st = app.state::<Cast>(); let mut g = lock(&st.session);
        if g.as_ref().is_some_and(|s| Arc::ptr_eq(&s.now, &now)) { *g = None; drop(g); let _ = app.emit_to("main", "cast", json!({ "state": "ended", "position": lock(&now).pos(), "error": r.err() })); }
    });
    Ok(())
}
fn talk(app: &AppHandle, mut line: Line, hear: Receiver<Say>, now: &Mutex<Now>) -> Result<(), String> {
    let (mut buf, mut b, mut wait, mut id) = (vec![], [0u8; 16384], None::<Value>, 1u32); let (mut tr, mut sid, mut media) = (String::new(), String::new(), None::<i64>); let (mut seen, mut beat, t0) = (Instant::now(), Instant::now(), Instant::now());
    let err = |e: std::io::Error| e.to_string();
    macro_rules! send { ($to:expr, $ns:expr, $v:tt) => {{ id += 1; let mut v = json!($v); v["requestId"] = id.into(); line.write_all(&pack($to, $ns, &v)).and_then(|_| line.flush()).map_err(err)?; }} }
    send!("receiver-0", "tp.connection", { "type": "CONNECT", "origin": {} }); send!("receiver-0", "receiver", { "type": "LAUNCH", "appId": "CC1AD845" });
    loop {
        while let Ok(s) = hear.try_recv() { let n = lock(now).clone(); match s {
            Say::Load(v) => { media = None; wait = Some(v); }
            Say::Stop => { if !sid.is_empty() { send!("receiver-0", "receiver", { "type": "STOP", "sessionId": sid }); } line.conn.send_close_notify(); let _ = line.flush(); return Ok(()); }
            Say::Toggle => if let Some(m) = media { send!(&tr, "media", { "type": if n.playing { "PAUSE" } else { "PLAY" }, "mediaSessionId": m }); }
            Say::Seek(by) => if let Some(m) = media { let to = (n.pos() + by).max(0.0); { let mut n = lock(now); n.pos = to; n.at = Some(Instant::now()); } send!(&tr, "media", { "type": "SEEK", "mediaSessionId": m, "currentTime": to }); }
        } }
        if !tr.is_empty() { if let Some(mut v) = wait.take() { v["type"] = "LOAD".into(); v["sessionId"] = sid.clone().into(); send!(&tr, "media", v); } }
        if beat.elapsed() > Duration::from_secs(5) { beat = Instant::now(); line.write_all(&pack("receiver-0", "tp.heartbeat", &json!({ "type": "PING" }))).and_then(|_| line.flush()).map_err(err)?; if media.is_some() { send!(&tr, "media", { "type": "GET_STATUS" }); } }
        if seen.elapsed() > Duration::from_secs(25) { return Err("no answer".into()); } if tr.is_empty() && t0.elapsed() > Duration::from_secs(30) { return Err("the receiver did not start".into()); }
        match line.read(&mut b) { Ok(0) => return Err("closed".into()), Ok(n) => { buf.extend(&b[..n]); seen = Instant::now(); } Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => continue, Err(e) => return Err(e.to_string()) }
        while buf.len() >= 4 {
            let n = u32::from_be_bytes([buf[0], buf[1], buf[2], buf[3]]) as usize; if n > 1 << 20 { return Err("not a Chromecast".into()); } if buf.len() < 4 + n { break; }
            let m = unpack(&buf[4..4 + n]); buf.drain(..4 + n); let Some((from, ns, v)) = m else { continue };
            match (ns.as_str(), v["type"].as_str().unwrap_or("")) {
                ("heartbeat", "PING") => line.write_all(&pack(&from, "tp.heartbeat", &json!({ "type": "PONG" }))).map_err(err)?,
                ("connection", "CLOSE") if from == tr && !tr.is_empty() => return Ok(()),
                ("receiver", "LAUNCH_ERROR") => return Err("the receiver did not start".into()),
                ("receiver", "RECEIVER_STATUS") => {
                    let a = v["status"]["applications"].as_array().and_then(|l| l.iter().find(|a| a["appId"] == "CC1AD845").cloned());
                    match a { Some(a) => if tr.is_empty() { tr = a["transportId"].as_str().unwrap_or("").into(); sid = a["sessionId"].as_str().unwrap_or("").into(); if !tr.is_empty() { send!(&tr, "tp.connection", { "type": "CONNECT", "origin": {} }); let _ = app.emit_to("main", "cast", json!({ "state": "ready" })); } }, None => if !tr.is_empty() { return Ok(()); } }   // another sender took the TV
                }
                ("media", "MEDIA_STATUS") => if let Some(s) = v["status"].as_array().and_then(|l| l.first()) {
                    media = s["mediaSessionId"].as_i64().or(media); let st = s["playerState"].as_str().unwrap_or(""); { let mut n = lock(now); n.playing = st == "PLAYING"; if let Some(t) = s["currentTime"].as_f64() { n.pos = t; } n.at = Some(Instant::now()); }
                    let done = st == "IDLE" && s["idleReason"] == "FINISHED"; let bad = st == "IDLE" && s["idleReason"] == "ERROR";
                    let _ = app.emit_to("main", "cast", json!({ "state": if bad { "failed" } else if done { "finished" } else { "status" }, "playing": st == "PLAYING" || st == "BUFFERING", "position": lock(now).pos() }));
                }
                ("media", "LOAD_FAILED" | "LOAD_CANCELLED" | "INVALID_REQUEST") => { let _ = app.emit_to("main", "cast", json!({ "state": "failed" })); }
                _ => {}
            }
        }
    }
}
/// `what`: load (with the LOAD request), toggle, seek (by seconds), stop. Answers where the TV is.
#[tauri::command]
pub fn cast_do(st: State<Cast>, what: String, load: Option<Value>, by: Option<f64>) -> f64 {
    let mut g = lock(&st.session); let Some(s) = g.as_ref() else { return 0.0 }; let pos = lock(&s.now).pos();
    let _ = s.say.send(match what.as_str() { "load" => { *lock(&s.now) = Now::default(); Say::Load(load.unwrap_or(Value::Null)) } "toggle" => Say::Toggle, "seek" => Say::Seek(by.unwrap_or(0.0)), "stop" => Say::Stop, _ => return pos });
    if what == "stop" { *g = None; } pos
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn a_message_survives_the_trip() { let long = "x".repeat(300); let b = pack("receiver-0", "media", &json!({ "type": long })); assert_eq!(u32::from_be_bytes([b[0], b[1], b[2], b[3]]) as usize, b.len() - 4); let (f, n, v) = unpack(&b[4..]).unwrap(); assert_eq!((f.as_str(), n.as_str(), v["type"].as_str().unwrap().len()), ("sender-orbo", "media", 300)); }
    #[test] fn odd_packets_are_harmless() { let mut h = Heard::default(); assert!(h.read(&[]).is_none()); assert!(h.read(&[0, 0, 0, 0, 0, 0, 0, 9, 0, 0, 0, 0, 192, 12, 0, 12]).is_none()); assert!(unpack(&[10, 200, 1, 3]).is_none()); assert!(h.tvs("a").is_empty()); }
    #[test] fn only_tvs_of_this_account() {
        let mut h = Heard::default(); for (n, a) in [("Orbo A", "me"), ("Orbo B", "you")] { let i = format!("{n}.{ORBO}"); let k = i.to_lowercase(); h.ptr.insert(i, ORBO); h.srv.insert(k.clone(), ("tv.local".into(), 9)); h.txt.insert(k, HashMap::from([("a".into(), a.into()), ("n".into(), n.into())])); }
        assert_eq!(h.missing().len(), 2); h.a.insert("tv.local".into(), Ipv4Addr::new(192, 168, 1, 5)); assert_eq!(h.tvs("me").iter().map(|t| t.name.as_str()).collect::<Vec<_>>(), ["Orbo A"]); assert!(h.tvs("").is_empty());
    }
}
