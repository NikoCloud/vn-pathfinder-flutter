//! Who may use the stream: paired phones only.
//!
//! Pairing: the app shows a QR code (the link plus a one-time secret) and a
//! 6-digit code. The phone derives its key from what it was given,
//! `key = HMAC(secret or code, "vnpf-pair:" + device)`, and proves it has it
//! with `HMAC(key, "proof:" + device)`. The secret itself never crosses the
//! network. The app then asks the user to allow the phone, and keeps its key.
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

type HmacSha256 = Hmac<Sha256>;

/// Wrong pairing attempts before the pairing is called off. A 6-digit code
/// can't be guessed in 5 tries (1 in 200,000).
const MAX_FAILS: u32 = 5;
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

/// The key a phone derives from the pairing secret or code.
pub fn device_key(secret: &str, device: &str) -> Vec<u8> {
    mac(secret.as_bytes(), &format!("vnpf-pair:{device}"))
}

struct Pairing {
    secret: String,
    code: String,
    until: Instant,
    fails: u32,
}

pub enum PairResult {
    /// The phone has the secret or code; its key.
    Matched(Vec<u8>),
    Wrong,
    /// No pairing open (never started, ended, used or called off).
    Closed,
    /// Too many wrong tries: the pairing was called off just now.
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
        *self.pairing.lock() = Some(Pairing { secret, code, until: Instant::now() + Duration::from_secs(seconds), fails: 0 });
    }

    pub fn close_pairing(&self) {
        *self.pairing.lock() = None;
    }

    /// Checks a phone's pairing proof. A match uses the pairing up.
    pub fn try_pair(&self, device: &str, proof: &str) -> PairResult {
        let mut slot = self.pairing.lock();
        let Some(p) = slot.as_mut() else { return PairResult::Closed };
        if Instant::now() > p.until {
            *slot = None;
            return PairResult::Closed;
        }
        let matched = [&p.secret, &p.code]
            .into_iter()
            .filter(|m| !m.is_empty())
            .map(|m| device_key(m, device))
            .find(|key| verify(key, &format!("proof:{device}"), proof));
        if let Some(key) = matched {
            *slot = None;
            return PairResult::Matched(key);
        }
        p.fails += 1;
        if p.fails >= MAX_FAILS {
            *slot = None;
            return PairResult::CalledOff;
        }
        PairResult::Wrong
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
        let auth = Auth::default();
        auth.open_pairing("s3cret".into(), "123456".into(), 60);
        let key = device_key("123456", "dev1");
        let proof = hex::encode(mac(&key, "proof:dev1"));
        assert!(matches!(auth.try_pair("dev1", "00"), PairResult::Wrong));
        let PairResult::Matched(k) = auth.try_pair("dev1", &proof) else { panic!("should match") };
        assert_eq!(k, key);
        assert!(matches!(auth.try_pair("dev1", &proof), PairResult::Closed), "used once");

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
        let auth = Auth::default();
        auth.open_pairing("s".into(), "111111".into(), 60);
        for _ in 0..MAX_FAILS - 1 {
            assert!(matches!(auth.try_pair("d", "00"), PairResult::Wrong));
        }
        assert!(matches!(auth.try_pair("d", "00"), PairResult::CalledOff));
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
