//! Remote play test build (#49): streams one game window to a browser page
//! over WebRTC and takes taps back. Windows only for now.
//!
//! Usage:
//!   remote_play                 stream VN Pathfinder, and any game it starts
//!   remote_play "<title part>"  the same, with another window as the app
//!   remote_play --list          list windows
//!   remote_play --encoders      list video encoders
//!
//! Test settings (environment variables):
//!   RP_CODEC  vp9 (default), h264, vp8 or av1: the codec this side prefers
//!             (the page's ?codec= decides, since the offer order wins)
//!   RP_FPS    frame rate cap, default 15

mod audio;
mod capture;
mod director;
mod input;

use std::net::{SocketAddr, UdpSocket};
use std::sync::Arc;
use std::sync::atomic::Ordering;
use std::sync::mpsc;
use std::time::{Duration, Instant};

use axum::extract::State;
use axum::http::StatusCode;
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
use windows_capture::window::Window;

const PORT: u16 = 8777;
const PAGE: &str = include_str!("page.html");

struct App {
    factory: PeerConnectionFactory,
    track: RtcVideoTrack,
    audio: RtcAudioTrack,
    director: Arc<director::Director>,
    commands: Mutex<mpsc::Sender<director::Cmd>>,
    /// Connections and their input channels, kept alive while open.
    peers: Mutex<Vec<(PeerConnection, Arc<Mutex<Option<DataChannel>>>)>>,
}

#[derive(Deserialize)]
struct Offer {
    sdp: String,
}

#[derive(Serialize)]
struct Answer {
    sdp: String,
}

/// Page messages that aren't game input.
#[derive(Deserialize)]
#[serde(tag = "t", rename_all = "lowercase")]
enum Control {
    /// What the viewer is: screen size, pixel ratio, touch, browser.
    Hello { screen: serde_json::Value },
    /// Show "game" or "app".
    Show { what: String },
    /// Force-close the game.
    Close,
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info,libwebrtc=off")).init();
    // Physical pixels everywhere, so window rectangles and the cursor agree.
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }

    if std::env::args().nth(1).as_deref() == Some("--encoders") {
        let factory = PeerConnectionFactory::default();
        for backend in VideoEncoderBackend::list_available() {
            println!("{backend:?}: {:?}", factory.video_encoder_codecs(backend));
        }
        return Ok(());
    }

    if std::env::args().nth(1).as_deref() == Some("--list") {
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
    let home_title = std::env::args().nth(1);

    // is_screencast: tuned for screen content, keeping detail over motion.
    let source = NativeVideoSource::new(VideoResolution { width: 1920, height: 1080 }, true);
    let stats = capture::Stats::default();
    let last = capture::Last::default();
    let start = Instant::now();
    capture::spawn_repeater(source.clone(), last.clone(), start);

    let director = Arc::new(director::Director::new(home_title, source.clone(), stats.clone(), last, start));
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
    let app = Arc::new(App { factory, track, audio, director, commands: Mutex::new(tx), peers: Mutex::new(Vec::new()) });

    // Capture rate once a second, and drop closed connections.
    {
        let app = app.clone();
        tokio::spawn(async move {
            let (mut last, mut last_r, mut last_c, mut last_s) = (0, 0, 0, 0);
            loop {
                tokio::time::sleep(Duration::from_secs(1)).await;
                let now = stats.frames.load(Ordering::Relaxed);
                let peers = {
                    let mut peers = app.peers.lock();
                    peers.retain(|(pc, _)| {
                        !matches!(pc.connection_state(), PeerConnectionState::Closed | PeerConnectionState::Failed)
                    });
                    peers.len()
                };
                let (r, c, s) = (
                    stats.read_us.load(Ordering::Relaxed),
                    stats.convert_us.load(Ordering::Relaxed),
                    stats.send_us.load(Ordering::Relaxed),
                );
                let n = (now - last).max(1);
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
                (last, last_r, last_c, last_s) = (now, r, c, s);

                // Encoder side, every other second: what it's sending and what limits it.
                if now % 2 == 0 {
                    let pcs: Vec<PeerConnection> = app.peers.lock().iter().map(|(pc, _)| pc.clone()).collect();
                    for pc in pcs {
                        log_encoder(&pc).await;
                    }
                }
            }
        });
    }

    let router = Router::new()
        .route("/", get(|| async { Html(PAGE) }))
        .route("/offer", post(offer))
        .with_state(app);

    let addr = SocketAddr::from(([0, 0, 0, 0], PORT));
    let listener = tokio::net::TcpListener::bind(addr).await?;
    println!("Open on this PC:    http://localhost:{PORT}");
    if let Some(ip) = local_ip() {
        println!("Open on your phone: http://{ip}:{PORT}");
    }
    axum::serve(listener, router).await?;
    Ok(())
}

/// The handshake: the page sends its offer, we answer with every local address
/// already gathered (no trickle), so one request sets the call up.
async fn offer(State(app): State<Arc<App>>, Json(offer): Json<Offer>) -> impl IntoResponse {
    match answer(&app, offer).await {
        Ok(sdp) => Ok(Json(Answer { sdp })),
        Err(e) => {
            log::error!("handshake failed: {e:#}");
            Err((StatusCode::INTERNAL_SERVER_ERROR, format!("{e:#}")))
        }
    }
}

async fn answer(app: &App, offer: Offer) -> anyhow::Result<String> {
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
    pc.on_connection_state_change(Some(Box::new(|state| log::info!("viewer: {state:?}"))));

    let channel: Arc<Mutex<Option<DataChannel>>> = Arc::new(Mutex::new(None));
    {
        let channel = channel.clone();
        let director = app.director.clone();
        let commands = app.commands.lock().clone();
        app.director.channels.lock().push(channel.clone());
        pc.on_data_channel(Some(Box::new(move |dc: DataChannel| {
            log::info!("input channel \"{}\" open", dc.label());
            let director = director.clone();
            let commands = Mutex::new(commands.clone());
            dc.on_message(Some(Box::new(move |buf| {
                let cmd = match serde_json::from_slice::<Control>(buf.data) {
                    Ok(Control::Hello { screen }) => {
                        log::info!("viewer screen: {screen}");
                        Some(director::Cmd::Hello)
                    }
                    Ok(Control::Show { what }) => Some(director::Cmd::Show(what == "game")),
                    Ok(Control::Close) => Some(director::Cmd::Close),
                    Err(_) => None,
                };
                match cmd {
                    Some(cmd) => {
                        let _ = commands.lock().send(cmd);
                    }
                    None => input::handle(director.hwnd.load(Ordering::Relaxed), buf.data),
                }
            })));
            *channel.lock() = Some(dc);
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
    let fps: f64 = std::env::var("RP_FPS").ok().and_then(|v| v.parse().ok()).unwrap_or(15.0);
    for encoding in params.encodings.iter_mut() {
        encoding.max_framerate = Some(fps);
    }
    if let Err(e) = sender.set_parameters(params) {
        log::warn!("could not set degradation preference: {e}");
    }

    let answer = pc.create_answer(AnswerOptions::default()).await?;
    pc.set_local_description(answer).await?;
    let _ = tokio::time::timeout(Duration::from_secs(3), gathered_rx).await;

    let sdp = pc
        .current_local_description()
        .ok_or_else(|| anyhow::anyhow!("no local description"))?
        .to_string();
    app.peers.lock().push((pc, channel));
    Ok(sdp)
}

/// Puts the chosen codec (RP_CODEC) first in the video codecs this side offers,
/// so the answer picks it when the browser supports it.
fn prefer_codec(app: &App, pc: &PeerConnection) {
    let want = match std::env::var("RP_CODEC").unwrap_or_default().to_ascii_lowercase().as_str() {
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
