//! Pairing handshake: SPAKE2 (RFC 9382's shape) on edwards25519, so a short
//! pairing code is safe to use over plain HTTP.
//!
//! Both sides know the password (the QR code's secret, or the 6-digit code).
//! Each sends one blinded point; both reach the same shared point only if
//! their passwords match. Someone watching the exchange learns nothing they
//! can test codes against afterwards, and someone taking part gets one guess
//! per exchange, which the pairing's try limit caps.
//!
//! The page (page.html) does the same arithmetic in JavaScript. Every choice
//! below is spelled out so the two can't drift:
//!   M, N    hash_point("vnpf-spake2 M") and hash_point("vnpf-spake2 N"):
//!           SHA-256(label || i) for i = 0, 1, ... read as a compressed
//!           point, the first that decompresses, times the cofactor 8, and
//!           isn't the identity. Nobody knows their discrete logarithms.
//!   w       SHA-256("vnpf-spake2 w0\n" device "\n" password) ||
//!           SHA-256("vnpf-spake2 w1\n" device "\n" password), 64 bytes
//!           little-endian, reduced mod the group order.
//!   phone   x random, T = x·G + w·M, sends T
//!   PC      y random, S = y·G + w·N, sends S
//!   shared  K = 8·y·(T − w·M) on the PC, K = 8·x·(S − w·N) on the phone;
//!           the identity is refused
//!   TT      SHA-256("vnpf-spake2" || each of device, T, S, K, w as a 4-byte
//!           big-endian length and the bytes), w as 32 bytes little-endian
//!   key     HMAC(TT, "key"): the phone's key for signing requests
//!   confirm HMAC(TT, "phone") from the phone, HMAC(TT, "pc") back from the PC

use std::sync::LazyLock;

use curve25519_dalek::constants::ED25519_BASEPOINT_POINT;
use curve25519_dalek::edwards::{CompressedEdwardsY, EdwardsPoint};
use curve25519_dalek::scalar::Scalar;
use curve25519_dalek::traits::IsIdentity;
use sha2::{Digest, Sha256};

use crate::auth::mac_bytes;

static M: LazyLock<EdwardsPoint> = LazyLock::new(|| hash_point("vnpf-spake2 M"));
static N: LazyLock<EdwardsPoint> = LazyLock::new(|| hash_point("vnpf-spake2 N"));

fn hash_point(label: &str) -> EdwardsPoint {
    for i in 0u8..=255 {
        let mut h = Sha256::new();
        h.update(label.as_bytes());
        h.update([i]);
        let bytes: [u8; 32] = h.finalize().into();
        if let Some(p) = decompress(bytes) {
            let q = p.mul_by_cofactor();
            if !q.is_identity() {
                return q;
            }
        }
    }
    unreachable!("a point turns up within a few tries")
}

fn password_scalar(device: &str, password: &str) -> Scalar {
    let mut wide = [0u8; 64];
    for (half, tag) in [(0, "w0"), (1, "w1")] {
        let d: [u8; 32] = Sha256::digest(format!("vnpf-spake2 {tag}\n{device}\n{password}").as_bytes()).into();
        wide[half * 32..half * 32 + 32].copy_from_slice(&d);
    }
    Scalar::from_bytes_mod_order_wide(&wide)
}

fn random_scalar() -> Scalar {
    let mut wide = [0u8; 64];
    getrandom::fill(&mut wide).expect("the system's random numbers");
    Scalar::from_bytes_mod_order_wide(&wide)
}

fn transcript(device: &str, t: &[u8; 32], s: &[u8; 32], k: &[u8; 32], w: &Scalar) -> Vec<u8> {
    let mut h = Sha256::new();
    h.update(b"vnpf-spake2");
    for field in [device.as_bytes(), t, s, k, w.as_bytes()] {
        h.update((field.len() as u32).to_be_bytes());
        h.update(field);
    }
    h.finalize().to_vec()
}

/// A point from its 32-byte encoding, only if that's the point's one
/// canonical encoding (the page refuses the others too).
fn decompress(bytes: [u8; 32]) -> Option<EdwardsPoint> {
    let p = CompressedEdwardsY(bytes).decompress()?;
    (p.compress().to_bytes() == bytes).then_some(p)
}

fn point_from_hex(hex_str: &str) -> Option<EdwardsPoint> {
    decompress(hex::decode(hex_str).ok()?.try_into().ok()?)
}

/// What the PC keeps from its half of a handshake until the phone confirms.
pub struct Exchange {
    /// The phone's key, once it proves it got the same.
    pub key: Vec<u8>,
    phone_confirm: Vec<u8>,
    /// Sent back so the phone knows it paired with this PC.
    pub pc_confirm: String,
}

impl Exchange {
    pub fn confirms(&self, confirm_hex: &str) -> bool {
        // Compared as a MAC check, in constant time.
        let Ok(got) = hex::decode(confirm_hex) else { return false };
        got.len() == self.phone_confirm.len() && got.iter().zip(&self.phone_confirm).fold(0u8, |acc, (a, b)| acc | (a ^ b)) == 0
    }
}

/// The PC's half: given the phone's T, returns S to send back and what to
/// check the phone's confirmation against. None for a T that isn't a point
/// or makes the shared point the identity.
pub fn pc_side(device: &str, password: &str, t_hex: &str) -> Option<(String, Exchange)> {
    let t = point_from_hex(t_hex)?;
    let w = password_scalar(device, password);
    let y = random_scalar();
    let s = ED25519_BASEPOINT_POINT * y + *N * w;
    let k = ((t - *M * w) * y).mul_by_cofactor();
    if k.is_identity() {
        return None;
    }
    let (t_c, s_c, k_c) = (t.compress().to_bytes(), s.compress().to_bytes(), k.compress().to_bytes());
    let tt = transcript(device, &t_c, &s_c, &k_c, &w);
    let exchange = Exchange {
        key: mac_bytes(&tt, b"key"),
        phone_confirm: mac_bytes(&tt, b"phone"),
        pc_confirm: hex::encode(mac_bytes(&tt, b"pc")),
    };
    Some((hex::encode(s_c), exchange))
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// The phone's half, as page.html does it.
    pub fn phone_side(device: &str, password: &str) -> (String, impl FnOnce(&str) -> Option<(Vec<u8>, String, String)>) {
        let w = password_scalar(device, password);
        let x = random_scalar();
        let t = ED25519_BASEPOINT_POINT * x + *M * w;
        let t_c = t.compress().to_bytes();
        let device = device.to_string();
        let finish = move |s_hex: &str| {
            let s = point_from_hex(s_hex)?;
            let k = ((s - *N * w) * x).mul_by_cofactor();
            let tt = transcript(&device, &t_c, &s.compress().to_bytes(), &k.compress().to_bytes(), &w);
            Some((mac_bytes(&tt, b"key"), hex::encode(mac_bytes(&tt, b"phone")), hex::encode(mac_bytes(&tt, b"pc"))))
        };
        (hex::encode(t_c), finish)
    }

    #[test]
    fn same_password_same_key() {
        let (t, finish) = phone_side("dev1", "123456");
        let (s, ex) = pc_side("dev1", "123456", &t).unwrap();
        let (key, confirm, pc_confirm) = finish(&s).unwrap();
        assert_eq!(key, ex.key);
        assert!(ex.confirms(&confirm));
        assert_eq!(pc_confirm, ex.pc_confirm);
    }

    #[test]
    fn wrong_password_fails() {
        let (t, finish) = phone_side("dev1", "123457");
        let (s, ex) = pc_side("dev1", "123456", &t).unwrap();
        let (key, confirm, _) = finish(&s).unwrap();
        assert_ne!(key, ex.key);
        assert!(!ex.confirms(&confirm));
    }

    #[test]
    fn junk_points_refused() {
        assert!(pc_side("d", "1", "00").is_none());
        assert!(pc_side("d", "1", "zz").is_none());
        // y = 2^256 − 1 is above the field prime: not a canonical encoding.
        assert!(pc_side("d", "1", &"ff".repeat(32)).is_none());
    }

    /// Prints the constants for checking against the page's.
    #[test]
    fn constants() {
        println!("M {}", hex::encode(M.compress().to_bytes()));
        println!("N {}", hex::encode(N.compress().to_bytes()));
        println!("w {}", hex::encode(password_scalar("dev1", "123456").to_bytes()));
    }
}
