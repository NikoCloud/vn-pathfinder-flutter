//! Remote play (#49): streams VN Pathfinder, and the games it starts, to a
//! browser page on a paired phone over WebRTC, and takes taps back. Windows
//! only for now.
//!
//! It runs only when VN Pathfinder starts it (`--serve`, see control.rs): its
//! parent must be the app from the same folder, it streams only the app's
//! window and the games the app started, and only paired phones get in.
//!
//! Development builds (`--features dev`) also run by hand, unpaired:
//!   remote_play --test                 stream VN Pathfinder, and any game it starts
//!   remote_play --test "<title part>"  the same, with another window as the app
//!   remote_play --list                 list windows
//!   remote_play --encoders             list video encoders
//! and read two settings from the environment:
//!   RP_CODEC  vp9 (default), h264, vp8 or av1: the codec this side prefers
//!   RP_FPS    frame rate cap, default 15

mod audio;
mod auth;
mod capture;
mod control;
mod director;
mod input;
mod launcher;
mod spake2;

use std::collections::{HashMap, HashSet};
use std::net::{SocketAddr, UdpSocket};
use std::sync::Arc;
use std::sync::atomic::Ordering;
use std::sync::mpsc;
use std::time::{Duration, Instant};

use axum::extract::{ConnectInfo, Request, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::middleware::{self, Next};
use axum::response::{Html, IntoResponse};
use axum::routing::{get, post};
use axum::{Json, Router};
use libwebrtc::data_channel::DataChannel;
use libwebrtc::media_stream_track::MediaStreamTrack;
use libwebrtc::peer_connection::{AnswerOptions, IceGatheringState, PeerConnection, PeerConnectionState};
use libwebrtc::peer_connection_factory::native::PeerConnectionFactoryExt;
use libwebrtc::peer_connection_factory::{PeerConnectionFactory, RtcConfiguration};
use libwebrtc::MediaType;
use libwebrtc::rtp_parameters::DegradationPreference;
#[cfg(feature = "dev")]
use libwebrtc::rtp_sender::VideoEncoderBackend;
use libwebrtc::stats::RtcStats;
use libwebrtc::session_description::{SdpType, SessionDescription};
use libwebrtc::video_source::VideoResolution;
use libwebrtc::video_source::native::NativeVideoSource;
use libwebrtc::audio_source::AudioSourceOptions;
use libwebrtc::audio_source::native::NativeAudioSource;
use libwebrtc::audio_track::RtcAudioTrack;
use libwebrtc::video_track::RtcVideoTrack;
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use windows::Win32::UI::HiDpi::{
    DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, SetProcessDpiAwarenessContext,
};
#[cfg(feature = "dev")]
use windows_capture::window::Window;

const PORT: u16 = 8777;
/// HTTPS, once the app hands over a certificate (Tailscale's, for this PC's
/// name). Browsers let a page on HTTPS keep the screen on and be installed.
const HTTPS_PORT: u16 = 8778;

/// Certificates from the app, for the HTTPS listener.
static TLS_ORDERS: std::sync::OnceLock<tokio::sync::mpsc::UnboundedSender<(String, String)>> = std::sync::OnceLock::new();
/// Streams at once, all phones together.
const MAX_PEERS: usize = 4;
/// A connection that hasn't come up by then never will.
const CONNECT_WAIT: Duration = Duration::from_secs(30);
const PAGE: &str = include_str!("page.html");
/// The launcher's title font: the app's own Newsreader (OFL), served here so
/// the page never asks an outside server for anything.
const TITLE_FONT: &[u8] = include_bytes!("../../../assets/fonts/Newsreader-Display-SemiBold.ttf");
/// For adding the page to a phone's home screen as an app.
const MANIFEST: &str = include_str!("../web/manifest.webmanifest");
const ICON_192: &[u8] = include_bytes!("../web/icon-192.png");
const ICON_512: &[u8] = include_bytes!("../web/icon-512.png");
/// The same, with room around it for phones that cut icons to a shape.
const ICON_MASKABLE: &[u8] = include_bytes!("../web/icon-maskable-512.png");

struct App {
    factory: PeerConnectionFactory,
    track: RtcVideoTrack,
    audio: RtcAudioTrack,
    director: Arc<director::Director>,
    commands: Mutex<mpsc::Sender<director::Cmd>>,
    /// The phone launcher's games, covers and Play (#77).
    launcher: Arc<launcher::Launcher>,
    /// Connections, the phone each belongs to, and their input channels, kept
    /// alive while open.
    peers: Mutex<Vec<Peer>>,
    auth: auth::Auth,
    /// Sends phones' input to the PC, on its own thread.
    input: Mutex<mpsc::SyncSender<input::Job>>,
    net: Mutex<Net>,
    /// Unpaired test run (development builds only).
    open: bool,
}

struct Peer {
    pc: PeerConnection,
    device: String,
    since: Instant,
    _channel: Arc<Mutex<Option<DataChannel>>>,
}

/// Who may connect, set by the app.
#[derive(Default)]
struct Net {
    /// "I use Tailscale" with Tailscale connected: only this PC and the
    /// tailnet, not the rest of the local network.
    tailscale_only: bool,
    /// This PC's names besides its addresses (its Tailscale name).
    names: Vec<String>,
    /// The router forwards remote play's port (the app's router setup), so
    /// phones on the internet may connect, at this public address.
    internet: Option<std::net::Ipv4Addr>,
}

#[derive(Deserialize)]
struct Offer {
    sdp: String,
}

#[derive(Serialize)]
struct Answer {
    sdp: String,
    /// The PC's signature over the answer, so the phone knows it's genuine.
    sig: String,
}

#[derive(Deserialize)]
struct PairStart {
    device: String,
    /// "qr" for the QR code's secret, "code" for the typed code.
    kind: String,
    t: String,
}

#[derive(Deserialize)]
struct PairFinish {
    device: String,
    name: String,
    confirm: String,
}

/// Page messages that aren't game input.
#[derive(Deserialize)]
#[serde(tag = "t", rename_all = "lowercase")]
enum Control {
    /// What the viewer is: screen size, pixel ratio, touch, browser.
    Hello { screen: serde_json::Value },
    /// Show "game" or "app".
    Show { what: String },
    /// Back to the launcher.
    Launcher,
    /// Ask the game to close.
    Quit,
    /// Force-close the game.
    Close,
}

enum Mode {
    /// Started by the app: the app's process.
    Serve(u32),
    /// Development test run: the app's window title, if not VN Pathfinder.
    #[cfg(feature = "dev")]
    Test(Option<String>),
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info,libwebrtc=off")).init();
    // Physical pixels everywhere, so window rectangles and the cursor agree.
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }

    let arg = std::env::args().nth(1);
    let mode = match arg.as_deref() {
        Some("--serve") => match control::parent_app(&director::processes()) {
            Some(pid) => Mode::Serve(pid),
            None => {
                eprintln!("Remote play is part of VN Pathfinder. Turn it on in the app: Settings, Network.");
                std::process::exit(2);
            }
        },
        #[cfg(feature = "dev")]
        Some("--encoders") => {
            let factory = PeerConnectionFactory::default();
            for backend in VideoEncoderBackend::list_available() {
                println!("{backend:?}: {:?}", factory.video_encoder_codecs(backend));
            }
            return Ok(());
        }
        #[cfg(feature = "dev")]
        Some("--list") => {
            println!("Windows you can stream (pass part of a title):");
            for w in Window::enumerate()? {
                if let Ok(t) = w.title() {
                    if !t.trim().is_empty() {
                        println!("  {t}");
                    }
                }
            }
            return Ok(());
        }
        #[cfg(feature = "dev")]
        Some("--test") => Mode::Test(std::env::args().nth(2)),
        _ => {
            eprintln!("Remote play is part of VN Pathfinder. Turn it on in the app: Settings, Network.");
            std::process::exit(2);
        }
    };
    let (home_title, home_process, open) = match &mode {
        Mode::Serve(pid) => (None, Some(*pid), false),
        #[cfg(feature = "dev")]
        Mode::Test(title) => (title.clone(), None, true),
    };

    // is_screencast: tuned for screen content, keeping detail over motion.
    let source = NativeVideoSource::new(VideoResolution { width: 1920, height: 1080 }, true);
    let stats = capture::Stats::default();
    let last = capture::Last::default();
    let start = Instant::now();
    capture::spawn_repeater(source.clone(), last.clone(), start);

    let director = Arc::new(director::Director::new(home_title, home_process, source.clone(), stats.clone(), last, start));
    let (tx, rx) = mpsc::channel();
    {
        let director = director.clone();
        std::thread::Builder::new().name("director".into()).spawn(move || director.run(rx))?;
    }

    let factory = PeerConnectionFactory::default();
    let track = factory.create_video_track("game", source);
    // Game sound as it is: no voice processing.
    let options = AudioSourceOptions { echo_cancellation: false, noise_suppression: false, auto_gain_control: false };
    let sound = NativeAudioSource::new(options, audio::RATE, audio::CHANNELS, 100);
    audio::spawn(sound.clone(), director.home_pid.clone(), tokio::runtime::Handle::current());
    let audio = factory.create_audio_track("sound", sound);
    let app = Arc::new(App {
        factory,
        track,
        audio,
        director,
        commands: Mutex::new(tx),
        launcher: launcher::Launcher::new(),
        peers: Mutex::new(Vec::new()),
        auth: auth::Auth::default(),
        input: Mutex::new(input::spawn()),
        net: Mutex::new(Net::default()),
        open,
    });

    // A test run has no app to list games, so it shows the app's window.
    if app.open {
        let _ = app.commands.lock().send(director::Cmd::PcView(true));
    }
    let serve_pid = match mode {
        Mode::Serve(pid) => Some(pid),
        #[cfg(feature = "dev")]
        Mode::Test(_) => None,
    };
    let (tls_tx, tls_rx) = tokio::sync::mpsc::unbounded_channel();
    let _ = TLS_ORDERS.set(tls_tx);
    if let Some(pid) = serve_pid {
        control::exit_with(pid, input::release_all);
        // The app's orders, on their own thread; closing stdin ends the host.
        let app = app.clone();
        std::thread::Builder::new().name("orders".into()).spawn(move || {
            control::read_lines(|msg| on_order(&app, msg));
            log::info!("VN Pathfinder closed the link; stopping");
            input::release_all();
            std::process::exit(0);
        })?;
    }

    // Once a second: drop closed connections, tell the app who's connected,
    // and log the capture rate.
    {
        let app = app.clone();
        tokio::spawn(async move {
            let (mut last, mut last_r, mut last_c, mut last_s) = (0, 0, 0, 0);
            let mut told: Option<Vec<String>> = None;
            loop {
                tokio::time::sleep(Duration::from_secs(1)).await;
                let now = stats.frames.load(Ordering::Relaxed);
                let (peers, connected) = {
                    let mut peers = app.peers.lock();
                    peers.retain(|p| match p.pc.connection_state() {
                        PeerConnectionState::Closed | PeerConnectionState::Failed => false,
                        PeerConnectionState::New | PeerConnectionState::Connecting if p.since.elapsed() > CONNECT_WAIT => {
                            p.pc.close();
                            false
                        }
                        _ => true,
                    });
                    let mut connected: Vec<String> = peers
                        .iter()
                        .filter(|p| p.pc.connection_state() == PeerConnectionState::Connected)
                        .map(|p| p.device.clone())
                        .collect::<HashSet<_>>()
                        .into_iter()
                        .collect();
                    connected.sort();
                    (peers.len(), connected)
                };
                if !app.open && told.as_ref() != Some(&connected) {
                    control::send(&control::ToApp::Connected { devices: connected.clone() });
                    told = Some(connected);
                }
                let (r, c, s) = (
                    stats.read_us.load(Ordering::Relaxed),
                    stats.convert_us.load(Ordering::Relaxed),
                    stats.send_us.load(Ordering::Relaxed),
                );
                let n = (now - last).max(1);
                if peers > 0 {
                    log::info!(
                        "capture {} fps at {}x{}, per frame: read {} ms, convert {} ms, send {} ms; {} viewer(s)",
                        now - last,
                        stats.width.load(Ordering::Relaxed),
                        stats.height.load(Ordering::Relaxed),
                        (r - last_r) / n / 1000,
                        (c - last_c) / n / 1000,
                        (s - last_s) / n / 1000,
                        peers
                    );
                }
                (last, last_r, last_c, last_s) = (now, r, c, s);

                // Encoder side, every other second: what it's sending and what limits it.
                if app.open && now % 2 == 0 {
                    let pcs: Vec<PeerConnection> = app.peers.lock().iter().map(|p| p.pc.clone()).collect();
                    for pc in pcs {
                        log_encoder(&pc).await;
                    }
                }
            }
        });
    }

    let router = Router::new()
        .route("/", get(|| async { Html(PAGE) }))
        .route(
            "/newsreader.ttf",
            get(|| async { ([(header::CONTENT_TYPE, "font/ttf"), (header::CACHE_CONTROL, "max-age=604800")], TITLE_FONT) }),
        )
        .route("/manifest.webmanifest", get(|| async { ([(header::CONTENT_TYPE, "application/manifest+json")], MANIFEST) }))
        .route("/icon-192.png", get(|| async { ([(header::CONTENT_TYPE, "image/png"), (header::CACHE_CONTROL, "max-age=604800")], ICON_192) }))
        .route("/icon-maskable-512.png", get(|| async { ([(header::CONTENT_TYPE, "image/png"), (header::CACHE_CONTROL, "max-age=604800")], ICON_MASKABLE) }))
        .route("/icon-512.png", get(|| async { ([(header::CONTENT_TYPE, "image/png"), (header::CACHE_CONTROL, "max-age=604800")], ICON_512) }))
        .route("/time", get(|State(app): State<Arc<App>>| async move { Json(serde_json::json!({ "now": auth::now_ms(), "open": app.open })) }))
        .route("/pair/start", post(pair_start))
        .route("/pair/finish", post(pair_finish))
        .route("/offer", post(offer))
        .layer(middleware::from_fn_with_state(app.clone(), local_only))
        .with_state(app.clone());

    let addr = SocketAddr::from(([0, 0, 0, 0], PORT));
    let listener = match tokio::net::TcpListener::bind(addr).await {
        Ok(l) => l,
        Err(e) => {
            let message = format!("Port {PORT} is in use by another program ({e})");
            if app.open {
                eprintln!("{message}");
            } else {
                control::send(&control::ToApp::Error { message });
            }
            std::process::exit(3);
        }
    };
    let lan = local_ip().map(|ip| ip.to_string());
    if app.open {
        println!("Open on this PC:    http://localhost:{PORT}");
        if let Some(ip) = &lan {
            println!("Open on your phone: http://{ip}:{PORT}");
        }
    } else {
        control::send(&control::ToApp::Ready { port: PORT, lan });
    }
    tokio::spawn(serve_https(router.clone(), tls_rx));
    axum::serve(listener, router.into_make_service_with_connect_info::<SocketAddr>()).await?;
    Ok(())
}

/// Loads a certificate and its key (PEM files) for the HTTPS listener.
fn tls_acceptor(cert: &str, key: &str) -> anyhow::Result<tokio_rustls::TlsAcceptor> {
    use rustls_pki_types::pem::PemObject;
    use rustls_pki_types::{CertificateDer, PrivateKeyDer};
    let certs = CertificateDer::pem_file_iter(cert)?.collect::<Result<Vec<_>, _>>()?;
    let key = PrivateKeyDer::from_pem_file(key)?;
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let config = rustls::ServerConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()?
        .with_no_client_auth()
        .with_single_cert(certs, key)?;
    // HTTP/1.1 only: the Host check reads the Host header, which HTTP/2 doesn't send.
    Ok(tokio_rustls::TlsAcceptor::from(Arc::new(config)))
}

/// The same pages over HTTPS on HTTPS_PORT, from the first certificate the
/// app sends; a later one (renewed) replaces it.
async fn serve_https(router: Router, mut orders: tokio::sync::mpsc::UnboundedReceiver<(String, String)>) {
    let current: Arc<Mutex<Option<tokio_rustls::TlsAcceptor>>> = Arc::new(Mutex::new(None));
    let mut listening = false;
    while let Some((cert, key)) = orders.recv().await {
        match tls_acceptor(&cert, &key) {
            Ok(acceptor) => *current.lock() = Some(acceptor),
            Err(e) => {
                control::send(&control::ToApp::HttpsFailed { message: format!("The certificate couldn't be read ({e})") });
                continue;
            }
        }
        if listening {
            log::info!("HTTPS certificate renewed");
            continue;
        }
        let listener = match tokio::net::TcpListener::bind(SocketAddr::from(([0, 0, 0, 0], HTTPS_PORT))).await {
            Ok(l) => l,
            Err(e) => {
                control::send(&control::ToApp::HttpsFailed { message: format!("Port {HTTPS_PORT} is in use by another program ({e})") });
                continue;
            }
        };
        listening = true;
        log::info!("HTTPS on port {HTTPS_PORT}");
        control::send(&control::ToApp::Https { port: HTTPS_PORT });
        let router = router.clone();
        let current = current.clone();
        tokio::spawn(async move {
            loop {
                let Ok((stream, from)) = listener.accept().await else { continue };
                let Some(acceptor) = current.lock().clone() else { continue };
                let router = router.clone().layer(axum::Extension(ConnectInfo(from)));
                tokio::spawn(async move {
                    // A handshake that never finishes doesn't hold a task forever.
                    let Ok(Ok(tls)) = tokio::time::timeout(Duration::from_secs(10), acceptor.accept(stream)).await else { return };
                    let service = hyper_util::service::TowerToHyperService::new(router);
                    let _ = hyper_util::server::conn::auto::Builder::new(hyper_util::rt::TokioExecutor::new())
                        .http1_only()
                        .serve_connection_with_upgrades(hyper_util::rt::TokioIo::new(tls), service)
                        .await;
                });
            }
        });
    }
}

/// Refuses anything that isn't from this PC, the home network or the tailnet
/// (only this PC and the tailnet with "I use Tailscale"), and anything
/// addressed to a name this PC doesn't have or sent by another site's page.
async fn local_only(
    State(app): State<Arc<App>>,
    ConnectInfo(from): ConnectInfo<SocketAddr>,
    req: Request,
    next: Next,
) -> axum::response::Response {
    let ip = from.ip();
    let (allowed, addressed) = {
        let net = app.net.lock();
        let headers = req.headers();
        let host = headers.get(header::HOST).and_then(|v| v.to_str().ok());
        let origin = headers.get(header::ORIGIN).and_then(|v| v.to_str().ok());
        let allowed = if net.tailscale_only {
            auth::is_tailnet(ip)
        } else {
            auth::is_local(ip) || net.internet.is_some()
        };
        (allowed, auth::host_ok(host, &net.names) && auth::origin_ok(origin, host))
    };
    if !allowed {
        log::warn!("refused a connection from {ip}");
        return StatusCode::FORBIDDEN.into_response();
    }
    if !addressed {
        log::warn!("refused a request from {ip}: not addressed to this PC");
        return (StatusCode::FORBIDDEN, "Open remote play by this PC's address.").into_response();
    }
    next.run(req).await
}

fn on_order(app: &App, msg: control::FromApp) {
    use control::FromApp::*;
    match msg {
        Init { devices } => {
            let map: HashMap<String, Vec<u8>> =
                devices.into_iter().filter_map(|d| hex::decode(&d.key).ok().map(|k| (d.id, k))).collect();
            log::info!("{} paired phone(s)", map.len());
            app.auth.set_devices(map);
        }
        Pair { secret, code, seconds } => {
            log::info!("pairing open for {seconds} s");
            app.auth.open_pairing(secret, code, seconds);
        }
        PairCancel => app.auth.close_pairing(),
        Allow { device } => app.auth.answer(&device, true),
        Deny { device } => app.auth.answer(&device, false),
        Revoke { device } => {
            app.auth.remove_device(&device);
            for p in app.peers.lock().iter().filter(|p| p.device == device) {
                p.pc.close();
            }
            input::cancel(&app.input.lock());
        }
        Network { tailscale_only, names, internet, public_ip } => {
            let internet = if internet { public_ip.and_then(|ip| ip.parse().ok()) } else { None };
            log::info!(
                "{}{}",
                if tailscale_only { "tailnet only" } else { "home network and tailnet" },
                if internet.is_some() && !tailscale_only { ", and the internet through the router" } else { "" }
            );
            *app.net.lock() = Net { tailscale_only, names, internet };
        }
        Game { pids } => {
            let _ = app.commands.lock().send(director::Cmd::Game(pids));
        }
        Tls { cert, key } => {
            if let Some(tx) = TLS_ORDERS.get() {
                let _ = tx.send((cert, key));
            }
        }
        Launcher { pc_view } => {
            let _ = app.commands.lock().send(director::Cmd::PcView(pc_view));
        }
        Library { games, discreet } => {
            let channels = app.director.channels.lock().clone();
            app.launcher.set_library(games, discreet, &channels);
        }
        Feed(msg) => {
            // The app's message, untouched but for the tag serde consumed:
            // fields the host doesn't know of (the app's filter, shelves,
            // tags, total, token) go to the phones as the app wrote them,
            // so new fields need no host change.
            let mut msg = msg;
            msg["t"] = serde_json::json!("feed");
            let channels = app.director.channels.lock().clone();
            app.launcher.set_feed(msg, &channels);
        }
        Page(msg) => {
            // The app's message, untouched but for the tag serde consumed,
            // like the feed: the phones get it as the app wrote it.
            let mut msg = msg;
            msg["t"] = serde_json::json!("page");
            let channels = app.director.channels.lock().clone();
            app.launcher.set_page(msg, &channels);
        }
        Get(msg) => {
            let mut msg = msg;
            msg["t"] = serde_json::json!("get");
            let channels = app.director.channels.lock().clone();
            app.launcher.send_get(msg, &channels);
        }
        Downloads(msg) => {
            let mut msg = msg;
            msg["t"] = serde_json::json!("downloads");
            let channels = app.director.channels.lock().clone();
            app.launcher.set_downloads(msg, &channels);
        }
        Site(msg) => {
            // The window goes to the director, which streams it only while it
            // belongs to the app's own process; the phones get it without it.
            let hwnd = msg.get("hwnd").and_then(|h| h.as_i64()).unwrap_or(0) as isize;
            let open = msg.get("open").and_then(|o| o.as_bool()).unwrap_or(false);
            let _ = app.commands.lock().send(director::Cmd::Site { hwnd, open });
            let mut msg = msg;
            msg["t"] = serde_json::json!("site");
            let channels = app.director.channels.lock().clone();
            app.launcher.set_site(msg, &channels);
        }
        Art { id, path } => app.launcher.art_placed(id, path),
        Launched { id, error } => {
            let channels = app.director.channels.lock().clone();
            app.launcher.launched(&id, error, &channels);
        }
    }
}

fn valid_device(device: &str) -> bool {
    (16..=64).contains(&device.len()) && device.chars().all(|c| c.is_ascii_hexdigit())
}

/// Pairing, first half: the phone's side of the handshake in, the PC's out.
async fn pair_start(State(app): State<Arc<App>>, Json(ask): Json<PairStart>) -> impl IntoResponse {
    let device = ask.device.trim();
    if !valid_device(device) {
        return (StatusCode::BAD_REQUEST, "bad device id").into_response();
    }
    match app.auth.start_pair(device, ask.kind == "qr", ask.t.trim()) {
        auth::StartResult::Answer(s) => Json(serde_json::json!({ "s": s })).into_response(),
        auth::StartResult::Bad => (StatusCode::BAD_REQUEST, "That wasn't a pairing request.").into_response(),
        auth::StartResult::Closed => {
            (StatusCode::GONE, "No pairing is open. On the PC, press Pair a phone first.").into_response()
        }
        auth::StartResult::CalledOff => {
            control::send(&control::ToApp::PairFailed { reason: "too many wrong codes" });
            (StatusCode::FORBIDDEN, "Too many wrong codes. Start pairing again on the PC.").into_response()
        }
    }
}

/// Pairing, second half: the phone confirms it reached the same key, then
/// waits up to two minutes for the user to allow it on the PC. The answer
/// carries the PC's own confirmation, so the phone knows it paired with this
/// PC.
async fn pair_finish(State(app): State<Arc<App>>, Json(ask): Json<PairFinish>) -> impl IntoResponse {
    let device = ask.device.trim();
    let name: String = ask.name.chars().filter(|c| !c.is_control()).take(60).collect();
    if !valid_device(device) {
        return (StatusCode::BAD_REQUEST, "bad device id").into_response();
    }
    match app.auth.finish_pair(device, ask.confirm.trim()) {
        auth::FinishResult::Closed => {
            (StatusCode::GONE, "No pairing is open. On the PC, press Pair a phone first.").into_response()
        }
        auth::FinishResult::Wrong => (StatusCode::FORBIDDEN, "That code isn't right.").into_response(),
        auth::FinishResult::CalledOff => {
            control::send(&control::ToApp::PairFailed { reason: "too many wrong codes" });
            (StatusCode::FORBIDDEN, "Too many wrong codes. Start pairing again on the PC.").into_response()
        }
        auth::FinishResult::Matched(key, pc_confirm) => {
            let answer = app.auth.wait_for_answer(device);
            control::send(&control::ToApp::PairRequest { device, name: &name, key: hex::encode(&key) });
            match tokio::time::timeout(Duration::from_secs(120), answer).await {
                Ok(Ok(true)) => {
                    app.auth.add_device(device.to_string(), key);
                    Json(serde_json::json!({ "ok": true, "confirm": pc_confirm })).into_response()
                }
                Ok(_) => (StatusCode::FORBIDDEN, "Not allowed on the PC.").into_response(),
                Err(_) => {
                    app.auth.answer(device, false);
                    (StatusCode::FORBIDDEN, "Nobody answered on the PC in time.").into_response()
                }
            }
        }
    }
}

/// The handshake: the page sends its offer, we answer with every local address
/// already gathered (no trickle), so one request sets the call up.
async fn offer(State(app): State<Arc<App>>, headers: HeaderMap, body: String) -> impl IntoResponse {
    let signed = match headers.get("x-vnpf-auth").and_then(|h| h.to_str().ok()) {
        Some(h) => app.auth.check(h, "POST", "/offer", &body),
        None => None,
    };
    let (device, key, nonce) = match signed {
        Some(s) => s,
        None if app.open => ("test".to_string(), Vec::new(), String::new()),
        None => return Err((StatusCode::UNAUTHORIZED, "This phone isn't paired, or its pairing was removed.".to_string())),
    };
    let offer: Offer = serde_json::from_str(&body).map_err(|e| (StatusCode::BAD_REQUEST, e.to_string()))?;
    {
        let mut peers = app.peers.lock();
        // One stream per phone: a phone that connects again (a reload) replaces
        // its old connection.
        if !app.open {
            peers.retain(|p| {
                let same = p.device == device;
                if same {
                    p.pc.close();
                }
                !same
            });
        }
        if peers.len() >= MAX_PEERS {
            return Err((StatusCode::SERVICE_UNAVAILABLE, "Too many phones are connected right now.".to_string()));
        }
    }
    match answer(&app, offer, device).await {
        Ok(sdp) => {
            let sig = if key.is_empty() { String::new() } else { hex::encode(auth::mac(&key, &format!("answer\n{nonce}\n{sdp}"))) };
            Ok(Json(Answer { sdp, sig }))
        }
        Err(e) => {
            log::error!("handshake failed: {e:#}");
            Err((StatusCode::INTERNAL_SERVER_ERROR, format!("{e:#}")))
        }
    }
}

async fn answer(app: &App, offer: Offer, device: String) -> anyhow::Result<String> {
    let pc = app.factory.create_peer_connection(RtcConfiguration::default())?;

    let (gathered_tx, gathered_rx) = tokio::sync::oneshot::channel::<()>();
    let gathered_tx = Mutex::new(Some(gathered_tx));
    pc.on_ice_gathering_state_change(Some(Box::new(move |state| {
        if state == IceGatheringState::Complete {
            if let Some(tx) = gathered_tx.lock().take() {
                let _ = tx.send(());
            }
        }
    })));
    {
        let input = Mutex::new(app.input.lock().clone());
        pc.on_connection_state_change(Some(Box::new(move |state| {
            log::info!("viewer: {state:?}");
            if matches!(state, PeerConnectionState::Disconnected | PeerConnectionState::Failed | PeerConnectionState::Closed) {
                input::cancel(&input.lock());
            }
        })));
    }

    let channel: Arc<Mutex<Option<DataChannel>>> = Arc::new(Mutex::new(None));
    {
        let channel = channel.clone();
        let director = app.director.clone();
        let commands = app.commands.lock().clone();
        let input = app.input.lock().clone();
        let launcher = app.launcher.clone();
        pc.on_data_channel(Some(Box::new(move |dc: DataChannel| {
            log::info!("input channel \"{}\" open", dc.label());
            let director = director.clone();
            let commands = Mutex::new(commands.clone());
            let input = Mutex::new(input.clone());
            let hwnd_director = director.clone();
            let launcher = launcher.clone();
            let mine = channel.clone();
            dc.on_message(Some(Box::new(move |buf| {
                let cmd = match serde_json::from_slice::<Control>(buf.data) {
                    Ok(Control::Hello { screen }) => {
                        log::info!("viewer screen: {screen}");
                        Some(director::Cmd::Hello)
                    }
                    Ok(Control::Show { what }) => match what.as_str() {
                        "game" => Some(director::Cmd::Show(true)),
                        "site" => Some(director::Cmd::ShowSite),
                        _ => Some(director::Cmd::Show(false)),
                    },
                    Ok(Control::Launcher) => Some(director::Cmd::Launcher),
                    Ok(Control::Quit) => Some(director::Cmd::Quit),
                    Ok(Control::Close) => Some(director::Cmd::Close),
                    Err(_) => None,
                };
                if let Some(cmd) = cmd {
                    let _ = commands.lock().send(cmd);
                } else if let Ok(msg) = serde_json::from_slice::<launcher::FromPage>(buf.data) {
                    launcher.from_page(msg, &mine);
                } else {
                    input::queue(&input.lock(), hwnd_director.hwnd.load(Ordering::Relaxed), buf.data);
                }
            })));
            *channel.lock() = Some(dc);
            // Only now, so a connection that never opens one leaves nothing behind.
            director.channels.lock().push(channel.clone());
        })));
    }

    pc.set_remote_description(SessionDescription::parse(&offer.sdp, SdpType::Offer)?).await?;

    let sender = pc.add_track(MediaStreamTrack::Video(app.track.clone()), &["game"])?;
    // Its own stream, so the browser doesn't hold the picture to sync it with
    // the sound (Android Chrome froze on the first frame when they shared one).
    pc.add_track(MediaStreamTrack::Audio(app.audio.clone()), &["sound"])?;
    prefer_codec(app, &pc);
    // Keep text sharp: drop frame rate before resolution when the network dips,
    // and cap the frame rate so spare capacity goes to picture quality.
    let mut params = sender.parameters();
    params.set_degradation_preference(DegradationPreference::MaintainResolution);
    let fps: f64 = test_setting("RP_FPS").and_then(|v| v.parse().ok()).unwrap_or(15.0);
    for encoding in params.encodings.iter_mut() {
        encoding.max_framerate = Some(fps);
    }
    if let Err(e) = sender.set_parameters(params) {
        log::warn!("could not set degradation preference: {e}");
    }

    let answer = pc.create_answer(AnswerOptions::default()).await?;
    pc.set_local_description(answer).await?;
    let _ = tokio::time::timeout(Duration::from_secs(3), gathered_rx).await;

    let mut sdp = pc
        .current_local_description()
        .ok_or_else(|| anyhow::anyhow!("no local description"))?
        .to_string();
    // A phone on the internet reaches this PC at the router's public address,
    // on the same ports the router forwards to it. No outside server: the
    // phone's checks arrive through the router and are answered directly.
    let public = app.net.lock().internet;
    if let Some(public) = public {
        let (with_public, ports) = add_public_candidates(&sdp, public, local_ip());
        if !ports.is_empty() {
            control::send(&control::ToApp::MapUdp { ports });
            sdp = with_public;
        }
    }
    app.peers.lock().push(Peer { pc, device, since: Instant::now(), _channel: channel });
    Ok(sdp)
}

/// Adds, for each UDP candidate on this PC's home network address, the same
/// port at the router's public address (as a server-reflexive candidate).
/// Returns the new SDP and the ports to forward.
fn add_public_candidates(sdp: &str, public: std::net::Ipv4Addr, lan: Option<std::net::IpAddr>) -> (String, Vec<u16>) {
    let Some(lan) = lan else { return (sdp.to_string(), Vec::new()) };
    let lan = lan.to_string();
    let mut out = String::with_capacity(sdp.len() + 256);
    let mut ports = Vec::new();
    for line in sdp.split_inclusive('\n') {
        out.push_str(line);
        let l = line.trim_end();
        let Some(rest) = l.strip_prefix("a=candidate:") else { continue };
        // foundation component transport priority address port typ kind ...
        let f: Vec<&str> = rest.split_whitespace().collect();
        if f.len() < 8 || !f[2].eq_ignore_ascii_case("udp") || f[4] != lan || f[7] != "host" {
            continue;
        }
        let Ok(port) = f[5].parse::<u16>() else { continue };
        let priority = f[3].parse::<u32>().unwrap_or(2_000_000_000).saturating_sub(1_000_000);
        out.push_str(&format!(
            "a=candidate:{}9 {} udp {priority} {public} {port} typ srflx raddr {lan} rport {port}\r\n",
            f[0], f[1]
        ));
        if !ports.contains(&port) {
            ports.push(port);
        }
    }
    (out, ports)
}

#[cfg(test)]
mod sdp_tests {
    #[test]
    fn public_candidates() {
        let sdp = "v=0\r\na=candidate:1 1 udp 2122260223 192.168.1.5 50000 typ host generation 0\r\n\
                   a=candidate:2 1 udp 2122194687 172.20.0.1 50001 typ host generation 0\r\n\
                   a=candidate:3 1 tcp 1518280447 192.168.1.5 9 typ host tcptype active\r\n";
        let (out, ports) = super::add_public_candidates(sdp, "203.0.113.7".parse().unwrap(), Some("192.168.1.5".parse().unwrap()));
        assert_eq!(ports, vec![50000]);
        assert!(out.contains("a=candidate:19 1 udp 2121260223 203.0.113.7 50000 typ srflx raddr 192.168.1.5 rport 50000\r\n"));
        assert_eq!(out.matches("srflx").count(), 1);
    }
}

/// Puts the chosen codec (RP_CODEC) first in the video codecs this side offers,
/// so the answer picks it when the browser supports it.
fn prefer_codec(app: &App, pc: &PeerConnection) {
    let want = match test_setting("RP_CODEC").unwrap_or_default().to_ascii_lowercase().as_str() {
        "vp8" => "video/VP8",
        "h264" => "video/H264",
        "av1" => "video/AV1",
        _ => "video/VP9",
    };
    let mut codecs = app.factory.get_rtp_sender_capabilities(MediaType::Video).codecs;
    codecs.sort_by_key(|c| !c.mime_type.eq_ignore_ascii_case(want));
    for t in pc.transceivers() {
        if t.sender().track().is_some_and(|tr| matches!(tr, MediaStreamTrack::Video(_))) {
            if let Err(e) = t.set_codec_preferences(codecs.clone()) {
                log::warn!("could not prefer {want}: {e}");
            }
        }
    }
}

async fn log_encoder(pc: &PeerConnection) {
    let Ok(stats) = pc.get_stats().await else { return };
    for s in stats {
        if let RtcStats::OutboundRtp(o) = s {
            if o.stream.kind != "video" {
                continue;
            }
            let out = &o.outbound;
            let encode_ms = if out.frames_encoded > 0 {
                out.total_encode_time / out.frames_encoded as f64 * 1000.0
            } else {
                0.0
            };
            log::info!(
                "encoder {}: {} fps at {}x{}, {:.1} ms per frame, target {} kbps, limited by {:?}",
                out.encoder_implementation,
                out.frames_per_second,
                out.frame_width,
                out.frame_height,
                encode_ms,
                (out.target_bitrate / 1000.0) as u64,
                out.quality_limitation_reason,
            );
        }
    }
}

/// The address other devices on the network reach this PC at. Connecting a UDP
/// socket sends nothing; it only asks Windows which interface it would use.
fn local_ip() -> Option<std::net::IpAddr> {
    let socket = UdpSocket::bind("0.0.0.0:0").ok()?;
    socket.connect("192.0.2.1:9").ok()?;
    socket.local_addr().ok().map(|a| a.ip())
}

/// A test setting from the environment; development builds only.
fn test_setting(name: &str) -> Option<String> {
    if cfg!(feature = "dev") { std::env::var(name).ok() } else { None }
}
