//! Who may use the stream: paired phones only.
//!
//! Pairing: the app shows a QR code (the link plus a one-time secret) and a
//! 6-digit code. The phone and the PC run a SPAKE2 handshake on what the
//! phone was given (spake2.rs): neither the secret nor the code crosses the
//! network, and watching the handshake doesn't let anyone test codes
//! afterwards. Both come out with the same key, and confirm it. The app then
//! asks the user to allow the phone, and keeps its key.
//!
//! Requests: a paired phone never sends its key. It signs each request,
//! `HMAC(key, method \n path \n time \n nonce \n body)`, and the PC signs its
//! answer back, so the video's encryption keys (in the SDP) can't be swapped
//! by someone in between, even over plain HTTP. A request is accepted once,
//! within two minutes of the PC's clock (the page asks for it first).

use std::collections::HashMap;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use hmac::{Hmac, Mac};
use parking_lot::Mutex;
use sha2::Sha256;
use tokio::sync::oneshot;

use crate::spake2;

type HmacSha256 = Hmac<Sha256>;

/// Handshakes one pairing allows before it's called off. Each is one guess
/// at most, and a 6-digit code can't be guessed in 5 (1 in 200,000).
const MAX_TRIES: u32 = 5;
const SKEW_MS: i64 = 120_000;

pub fn mac(key: &[u8], msg: &str) -> Vec<u8> {
    let mut m = HmacSha256::new_from_slice(key).expect("any key length");
    m.update(msg.as_bytes());
    m.finalize().into_bytes().to_vec()
}

fn verify(key: &[u8], msg: &str, sig_hex: &str) -> bool {
    let Ok(sig) = hex::decode(sig_hex) else { return false };
    let mut m = HmacSha256::new_from_slice(key).expect("any key length");
    m.update(msg.as_bytes());
    m.verify_slice(&sig).is_ok()
}

pub fn now_ms() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis() as i64)
}

pub fn mac_bytes(key: &[u8], msg: &[u8]) -> Vec<u8> {
    let mut m = HmacSha256::new_from_slice(key).expect("any key length");
    m.update(msg);
    m.finalize().into_bytes().to_vec()
}

struct Pairing {
    secret: String,
    code: String,
    until: Instant,
    tries: u32,
    /// The handshake waiting for its phone's confirmation, by device.
    exchange: Option<(String, spake2::Exchange)>,
}

pub enum StartResult {
    /// The PC's half of the handshake, to send back.
    Answer(String),
    /// Not a handshake (a broken point).
    Bad,
    /// No pairing open (never started, ended, used or called off).
    Closed,
    /// Out of tries: the pairing was called off just now.
    CalledOff,
}

pub enum FinishResult {
    /// The phone has the secret or code: its key, and the PC's confirmation.
    Matched(Vec<u8>, String),
    Wrong,
    Closed,
    CalledOff,
}

#[derive(Default)]
pub struct Auth {
    devices: Mutex<HashMap<String, Vec<u8>>>,
    pairing: Mutex<Option<Pairing>>,
    /// Phones waiting for the user's answer.
    pending: Mutex<HashMap<String, oneshot::Sender<bool>>>,
    seen: Mutex<HashMap<String, Instant>>,
}

impl Auth {
    pub fn set_devices(&self, devices: HashMap<String, Vec<u8>>) {
        *self.devices.lock() = devices;
    }

    pub fn add_device(&self, id: String, key: Vec<u8>) {
        self.devices.lock().insert(id, key);
    }

    pub fn remove_device(&self, id: &str) {
        self.devices.lock().remove(id);
    }

    pub fn open_pairing(&self, secret: String, code: String, seconds: u64) {
        *self.pairing.lock() =
            Some(Pairing { secret, code, until: Instant::now() + Duration::from_secs(seconds), tries: 0, exchange: None });
    }

    pub fn close_pairing(&self) {
        *self.pairing.lock() = None;
    }

    /// The PC's half of a handshake. [qr]: the phone used the QR code's
    /// secret, else the typed code. Every handshake counts as a try, since
    /// each could test one guess.
    pub fn start_pair(&self, device: &str, qr: bool, t_hex: &str) -> StartResult {
        let mut slot = self.pairing.lock();
        let Some(p) = slot.as_mut() else { return StartResult::Closed };
        if Instant::now() > p.until {
            *slot = None;
            return StartResult::Closed;
        }
        if p.tries >= MAX_TRIES {
            *slot = None;
            return StartResult::CalledOff;
        }
        p.tries += 1;
        let password = if qr { &p.secret } else { &p.code };
        if password.is_empty() {
            return StartResult::Bad;
        }
        match spake2::pc_side(device, password, t_hex) {
            Some((s, exchange)) => {
                p.exchange = Some((device.to_string(), exchange));
                StartResult::Answer(s)
            }
            None => StartResult::Bad,
        }
    }

    /// Checks the phone's confirmation of its handshake. A match uses the
    /// pairing up.
    pub fn finish_pair(&self, device: &str, confirm: &str) -> FinishResult {
        let mut slot = self.pairing.lock();
        let Some(p) = slot.as_mut() else { return FinishResult::Closed };
        if Instant::now() > p.until {
            *slot = None;
            return FinishResult::Closed;
        }
        match p.exchange.take() {
            Some((d, ex)) if d == device && ex.confirms(confirm) => {
                *slot = None;
                FinishResult::Matched(ex.key, ex.pc_confirm)
            }
            _ if p.tries >= MAX_TRIES => {
                *slot = None;
                FinishResult::CalledOff
            }
            _ => FinishResult::Wrong,
        }
    }

    pub fn wait_for_answer(&self, device: &str) -> oneshot::Receiver<bool> {
        let (tx, rx) = oneshot::channel();
        self.pending.lock().insert(device.to_string(), tx);
        rx
    }

    pub fn answer(&self, device: &str, allow: bool) {
        if let Some(tx) = self.pending.lock().remove(device) {
            let _ = tx.send(allow);
        }
    }

    /// Checks a signed request. The header is `device.time.nonce.signature`.
    /// Returns the device and its key.
    pub fn check(&self, header: &str, method: &str, path: &str, body: &str) -> Option<(String, Vec<u8>, String)> {
        let mut parts = header.split('.');
        let (device, time, nonce, sig) = (parts.next()?, parts.next()?, parts.next()?, parts.next()?);
        if parts.next().is_some() || nonce.len() < 16 || nonce.len() > 64 {
            return None;
        }
        let time: i64 = time.parse().ok()?;
        if (now_ms() - time).abs() > SKEW_MS {
            return None;
        }
        let key = self.devices.lock().get(device)?.clone();
        if !verify(&key, &format!("{method}\n{path}\n{time}\n{nonce}\n{body}"), sig) {
            return None;
        }
        let mut seen = self.seen.lock();
        let cutoff = Duration::from_millis(SKEW_MS as u64 * 2);
        seen.retain(|_, at| at.elapsed() < cutoff);
        let id = format!("{device}.{nonce}");
        if seen.contains_key(&id) {
            return None; // replayed
        }
        seen.insert(id, Instant::now());
        Some((device.to_string(), key, nonce.to_string()))
    }
}

/// Whether a connection comes from the user's own network or tailnet: this
/// PC, private ranges, link-local, or Tailscale's range. Anything else is
/// refused, so the stream is never open to the internet even if a router
/// forwards the port.
pub fn is_local(ip: std::net::IpAddr) -> bool {
    use std::net::IpAddr;
    match ip {
        IpAddr::V4(v4) => {
            let o = v4.octets();
            v4.is_loopback() || v4.is_private() || v4.is_link_local() || (o[0] == 100 && (o[1] & 0xC0) == 64)
        }
        IpAddr::V6(v6) => {
            if let Some(v4) = v6.to_ipv4_mapped() {
                return is_local(IpAddr::V4(v4));
            }
            let s = v6.segments();
            v6.is_loopback()
                || (s[0] & 0xfe00) == 0xfc00 // unique local, Tailscale's fd7a:115c:a1e0::/48 among them
                || (s[0] & 0xffc0) == 0xfe80 // link-local
        }
    }
}

/// Whether [ip] is this PC or a device on the tailnet: what "I use
/// Tailscale" lets in.
pub fn is_tailnet(ip: std::net::IpAddr) -> bool {
    use std::net::IpAddr;
    match ip {
        IpAddr::V4(v4) => {
            let o = v4.octets();
            v4.is_loopback() || (o[0] == 100 && (o[1] & 0xC0) == 64)
        }
        IpAddr::V6(v6) => {
            if let Some(v4) = v6.to_ipv4_mapped() {
                return is_tailnet(IpAddr::V4(v4));
            }
            let s = v6.segments();
            v6.is_loopback() || (s[0] == 0xfd7a && s[1] == 0x115c && s[2] == 0xa1e0)
        }
    }
}

/// The name in a Host header, without its port.
fn host_name(host: &str) -> &str {
    let h = host.trim();
    if let Some(rest) = h.strip_prefix('[') {
        return rest.split(']').next().unwrap_or("");
    }
    match h.rsplit_once(':') {
        Some((name, port)) if port.chars().all(|c| c.is_ascii_digit()) => name,
        _ => h,
    }
}

/// Whether a request was addressed to this PC by a name it really has: an
/// address, localhost, or one of [names] (its Tailscale name). A web page
/// that points its own domain at this PC (DNS rebinding) is refused.
pub fn host_ok(host: Option<&str>, names: &[String]) -> bool {
    let Some(host) = host else { return false };
    let name = host_name(host).trim_end_matches('.').to_ascii_lowercase();
    !name.is_empty()
        && (name == "localhost"
            || name.parse::<std::net::IpAddr>().is_ok()
            || names.iter().any(|n| n.trim_end_matches('.').eq_ignore_ascii_case(&name)))
}

/// Whether a request that says where it came from (Origin) came from the
/// remote play page itself.
pub fn origin_ok(origin: Option<&str>, host: Option<&str>) -> bool {
    let Some(origin) = origin else { return true };
    let Some(host) = host else { return false };
    origin
        .split_once("://")
        .map(|(_, rest)| rest.trim_end_matches('/'))
        .is_some_and(|o| o.eq_ignore_ascii_case(host.trim()))
}

#[cfg(test)]
mod tests {
    #[test]
    fn hosts_and_origins() {
        use super::{host_ok, is_tailnet, origin_ok};
        let names = vec!["pc.tail1234.ts.net".to_string()];
        assert!(host_ok(Some("10.0.0.5:8777"), &[]));
        assert!(host_ok(Some("localhost:8777"), &[]));
        assert!(host_ok(Some("[::1]:8777"), &[]));
        assert!(host_ok(Some("PC.tail1234.ts.net:8777"), &names));
        assert!(!host_ok(Some("rebind.example.com:8777"), &names));
        assert!(!host_ok(Some("other.tail1234.ts.net:8777"), &names));
        assert!(!host_ok(None, &names));
        assert!(origin_ok(None, Some("10.0.0.5:8777")));
        assert!(origin_ok(Some("http://10.0.0.5:8777"), Some("10.0.0.5:8777")));
        assert!(!origin_ok(Some("http://evil.example"), Some("10.0.0.5:8777")));
        assert!(!origin_ok(Some("null"), Some("10.0.0.5:8777")));
        assert!(is_tailnet("100.101.1.2".parse().unwrap()));
        assert!(is_tailnet("127.0.0.1".parse().unwrap()));
        assert!(is_tailnet("fd7a:115c:a1e0::1".parse().unwrap()));
        assert!(!is_tailnet("192.168.1.20".parse().unwrap()));
        assert!(!is_tailnet("fd00::1".parse().unwrap()));
    }

    use super::*;

    #[test]
    fn pairing_and_signing() {
        use crate::spake2::tests::phone_side;
        let auth = Auth::default();
        auth.open_pairing("s3cret".into(), "123456".into(), 60);
        // A wrong code: the handshake runs, the confirmation fails.
        let (t, finish) = phone_side("dev1", "654321");
        let StartResult::Answer(s) = auth.start_pair("dev1", false, &t) else { panic!("should answer") };
        let (_, confirm, _) = finish(&s).unwrap();
        assert!(matches!(auth.finish_pair("dev1", &confirm), FinishResult::Wrong));
        // The right code.
        let (t, finish) = phone_side("dev1", "123456");
        let StartResult::Answer(s) = auth.start_pair("dev1", false, &t) else { panic!("should answer") };
        let (key, confirm, pc_confirm) = finish(&s).unwrap();
        let FinishResult::Matched(k, pc) = auth.finish_pair("dev1", &confirm) else { panic!("should match") };
        assert_eq!(k, key);
        assert_eq!(pc, pc_confirm);
        assert!(matches!(auth.start_pair("dev1", false, &t), StartResult::Closed), "used once");
        // The QR code's secret.
        auth.open_pairing("s3cret".into(), "123456".into(), 60);
        let (t, finish) = phone_side("dev2", "s3cret");
        let StartResult::Answer(s) = auth.start_pair("dev2", true, &t) else { panic!("should answer") };
        let (_, confirm, _) = finish(&s).unwrap();
        assert!(matches!(auth.finish_pair("dev2", &confirm), FinishResult::Matched(..)));

        auth.add_device("dev1".into(), key.clone());
        let t = now_ms();
        let sig = hex::encode(mac(&key, &format!("POST\n/offer\n{t}\nabcdefabcdefabcd\nbody")));
        let header = format!("dev1.{t}.abcdefabcdefabcd.{sig}");
        assert!(auth.check(&header, "POST", "/offer", "body").is_some());
        assert!(auth.check(&header, "POST", "/offer", "body").is_none(), "no replay");
        assert!(auth.check(&header.replace("dev1", "dev2"), "POST", "/offer", "body").is_none());
    }

    #[test]
    fn wrong_tries_call_it_off() {
        use crate::spake2::tests::phone_side;
        let auth = Auth::default();
        auth.open_pairing("s".into(), "111111".into(), 60);
        for _ in 0..MAX_TRIES - 1 {
            let (t, finish) = phone_side("d", "222222");
            let StartResult::Answer(s) = auth.start_pair("d", false, &t) else { panic!("should answer") };
            let (_, confirm, _) = finish(&s).unwrap();
            assert!(matches!(auth.finish_pair("d", &confirm), FinishResult::Wrong));
        }
        let (t, finish) = phone_side("d", "222222");
        let StartResult::Answer(s) = auth.start_pair("d", false, &t) else { panic!("should answer") };
        let (_, confirm, _) = finish(&s).unwrap();
        assert!(matches!(auth.finish_pair("d", &confirm), FinishResult::CalledOff));
        assert!(matches!(auth.start_pair("d", false, &t), StartResult::Closed));
    }

    #[test]
    fn local_addresses() {
        for ok in ["127.0.0.1", "192.168.1.5", "10.0.0.2", "172.16.4.1", "100.101.102.103", "169.254.1.1", "::1", "fd7a:115c:a1e0::1", "fe80::1"] {
            assert!(is_local(ok.parse().unwrap()), "{ok}");
        }
        for bad in ["8.8.8.8", "100.128.0.1", "1.1.1.1", "2001:4860::1"] {
            assert!(!is_local(bad.parse().unwrap()), "{bad}");
        }
    }
}
