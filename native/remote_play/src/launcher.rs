//! The phone launcher (#77): the library the phone shows before any game
//! runs, its covers, and the Play button.
//!
//! Everything travels on the WebRTC data channel, which is encrypted on every
//! route (DTLS), never as plain HTTP: over the home network or the router the
//! page itself is plain HTTP, and the list of games is nobody's business.
//!
//! The app sends the list when a phone asks and again when it changes. A
//! cover is asked for by the game's id: the host asks the app where it is,
//! makes a small JPEG once and keeps it. The phone never names a file, and
//! Play only sends the game's id, so a phone can start nothing but the games
//! the app listed.
//!
//! The feed of new releases (#82) works the same way: the app sends it, the
//! host keeps the last message and sends it at once when a phone asks, and
//! again whenever it changes. Covers go through the same art message, keyed
//! by the release's id and art stamp.
//!
//! Messages bigger than one data channel message are sent in parts:
//! `{"t":"part","n":id,"i":index,"of":count,"d":"…"}`, which the page puts
//! back together and reads as one message.

use std::collections::HashMap;
use std::io::Cursor;
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc;

use base64::Engine;
use libwebrtc::data_channel::{DataChannel, DataChannelState};
use parking_lot::Mutex;
use serde::Deserialize;

use crate::control;

/// One viewer's data channel, as the director keeps it.
pub type Channel = Arc<Mutex<Option<DataChannel>>>;

/// Largest piece sent at once; every browser takes 16 KiB.
const PART: usize = 16 * 1024;
/// Covers at most this wide or tall on the phone.
const ART_SIZE: u32 = 512;
const ART_QUALITY: u8 = 78;
/// Covers kept in memory; past this the oldest go.
const ART_KEEP: usize = 800;
/// Bytes left waiting on a channel before a big message holds back.
const QUEUE_MAX: u64 = 4 * 1024 * 1024;

/// Launcher messages from the page.
#[derive(Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum FromPage {
    /// Send the game list.
    Library,
    /// Send this game's cover. `v` is the app's stamp for it, which changes
    /// when the cover does.
    Art {
        id: String,
        #[serde(default)]
        v: String,
    },
    /// Start this game on the PC.
    Launch { id: String },
    /// Send the feed of new releases (#82).
    Feed,
    /// Ask the PC to refresh the feed.
    FeedRefresh,
    /// Change the feed's filter (#82): `change` holds only what changed,
    /// `token` tells the phone which change it is. Passed on as it came.
    FeedSet { change: serde_json::Value, token: serde_json::Value },
}

#[derive(Default)]
struct Covers {
    /// The cover message for each game and stamp, ready to send ("none" when
    /// it has none).
    done: HashMap<(String, String), Arc<String>>,
    order: Vec<(String, String)>,
    /// Viewers waiting for a cover the app hasn't placed yet, by game, with
    /// the stamp each asked for.
    waiting: HashMap<String, Vec<(String, Channel)>>,
}

pub struct Launcher {
    /// The last list from the app, as the message phones get.
    library: Mutex<Option<Arc<String>>>,
    /// The last feed from the app, as the message phones get (#82).
    feed: Mutex<Option<Arc<String>>>,
    covers: Mutex<Covers>,
    next_id: AtomicU32,
    jobs: mpsc::Sender<(String, String)>,
}

impl Launcher {
    pub fn new() -> Arc<Self> {
        let (jobs, rx) = mpsc::channel::<(String, String)>();
        let launcher = Arc::new(Self {
            library: Mutex::new(None),
            feed: Mutex::new(None),
            covers: Mutex::new(Covers::default()),
            next_id: AtomicU32::new(1),
            jobs,
        });
        // Covers are made one at a time, away from the network threads.
        let me = launcher.clone();
        std::thread::Builder::new()
            .name("covers".into())
            .spawn(move || {
                for (id, path) in rx {
                    let msg = match small_cover(&path) {
                        Ok((bytes, mime)) => cover_message(&id, Some((&bytes, mime))),
                        Err(e) => {
                            log::info!("no cover for a game: {e:#}");
                            cover_message(&id, None)
                        }
                    };
                    me.cover_ready(id, msg);
                }
            })
            .expect("covers thread");
        launcher
    }

    /// A message from a viewer's page.
    pub fn from_page(&self, msg: FromPage, channel: &Channel) {
        match msg {
            FromPage::Library => {
                if let Some(list) = self.library.lock().clone() {
                    self.send(channel, &list);
                }
                // Fresh from the app either way; it also starts following changes.
                control::send(&control::ToApp::LibraryWanted);
            }
            FromPage::Art { id, v } => {
                let mut covers = self.covers.lock();
                if let Some(msg) = covers.done.get(&(id.clone(), v.clone())).cloned() {
                    drop(covers);
                    self.send(channel, &msg);
                    return;
                }
                let waiting = covers.waiting.entry(id.clone()).or_default();
                let first = waiting.is_empty();
                waiting.push((v, channel.clone()));
                drop(covers);
                if first {
                    control::send(&control::ToApp::ArtWanted { id: &id });
                }
            }
            FromPage::Launch { id } => {
                log::info!("a phone asked to start a game");
                control::send(&control::ToApp::Launch { id: &id });
            }
            FromPage::Feed => {
                if let Some(list) = self.feed.lock().clone() {
                    self.send(channel, &list);
                }
                // Fresh from the app either way.
                control::send(&control::ToApp::FeedWanted);
            }
            FromPage::FeedRefresh => {
                log::info!("a phone asked to refresh the feed");
                control::send(&control::ToApp::FeedRefresh);
            }
            FromPage::FeedSet { change, token } => {
                // Only what changed, and the token of the change: the app and
                // the phones agree on it, the host only carries it.
                control::send(&control::ToApp::FeedSet { change, token });
            }
        }
    }

    /// The app's list of games.
    pub fn set_library(&self, games: Vec<serde_json::Value>, discreet: bool, channels: &[Channel]) {
        let msg = Arc::new(
            serde_json::json!({ "t": "library", "games": games, "discreet": discreet }).to_string(),
        );
        *self.library.lock() = Some(msg.clone());
        for c in channels {
            self.send(c, &msg);
        }
    }

    /// The app's feed of new releases (#82): `{"t":"feed",…}` as the message
    /// phones get. Kept, and sent at once when a phone asks, like the library.
    pub fn set_feed(&self, msg: serde_json::Value, channels: &[Channel]) {
        let msg = Arc::new(msg.to_string());
        *self.feed.lock() = Some(msg.clone());
        for c in channels {
            self.send(c, &msg);
        }
    }

    /// Where the app says a game's cover is (None: it has none).
    pub fn art_placed(&self, id: String, path: Option<String>) {
        match path {
            Some(path) => {
                let _ = self.jobs.send((id, path));
            }
            None => self.cover_ready(id.clone(), cover_message(&id, None)),
        }
    }

    /// The app's answer to a Play: started, or why not.
    pub fn launched(&self, id: &str, error: Option<String>, channels: &[Channel]) {
        let msg = serde_json::json!({ "t": "launched", "id": id, "error": error }).to_string();
        for c in channels {
            self.send(c, &msg);
        }
    }

    fn cover_ready(&self, id: String, msg: String) {
        let msg = Arc::new(msg);
        let waiting = {
            let mut covers = self.covers.lock();
            let waiting = covers.waiting.remove(&id).unwrap_or_default();
            for (v, _) in &waiting {
                let key = (id.clone(), v.clone());
                if covers.done.insert(key.clone(), msg.clone()).is_none() {
                    covers.order.push(key);
                }
            }
            while covers.order.len() > ART_KEEP {
                let old = covers.order.remove(0);
                covers.done.remove(&old);
            }
            waiting
        };
        for (_, c) in &waiting {
            self.send(c, &msg);
        }
    }

    /// Sends a message, in parts when it's big.
    fn send(&self, channel: &Channel, msg: &str) {
        let Some(dc) = channel.lock().clone() else { return };
        if dc.state() != DataChannelState::Open {
            return;
        }
        if msg.len() <= PART {
            let _ = dc.send(msg.as_bytes(), false);
            return;
        }
        // A channel closes when more than 16 MiB waits to go out, and a page
        // full of covers can ask for more than that at once: let the queue
        // drain first.
        let mut waited = 0;
        while dc.buffered_amount() > QUEUE_MAX && waited < 100 {
            std::thread::sleep(std::time::Duration::from_millis(50));
            waited += 1;
        }
        let n = self.next_id.fetch_add(1, Ordering::Relaxed);
        let pieces = split_utf8(msg, PART - 64);
        let of = pieces.len();
        for (i, d) in pieces.into_iter().enumerate() {
            let part = serde_json::json!({ "t": "part", "n": n, "i": i, "of": of, "d": d }).to_string();
            if dc.send(part.as_bytes(), false).is_err() {
                return;
            }
        }
    }
}

/// The cover message: the picture in base64 with its type, or none.
fn cover_message(id: &str, picture: Option<(&[u8], &str)>) -> String {
    match picture {
        Some((bytes, mime)) => serde_json::json!({
            "t": "art", "id": id, "type": mime,
            "data": base64::engine::general_purpose::STANDARD.encode(bytes)
        })
        .to_string(),
        None => serde_json::json!({ "t": "art", "id": id, "none": true }).to_string(),
    }
}

/// Largest AVIF cover sent as it is.
const AVIF_MAX: usize = 2 * 1024 * 1024;

/// A cover at phone size, as JPEG, with its type. Many covers saved from the
/// forums are AVIF whatever their name says. The host can't read AVIF, but
/// every phone browser can, so those go as they are when they aren't huge.
fn small_cover(path: &str) -> anyhow::Result<(Vec<u8>, &'static str)> {
    let bytes = std::fs::read(path)?;
    if is_avif(&bytes) {
        anyhow::ensure!(bytes.len() <= AVIF_MAX, "AVIF cover too big to send ({} bytes)", bytes.len());
        return Ok((bytes, "image/avif"));
    }
    let img = image::ImageReader::new(Cursor::new(&bytes)).with_guessed_format()?.decode()?;
    let img = if img.width() > ART_SIZE || img.height() > ART_SIZE { img.thumbnail(ART_SIZE, ART_SIZE) } else { img };
    let mut out = Cursor::new(Vec::new());
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, ART_QUALITY).encode_image(&img.to_rgb8())?;
    Ok((out.into_inner(), "image/jpeg"))
}

/// An AVIF file, by its header (`ftypavif` or `ftypavis`).
fn is_avif(bytes: &[u8]) -> bool {
    bytes.len() >= 12 && &bytes[4..8] == b"ftyp" && (&bytes[8..12] == b"avif" || &bytes[8..12] == b"avis")
}

/// Cuts a string into pieces of at most `max` bytes, never inside a character.
fn split_utf8(s: &str, max: usize) -> Vec<&str> {
    let mut out = Vec::new();
    let mut rest = s;
    while rest.len() > max {
        let mut cut = max;
        while !rest.is_char_boundary(cut) {
            cut -= 1;
        }
        out.push(&rest[..cut]);
        rest = &rest[cut..];
    }
    if !rest.is_empty() {
        out.push(rest);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_on_characters() {
        let s = "ab€cd€".repeat(10);
        let parts = split_utf8(&s, 7);
        assert!(parts.iter().all(|p| p.len() <= 7));
        assert_eq!(parts.concat(), s);
    }

    #[test]
    fn page_messages() {
        assert!(matches!(serde_json::from_str::<FromPage>(r#"{"t":"library"}"#), Ok(FromPage::Library)));
        assert!(matches!(serde_json::from_str::<FromPage>(r#"{"t":"art","id":"x"}"#), Ok(FromPage::Art { .. })));
        assert!(matches!(serde_json::from_str::<FromPage>(r#"{"t":"launch","id":"x"}"#), Ok(FromPage::Launch { .. })));
        // Game input isn't a launcher message.
        assert!(serde_json::from_str::<FromPage>(r#"{"t":"tap","x":0.5,"y":0.5}"#).is_err());
    }

    #[test]
    fn feed_messages() {
        assert!(matches!(serde_json::from_str::<FromPage>(r#"{"t":"feed"}"#), Ok(FromPage::Feed)));
        assert!(matches!(serde_json::from_str::<FromPage>(r#"{"t":"feed_refresh"}"#), Ok(FromPage::FeedRefresh)));
        let set: FromPage = serde_json::from_str(r#"{"t":"feed_set","change":{"query":"tide"},"token":7}"#).unwrap();
        match set {
            FromPage::FeedSet { change, token } => {
                assert_eq!(change, serde_json::json!({ "query": "tide" }));
                assert_eq!(token, serde_json::json!(7));
            }
            _ => panic!("expected a feed_set"),
        }
    }

    #[test]
    fn feed_is_kept_for_a_phone_that_asks() {
        let launcher = Launcher::new();
        let channel: Channel = Arc::new(Mutex::new(None));
        // A phone asking before anything arrived gets nothing, and no error.
        launcher.from_page(FromPage::Feed, &channel);
        launcher.set_feed(serde_json::json!({ "t": "feed", "releases": [] }), &[]);
        // Kept: asking again, on a channel with nothing in it, doesn't panic.
        launcher.from_page(FromPage::Feed, &channel);
        launcher.from_page(FromPage::FeedRefresh, &channel);
    }

    #[test]
    fn makes_a_small_jpeg() {
        let dir = std::env::temp_dir().join(format!("vnpf-cover-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("cover.png");
        image::RgbImage::from_pixel(1280, 720, image::Rgb([200, 120, 80])).save(&path).unwrap();
        let (jpeg, mime) = small_cover(path.to_str().unwrap()).unwrap();
        assert_eq!(mime, "image/jpeg");
        let back = image::load_from_memory(&jpeg).unwrap();
        assert_eq!((back.width(), back.height()), (512, 288));
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn avif_goes_as_it_is() {
        let dir = std::env::temp_dir().join(format!("vnpf-avif-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        // Named .png, as forum downloads often are.
        let path = dir.join("cover.png");
        let fake = [&[0, 0, 0, 0x1c][..], b"ftypavif", &[0u8; 32]].concat();
        std::fs::write(&path, &fake).unwrap();
        let (bytes, mime) = small_cover(path.to_str().unwrap()).unwrap();
        assert_eq!((bytes, mime), (fake, "image/avif"));
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn reads_gif_covers() {
        let dir = std::env::temp_dir().join(format!("vnpf-gif-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("cover.jpg");
        image::RgbImage::from_pixel(64, 64, image::Rgb([10, 20, 30]))
            .save_with_format(&path, image::ImageFormat::Gif)
            .unwrap();
        assert_eq!(small_cover(path.to_str().unwrap()).unwrap().1, "image/jpeg");
        std::fs::remove_dir_all(&dir).ok();
    }
}
