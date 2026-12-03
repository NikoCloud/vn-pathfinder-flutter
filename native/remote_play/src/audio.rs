//! Sound: the app's audio and every game it starts, nothing else on the PC.
//!
//! Windows (10 version 2004 and later) can capture one process together with
//! the processes it started, so pointing that at VN Pathfinder covers every
//! game it launches with one capture that never has to switch. Other programs'
//! sound (music players, calls, notifications) isn't included.

use std::collections::VecDeque;
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;

use libwebrtc::audio_frame::AudioFrame;
use libwebrtc::audio_source::native::NativeAudioSource;
use wasapi::{AudioClient, Direction, SampleType, StreamMode, WaveFormat, initialize_mta};

pub const RATE: u32 = 48_000;
pub const CHANNELS: u32 = 2;
/// WebRTC takes audio in 10 ms frames.
const FRAME: usize = (RATE / 100) as usize;

/// Captures the process in `home_pid` (and its children) whenever it's set,
/// starting again when it changes.
pub fn spawn(source: NativeAudioSource, home_pid: Arc<AtomicU32>, runtime: tokio::runtime::Handle) {
    std::thread::Builder::new()
        .name("audio".into())
        .spawn(move || {
            let _ = initialize_mta();
            loop {
                let pid = home_pid.load(Ordering::Relaxed);
                if pid == 0 {
                    std::thread::sleep(Duration::from_millis(500));
                    continue;
                }
                if let Err(e) = capture(pid, &source, &home_pid, &runtime) {
                    log::warn!("sound capture stopped: {e}");
                    std::thread::sleep(Duration::from_secs(2));
                }
            }
        })
        .expect("start audio thread");
}

fn capture(
    pid: u32,
    source: &NativeAudioSource,
    home_pid: &AtomicU32,
    runtime: &tokio::runtime::Handle,
) -> Result<(), Box<dyn std::error::Error>> {
    let format = WaveFormat::new(16, 16, SampleType::Int, RATE as usize, CHANNELS as usize, None);
    let block = format.get_blockalign() as usize;
    let mut client = AudioClient::new_application_loopback_client(pid, true)?;
    client.initialize_client(&format, Direction::Capture, StreamMode::EventsShared { autoconvert: true, buffer_duration_hns: 0 }, None)?;
    let event = client.set_get_eventhandle()?;
    let reader = client.get_audiocaptureclient()?;
    client.start_stream()?;
    log::info!("capturing sound from process {pid} and the games it starts");

    let mut bytes: VecDeque<u8> = VecDeque::new();
    let chunk = FRAME * block;
    while home_pid.load(Ordering::Relaxed) == pid {
        // Nothing arrives while everything is silent, so a timeout is normal.
        let _ = event.wait_for_event(200);
        while reader.get_next_packet_size()?.unwrap_or(0) > 0 {
            reader.read_from_device_to_deque(&mut bytes)?;
        }
        while bytes.len() >= chunk {
            let samples: Vec<i16> = bytes
                .drain(..chunk)
                .collect::<Vec<u8>>()
                .chunks_exact(2)
                .map(|b| i16::from_le_bytes([b[0], b[1]]))
                .collect();
            let frame = AudioFrame {
                data: samples.into(),
                sample_rate: RATE,
                num_channels: CHANNELS,
                samples_per_channel: FRAME as u32,
            };
            let _ = runtime.block_on(source.capture_frame(&frame));
        }
    }
    let _ = client.stop_stream();
    Ok(())
}
