//! Input from the phone: messages on the data channel turned into Windows input.
//!
//! Positions arrive as fractions (0..1) of the captured picture, which is the
//! window's visible frame (DWM extended frame bounds), so they map back onto
//! the screen without the phone knowing the PC's resolution.

use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{SyncSender, TrySendError};

use serde::Deserialize;
use windows::Win32::Foundation::{HWND, POINT, RECT};
use windows::Win32::Graphics::Dwm::{DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBD_EVENT_FLAGS, KEYBDINPUT, KEYEVENTF_KEYUP,
    KEYEVENTF_UNICODE, MOUSE_EVENT_FLAGS, MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP,
    MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_WHEEL, MOUSEINPUT, SendInput,
    GetAsyncKeyState, GetKeyState, MAPVK_VK_TO_VSC, MapVirtualKeyW, VIRTUAL_KEY, VK_CAPITAL, VK_RETURN, VK_SHIFT,
    VkKeyScanW,
};
use windows::Win32::UI::WindowsAndMessaging::{
    GA_ROOT, GetAncestor, GetForegroundWindow, GetWindowRect, IsIconic, SW_RESTORE, SetCursorPos,
    SetForegroundWindow, ShowWindow, WindowFromPoint,
};

#[derive(Deserialize, Debug)]
#[serde(tag = "t", rename_all = "lowercase")]
pub enum Msg {
    /// Left click at a point.
    Tap { x: f64, y: f64 },
    /// Right click at a point (Ren'Py opens its menu).
    Right { x: f64, y: f64 },
    /// Moves the cursor to a point without clicking (the trackpad), so
    /// buttons the game lights up under the mouse light up.
    Move { x: f64, y: f64 },
    /// Mouse wheel at a point; positive is up (Ren'Py rolls back on wheel up).
    /// `dy` is in wheel notches and may be fractional, so a page's smooth
    /// drag scrolls one-to-one: 1.0 is one notch (120).
    Wheel { x: f64, y: f64, dy: f64 },
    /// A key by Windows virtual-key code, pressed or released.
    Key { vk: u16, down: bool },
    /// Typed text, for games that ask for a name.
    Text { s: String },
}

/// Most characters one text message types: enough for a name.
const MAX_TEXT: usize = 256;

/// Keys a phone holds down right now, let go if it goes away.
static HELD: Mutex<Vec<u16>> = Mutex::new(Vec::new());

/// Goes up when a phone goes away. Input queued, or being typed, before that
/// is dropped.
static EPOCH: AtomicU64 = AtomicU64::new(0);

pub enum Job {
    Data { hwnd: isize, data: Vec<u8>, epoch: u64 },
    ReleaseAll,
}

/// Input is sent on its own thread, one message at a time, so slow typing
/// never holds up the connection that delivers it.
pub fn spawn() -> SyncSender<Job> {
    let (tx, rx) = std::sync::mpsc::sync_channel::<Job>(64);
    std::thread::Builder::new()
        .name("input".into())
        .spawn(move || {
            for job in rx {
                match job {
                    Job::Data { hwnd, data, epoch } => {
                        if epoch == EPOCH.load(Ordering::SeqCst) {
                            handle(hwnd, &data, epoch);
                        }
                    }
                    Job::ReleaseAll => release_all(),
                }
            }
        })
        .expect("input thread");
    tx
}

/// Queues a message from a phone. Dropped when input arrives faster than it
/// can be sent.
pub fn queue(tx: &SyncSender<Job>, hwnd: isize, data: &[u8]) {
    let job = Job::Data { hwnd, data: data.to_vec(), epoch: EPOCH.load(Ordering::SeqCst) };
    if let Err(TrySendError::Full(_)) = tx.try_send(job) {
        log::warn!("input arriving faster than it can be sent; dropped");
    }
}

/// A phone went away: drop its pending input and let go of any key it held
/// (Skip holds Ctrl, which would otherwise stay down on the PC).
pub fn cancel(tx: &SyncSender<Job>) {
    EPOCH.fetch_add(1, Ordering::SeqCst);
    let _ = tx.send(Job::ReleaseAll);
}

/// Lets go of every key a phone holds. Also called when the host exits.
pub fn release_all() {
    let held = std::mem::take(&mut *HELD.lock().unwrap_or_else(|e| e.into_inner()));
    for vk in held {
        let scan = unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) } as u16;
        send(&[key(VIRTUAL_KEY(vk), scan, KEYEVENTF_KEYUP)]);
    }
}

/// Forgets a held key. True if it was held.
fn unhold(vk: u16) -> bool {
    let mut held = HELD.lock().unwrap_or_else(|e| e.into_inner());
    let was = held.contains(&vk);
    held.retain(|&k| k != vk);
    was
}

fn handle(hwnd: isize, data: &[u8], epoch: u64) {
    let msg = match serde_json::from_slice::<Msg>(data) {
        Ok(m) => m,
        Err(e) => {
            log::debug!("ignored input message: {e}");
            return;
        }
    };
    // Letting go of a held key always goes through, even if the game isn't in
    // front any more: a key left down would stay down for the whole PC.
    if let Msg::Key { vk, down: false } = msg {
        if unhold(vk) {
            let scan = unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) } as u16;
            paced(key(VIRTUAL_KEY(vk), scan, KEYEVENTF_KEYUP));
            return;
        }
    }
    let hwnd = HWND(hwnd as *mut _);
    // Input only ever goes to the game. If Windows won't put it in front, drop
    // the input rather than let it land on whatever window is there instead.
    if !focus(hwnd) {
        log::warn!("the game isn't the front window; input dropped");
        return;
    }
    match msg {
        Msg::Tap { x, y } => click(hwnd, x, y, MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP),
        Msg::Right { x, y } => click(hwnd, x, y, MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP),
        Msg::Move { x, y } => {
            // Quietly: the trackpad sends 30 a second.
            place(hwnd, x, y);
        }
        Msg::Wheel { x, y, dy } => {
            if point_at(hwnd, x, y) {
                send(&[mouse(MOUSEEVENTF_WHEEL, (dy * 120.0).round() as i32)]);
            }
        }
        Msg::Key { vk, down } => {
            if !allowed_key(vk, down) {
                log::warn!("key {vk:#x} isn't sent to the PC");
                return;
            }
            let flags = if down { KEYBD_EVENT_FLAGS(0) } else { KEYEVENTF_KEYUP };
            // Games built on SDL (Ren'Py among them) read the scan code, not the
            // virtual key, so a key sent without one arrives as "unknown".
            let scan = unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) } as u16;
            paced(key(VIRTUAL_KEY(vk), scan, flags));
            if down {
                let mut held = HELD.lock().unwrap_or_else(|e| e.into_inner());
                if !held.contains(&vk) {
                    held.push(vk);
                }
            }
        }
        Msg::Text { s } => {
            let s: String = s.chars().take(MAX_TEXT).collect();
            type_text(&s, epoch);
        }
    }
}

/// The keys the phone may press: what games and the app use. Never the
/// Windows keys, Alt (Alt+Tab, Alt+Esc) or Escape with Ctrl held (Start menu,
/// Task Manager), so input can't leave the streamed window for the rest of
/// the PC.
fn allowed_key(vk: u16, down: bool) -> bool {
    let ok = matches!(vk,
        0x08 | 0x09 | 0x0D | 0x10 | 0x11 | 0x1B | 0x20..=0x28 | 0x2E | 0x30..=0x39 | 0x41..=0x5A | 0x70..=0x7B
        | 0xA0 | 0xA1 | 0xA2 | 0xA3 | 0xBA..=0xC0 | 0xDB..=0xDE);
    // Ctrl as the phone holds it (our own record), or as the PC's keyboard
    // has it right now. GetKeyState would only see this thread's own view,
    // which a worker thread never updates.
    if vk == 0x1B && down {
        let phone_ctrl = HELD.lock().unwrap_or_else(|e| e.into_inner()).iter().any(|k| matches!(k, 0x11 | 0xA2 | 0xA3));
        let pc_ctrl = unsafe { GetAsyncKeyState(0x11) } < 0;
        if phone_ctrl || pc_ctrl {
            return false;
        }
    }
    ok
}

/// Sends one key event, then gives the window a moment. Programs that read
/// the keyboard through Windows' text framework (Windows 11 Notepad, Flutter
/// apps such as VN Pathfinder) look at the key state late, so a burst loses
/// Shift and merges or drops keys. 8 ms still allows about 60 keys a second.
fn paced(input: INPUT) {
    send(&[input]);
    std::thread::sleep(std::time::Duration::from_millis(8));
}

/// Types text. Characters with a key on the PC's keyboard layout go as real
/// key presses (Shift added when needed), which is what games expect. The rest
/// go as Unicode characters. Everything is paced: a Unicode key event's
/// character is read when the window handles it, so a busy window given
/// several at once shows the last one several times. Stops if the phone goes
/// away.
fn type_text(s: &str, epoch: u64) {
    let caps = unsafe { GetKeyState(VK_CAPITAL.0 as i32) } & 1 != 0;
    for ch in s.chars() {
        if EPOCH.load(Ordering::SeqCst) != epoch {
            return;
        }
        let mut units = [0u16; 2];
        let units = ch.encode_utf16(&mut units);
        let scanned = if ch == '\n' { VK_RETURN.0 as i16 } else if units.len() == 1 { unsafe { VkKeyScanW(units[0]) } } else { -1 };
        let (vk, mods) = ((scanned & 0xff) as u16, ((scanned >> 8) & 0xff) as u8);
        // Only plain or Shift keys; Ctrl/Alt combinations (AltGr) go as Unicode.
        if scanned != -1 && mods & !1 == 0 {
            let mut shift = mods & 1 != 0;
            if caps && (0x41..=0x5A).contains(&vk) {
                shift = !shift; // Caps Lock on the PC flips letters
            }
            let scan = unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) } as u16;
            let shift_scan = unsafe { MapVirtualKeyW(VK_SHIFT.0 as u32, MAPVK_VK_TO_VSC) } as u16;
            if shift {
                paced(key(VK_SHIFT, shift_scan, KEYBD_EVENT_FLAGS(0)));
            }
            paced(key(VIRTUAL_KEY(vk), scan, KEYBD_EVENT_FLAGS(0)));
            paced(key(VIRTUAL_KEY(vk), scan, KEYEVENTF_KEYUP));
            if shift {
                paced(key(VK_SHIFT, shift_scan, KEYEVENTF_KEYUP));
            }
        } else {
            for &unit in units.iter() {
                paced(key(VIRTUAL_KEY(0), unit, KEYEVENTF_UNICODE));
                paced(key(VIRTUAL_KEY(0), unit, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP));
            }
        }
    }
}

fn click(hwnd: HWND, x: f64, y: f64, down: MOUSE_EVENT_FLAGS, up: MOUSE_EVENT_FLAGS) {
    if point_at(hwnd, x, y) {
        send(&[mouse(down, 0), mouse(up, 0)]);
    }
}

/// The window's visible frame in screen pixels: what Windows Graphics Capture shows.
fn frame_rect(hwnd: HWND) -> RECT {
    let mut rect = RECT::default();
    let ok = unsafe {
        DwmGetWindowAttribute(
            hwnd,
            DWMWA_EXTENDED_FRAME_BOUNDS,
            &mut rect as *mut RECT as *mut _,
            std::mem::size_of::<RECT>() as u32,
        )
    };
    if ok.is_err() {
        let _ = unsafe { GetWindowRect(hwnd, &mut rect) };
    }
    rect
}

/// Moves the cursor to a point in the game, if the game is what's under it
/// there (no other window on top). Returns whether it did.
fn point_at(hwnd: HWND, x: f64, y: f64) -> bool {
    let placed = place(hwnd, x, y);
    if !placed {
        log::warn!("another window covers the game at that point; input dropped");
    }
    placed
}

/// [point_at] without the warning.
fn place(hwnd: HWND, x: f64, y: f64) -> bool {
    let r = frame_rect(hwnd);
    let px = r.left + ((r.right - r.left) as f64 * x.clamp(0.0, 1.0)).round() as i32;
    let py = r.top + ((r.bottom - r.top) as f64 * y.clamp(0.0, 1.0)).round() as i32;
    let under = unsafe { GetAncestor(WindowFromPoint(POINT { x: px, y: py }), GA_ROOT) };
    if under != hwnd {
        return false;
    }
    unsafe { SetCursorPos(px, py) }.is_ok()
}

/// Puts the game in front. Windows only lets a background program do that
/// right after it sent input, so send a key that means nothing first.
/// Key code 0xE8: unassigned.
const VK_UNASSIGNED: VIRTUAL_KEY = VIRTUAL_KEY(0xE8);

fn focus(hwnd: HWND) -> bool {
    unsafe {
        if GetForegroundWindow() == hwnd {
            return true;
        }
        if IsIconic(hwnd).as_bool() {
            let _ = ShowWindow(hwnd, SW_RESTORE);
        }
        // Any injected input counts, so use a key code Windows leaves
        // unassigned. Alt (the usual trick) opens the window's menu bar, and
        // the keys after it then act as menu shortcuts.
        send(&[key(VK_UNASSIGNED, 0, KEYBD_EVENT_FLAGS(0)), key(VK_UNASSIGNED, 0, KEYEVENTF_KEYUP)]);
        let _ = SetForegroundWindow(hwnd);
        std::thread::sleep(std::time::Duration::from_millis(40));
        GetForegroundWindow() == hwnd
    }
}

fn mouse(flags: MOUSE_EVENT_FLAGS, data: i32) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 {
            mi: MOUSEINPUT { dx: 0, dy: 0, mouseData: data as _, dwFlags: flags, time: 0, dwExtraInfo: 0 },
        },
    }
}

fn key(vk: VIRTUAL_KEY, scan: u16, flags: KEYBD_EVENT_FLAGS) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT { wVk: vk, wScan: scan, dwFlags: flags, time: 0, dwExtraInfo: 0 },
        },
    }
}

fn send(inputs: &[INPUT]) {
    let sent = unsafe { SendInput(inputs, std::mem::size_of::<INPUT>() as i32) };
    if sent as usize != inputs.len() {
        log::warn!("SendInput sent {sent} of {} events", inputs.len());
    }
}
