//! Input from the phone: messages on the data channel turned into Windows input.
//!
//! Positions arrive as fractions (0..1) of the captured picture, which is the
//! window's visible frame (DWM extended frame bounds), so they map back onto
//! the screen without the phone knowing the PC's resolution.

use serde::Deserialize;
use windows::Win32::Foundation::{HWND, POINT, RECT};
use windows::Win32::Graphics::Dwm::{DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBD_EVENT_FLAGS, KEYBDINPUT, KEYEVENTF_KEYUP,
    KEYEVENTF_UNICODE, MOUSE_EVENT_FLAGS, MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP,
    MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_WHEEL, MOUSEINPUT, SendInput,
    MAPVK_VK_TO_VSC, MapVirtualKeyW, VIRTUAL_KEY, VK_MENU,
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
    /// Mouse wheel at a point; positive is up (Ren'Py rolls back on wheel up).
    Wheel { x: f64, y: f64, dy: i32 },
    /// A key by Windows virtual-key code, pressed or released.
    Key { vk: u16, down: bool },
    /// Typed text, for games that ask for a name.
    Text { s: String },
    /// What the viewer is: screen size, pixel ratio, touch, browser. Sent on
    /// connect and when the screen turns; logged for now.
    Hello { screen: serde_json::Value },
}

pub fn handle(hwnd: isize, data: &[u8]) {
    let msg = match serde_json::from_slice::<Msg>(data) {
        Ok(m) => m,
        Err(e) => {
            log::debug!("ignored input message: {e}");
            return;
        }
    };
    if let Msg::Hello { screen } = &msg {
        log::info!("viewer screen: {screen}");
        return;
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
        Msg::Wheel { x, y, dy } => {
            if point_at(hwnd, x, y) {
                send(&[mouse(MOUSEEVENTF_WHEEL, dy * 120)]);
            }
        }
        Msg::Key { vk, down } => {
            let flags = if down { KEYBD_EVENT_FLAGS(0) } else { KEYEVENTF_KEYUP };
            // Games built on SDL (Ren'Py among them) read the scan code, not the
            // virtual key, so a key sent without one arrives as "unknown".
            let scan = unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) } as u16;
            send(&[key(VIRTUAL_KEY(vk), scan, flags)]);
        }
        Msg::Text { s } => {
            let mut inputs = Vec::new();
            for unit in s.encode_utf16() {
                inputs.push(key(VIRTUAL_KEY(0), unit, KEYEVENTF_UNICODE));
                inputs.push(key(VIRTUAL_KEY(0), unit, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP));
            }
            send(&inputs);
        }
        Msg::Hello { .. } => {}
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
    let r = frame_rect(hwnd);
    let px = r.left + ((r.right - r.left) as f64 * x.clamp(0.0, 1.0)).round() as i32;
    let py = r.top + ((r.bottom - r.top) as f64 * y.clamp(0.0, 1.0)).round() as i32;
    let under = unsafe { GetAncestor(WindowFromPoint(POINT { x: px, y: py }), GA_ROOT) };
    if under != hwnd {
        log::warn!("another window covers the game at that point; input dropped");
        return false;
    }
    unsafe { SetCursorPos(px, py) }.is_ok()
}

/// Puts the game in front. Windows only lets a background program do that
/// right after it sent input, so tap Alt first (the usual workaround).
fn focus(hwnd: HWND) -> bool {
    unsafe {
        if GetForegroundWindow() == hwnd {
            return true;
        }
        if IsIconic(hwnd).as_bool() {
            let _ = ShowWindow(hwnd, SW_RESTORE);
        }
        send(&[key(VK_MENU, 0, KEYBD_EVENT_FLAGS(0)), key(VK_MENU, 0, KEYEVENTF_KEYUP)]);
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
