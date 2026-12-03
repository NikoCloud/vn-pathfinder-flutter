//! Remote play test build (#49): streams one game window to a browser page
//! over WebRTC and takes taps back. Windows only for now.
//!
//! Usage:
//!   remote_play                 list windows
//!   remote_play "<title part>"  stream the first window whose title contains it

mod capture;
mod input;

use std::net::{SocketAddr, UdpSocket};
use std::sync::Arc;
use std::sync::atomic::Ordering;
use std::time::Duration;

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
use libwebrtc::rtp_parameters::DegradationPreference;
use libwebrtc::session_description::{SdpType, SessionDescription};
use libwebrtc::video_source::VideoResolution;
use libwebrtc::video_source::native::NativeVideoSource;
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
    hwnd: isize,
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

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info,libwebrtc=off")).init();
    // Physical pixels everywhere, so window rectangles and the cursor agree.
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }

    let Some(title) = std::env::args().nth(1) else {
        println!("Windows you can stream (pass part of a title):");
        for w in Window::enumerate()? {
            if let Ok(t) = w.title() {
                if !t.trim().is_empty() {
                    println!("  {t}");
                }
            }
        }
        return Ok(());
    };

    let window = Window::from_contains_name(&title)
        .map_err(|e| anyhow::anyhow!("no window with \"{title}\" in its title: {e}"))?;
    let hwnd = window.as_raw_hwnd() as isize;
    println!("Streaming: {}", window.title().unwrap_or_default());

    // is_screencast: tuned for screen content, keeping detail over motion.
    let source = NativeVideoSource::new(VideoResolution { width: 1920, height: 1080 }, true);
    let stats = capture::Stats::default();
    let _capture = capture::start(window, source.clone(), stats.clone())?;

    let factory = PeerConnectionFactory::default();
    let track = factory.create_video_track("game", source);
    let app = Arc::new(App { factory, track, hwnd, peers: Mutex::new(Vec::new()) });

    // Capture rate once a second, and drop closed connections.
    {
        let app = app.clone();
        tokio::spawn(async move {
            let mut last = 0;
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
                log::info!(
                    "capture {} fps at {}x{}, {} viewer(s)",
                    now - last,
                    stats.width.load(Ordering::Relaxed),
                    stats.height.load(Ordering::Relaxed),
                    peers
                );
                last = now;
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
        let hwnd = app.hwnd;
        pc.on_data_channel(Some(Box::new(move |dc: DataChannel| {
            log::info!("input channel \"{}\" open", dc.label());
            dc.on_message(Some(Box::new(move |buf| input::handle(hwnd, buf.data))));
            *channel.lock() = Some(dc);
        })));
    }

    pc.set_remote_description(SessionDescription::parse(&offer.sdp, SdpType::Offer)?).await?;

    let sender = pc.add_track(MediaStreamTrack::Video(app.track.clone()), &["game"])?;
    // Keep text sharp: drop frame rate before resolution when the network dips.
    let mut params = sender.parameters();
    params.set_degradation_preference(DegradationPreference::MaintainResolution);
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

/// The address other devices on the network reach this PC at. Connecting a UDP
/// socket sends nothing; it only asks Windows which interface it would use.
fn local_ip() -> Option<std::net::IpAddr> {
    let socket = UdpSocket::bind("0.0.0.0:0").ok()?;
    socket.connect("192.0.2.1:9").ok()?;
    socket.local_addr().ok().map(|a| a.ip())
}
