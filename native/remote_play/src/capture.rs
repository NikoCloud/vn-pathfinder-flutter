//! Window capture: Windows Graphics Capture frames into a WebRTC video source.

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use parking_lot::Mutex;

use libwebrtc::native::yuv_helper;
use libwebrtc::video_frame::{I420Buffer, VideoFrame, VideoRotation};
use libwebrtc::video_source::native::NativeVideoSource;
use windows_capture::capture::{CaptureControl, Context, GraphicsCaptureApiHandler};
use windows_capture::frame::Frame;
use windows_capture::graphics_capture_api::InternalCaptureControl;
use windows_capture::settings::{
    ColorFormat, CursorCaptureSettings, DirtyRegionSettings, DrawBorderSettings,
    MinimumUpdateIntervalSettings, SecondaryWindowSettings, Settings,
};
use windows_capture::window::Window;

type BoxError = Box<dyn std::error::Error + Send + Sync>;

/// Counts frames so the console can show the capture rate.
#[derive(Clone, Default)]
pub struct Stats {
    pub frames: Arc<AtomicU64>,
    pub width: Arc<AtomicU64>,
    pub height: Arc<AtomicU64>,
    /// Time spent per stage, summed in microseconds (read back, convert, hand over).
    pub read_us: Arc<AtomicU64>,
    pub convert_us: Arc<AtomicU64>,
    pub send_us: Arc<AtomicU64>,
    /// Viewers connected; with none, frames are skipped before any work.
    pub viewers: Arc<AtomicU64>,
}

/// The newest frame, so it can be sent again while the window is still.
/// Windows only delivers frames when the picture changes, and a viewer that
/// joins during a still scene needs one to show anything at all.
#[derive(Clone, Default)]
pub struct Last {
    frame: Arc<Mutex<Option<I420Buffer>>>,
    at: Arc<Mutex<Option<Instant>>>,
}

impl Last {
    /// Forget the frame, so a window that closed isn't shown as if still open.
    pub fn clear(&self) {
        *self.frame.lock() = None;
        *self.at.lock() = None;
    }
}

/// How often the last frame is repeated while nothing changes.
const REPEAT_EVERY: Duration = Duration::from_millis(500);

pub struct Sink {
    source: NativeVideoSource,
    stats: Stats,
    last: Last,
    start: Instant,
}

impl GraphicsCaptureApiHandler for Sink {
    type Flags = (NativeVideoSource, Stats, Last, Instant);
    type Error = BoxError;

    fn new(ctx: Context<Self::Flags>) -> Result<Self, Self::Error> {
        let (source, stats, last, start) = ctx.flags;
        Ok(Self { source, stats, last, start })
    }

    fn on_frame_arrived(
        &mut self,
        frame: &mut Frame,
        _control: InternalCaptureControl,
    ) -> Result<(), Self::Error> {
        if self.stats.viewers.load(Ordering::Relaxed) == 0 {
            return Ok(());
        }
        let t0 = Instant::now();
        let mut buffer = frame.buffer()?;
        let t1 = Instant::now();
        let (width, height, pitch) = (buffer.width(), buffer.height(), buffer.row_pitch());
        if width < 2 || height < 2 {
            return Ok(());
        }

        // BGRA bytes are libyuv's "ARGB" (it names formats by the little-endian word).
        let mut i420 = I420Buffer::new(width, height);
        let (stride_y, stride_u, stride_v) = i420.strides();
        let (y, u, v) = i420.data_mut();
        yuv_helper::argb_to_i420(
            buffer.as_raw_buffer(),
            pitch,
            y,
            stride_y,
            u,
            stride_u,
            v,
            stride_v,
            width as i32,
            height as i32,
        );

        let t2 = Instant::now();
        let mut video_frame = VideoFrame::new(VideoRotation::VideoRotation0, i420);
        video_frame.timestamp_us = self.start.elapsed().as_micros() as i64;
        self.source.capture_frame(&video_frame);
        *self.last.frame.lock() = Some(video_frame.buffer);
        *self.last.at.lock() = Some(Instant::now());
        let t3 = Instant::now();
        self.stats.read_us.fetch_add((t1 - t0).as_micros() as u64, Ordering::Relaxed);
        self.stats.convert_us.fetch_add((t2 - t1).as_micros() as u64, Ordering::Relaxed);
        self.stats.send_us.fetch_add((t3 - t2).as_micros() as u64, Ordering::Relaxed);

        self.stats.frames.fetch_add(1, Ordering::Relaxed);
        self.stats.width.store(width as u64, Ordering::Relaxed);
        self.stats.height.store(height as u64, Ordering::Relaxed);
        Ok(())
    }

    fn on_closed(&mut self) -> Result<(), Self::Error> {
        log::info!("the streamed window closed");
        self.last.clear();
        Ok(())
    }
}

pub type Capture = CaptureControl<Sink, BoxError>;

/// Starts capturing `window` on its own thread, feeding `source`. `start` is
/// the stream's clock, shared with the repeater so timestamps keep rising
/// across window switches.
pub fn start(
    window: Window,
    source: NativeVideoSource,
    stats: Stats,
    last: Last,
    start: Instant,
) -> anyhow::Result<Capture> {
    let settings = Settings::new(
        window,
        CursorCaptureSettings::WithoutCursor,
        // No yellow border around the game while it streams.
        DrawBorderSettings::WithoutBorder,
        SecondaryWindowSettings::Default,
        MinimumUpdateIntervalSettings::Default,
        DirtyRegionSettings::Default,
        ColorFormat::Bgra8,
        (source, stats, last, start),
    );
    Sink::start_free_threaded(settings).map_err(|e| anyhow::anyhow!("capture failed to start: {e}"))
}

pub fn spawn_repeater(source: NativeVideoSource, last: Last, start: Instant) {
    std::thread::Builder::new()
        .name("frame-repeat".into())
        .spawn(move || loop {
            std::thread::sleep(REPEAT_EVERY);
            let stale = last.at.lock().is_some_and(|t| t.elapsed() >= REPEAT_EVERY);
            if !stale {
                continue;
            }
            let mut slot = last.frame.lock();
            if let Some(buffer) = slot.take() {
                let mut frame = VideoFrame::new(VideoRotation::VideoRotation0, buffer);
                frame.timestamp_us = start.elapsed().as_micros() as i64;
                source.capture_frame(&frame);
                *slot = Some(frame.buffer);
            }
        })
        .expect("start frame repeat thread");
}
