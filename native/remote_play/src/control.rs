//! The host's link to VN Pathfinder: it only runs when the app starts it,
//! takes its orders on stdin and reports on stdout, one JSON object a line.
//! Logs go to stderr.
//!
//! From the app:
//!   {"t":"init","devices":[{"id","key"}]}    paired phones (keys in hex)
//!   {"t":"pair","secret","code","seconds"}   open a pairing
//!   {"t":"pair_cancel"}
//!   {"t":"allow","device"} / {"t":"deny","device"}
//!   {"t":"revoke","device"}                  forget a phone and drop it
//!   {"t":"network","tailscale_only","names",
//!    "internet","public_ip"}                 who may connect, and the PC's
//!                                            own names (its Tailscale name);
//!                                            internet: the router forwards
//!                                            the port, so the internet may too
//!   {"t":"tls","cert","key"}                 PEM files (Tailscale's certificate
//!                                            for this PC's name): also serve
//!                                            HTTPS, on HTTPS_PORT
//!   {"t":"game","pids":[...]}                the game's processes, as the app
//!                                            follows them (empty: none)
//!   {"t":"launcher","pc_view"}               whether phones may switch to the
//!                                            app's own window (#77)
//!   {"t":"library","games":[...],"discreet"} the phone launcher's game list
//!   {"t":"art","id","path"}                  where a game's cover is (null: none)
//!   {"t":"launched","id","error"}            a phone's Play: started, or why not
//! To the app:
//!   {"t":"ready","port","lan"}
//!   {"t":"pair_request","device","name","key"}   waiting for allow or deny
//!   {"t":"pair_failed","reason"}
//!   {"t":"connected","devices":[...]}
//!   {"t":"https","port"} / {"t":"https_failed","message"}
//!   {"t":"map_udp","ports":[...]}            a phone from the internet needs
//!                                            these UDP ports forwarded
//!   {"t":"library_wanted"}                   a phone's launcher wants the list
//!   {"t":"art_wanted","id"}                  ... and this game's cover
//!   {"t":"launch","id"}                      ... and pressed Play on this game
//!   {"t":"error","message"}
//! The host exits when the app closes stdin or exits.

use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use windows::Win32::Foundation::{CloseHandle, WAIT_OBJECT_0};
use windows::Win32::System::Threading::{
    GetCurrentProcessId, INFINITE, OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
    PROCESS_SYNCHRONIZE, QueryFullProcessImageNameW, WaitForSingleObject,
};
use windows::core::PWSTR;

#[derive(Deserialize)]
pub struct DeviceKey {
    pub id: String,
    pub key: String,
}

#[derive(Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum FromApp {
    Init { devices: Vec<DeviceKey> },
    Pair { secret: String, code: String, seconds: u64 },
    PairCancel,
    Allow { device: String },
    Deny { device: String },
    Revoke { device: String },
    Network {
        tailscale_only: bool,
        names: Vec<String>,
        #[serde(default)]
        internet: bool,
        #[serde(default)]
        public_ip: Option<String>,
    },
    Game { pids: Vec<u32> },
    Tls { cert: String, key: String },
    Launcher { pc_view: bool },
    Library {
        games: Vec<serde_json::Value>,
        #[serde(default)]
        discreet: bool,
    },
    Art { id: String, path: Option<String> },
    Launched {
        id: String,
        #[serde(default)]
        error: Option<String>,
    },
}

#[derive(Serialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum ToApp<'a> {
    Ready { port: u16, lan: Option<String> },
    PairRequest { device: &'a str, name: &'a str, key: String },
    PairFailed { reason: &'a str },
    Connected { devices: Vec<String> },
    Https { port: u16 },
    HttpsFailed { message: String },
    MapUdp { ports: Vec<u16> },
    Error { message: String },
    LibraryWanted,
    ArtWanted { id: &'a str },
    Launch { id: &'a str },
}

pub fn send(msg: &ToApp) {
    if let Ok(line) = serde_json::to_string(msg) {
        let mut out = std::io::stdout().lock();
        let _ = writeln!(out, "{line}");
        let _ = out.flush();
    }
}

/// Reads the app's orders until it closes stdin.
pub fn read_lines(mut each: impl FnMut(FromApp)) {
    for line in std::io::stdin().lock().lines() {
        let Ok(line) = line else { break };
        match serde_json::from_str::<FromApp>(&line) {
            Ok(msg) => each(msg),
            Err(e) => log::warn!("ignored order from the app: {e}"),
        }
    }
}

fn image_path(pid: u32) -> Option<PathBuf> {
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(h, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len).is_ok();
        let _ = CloseHandle(h);
        ok.then(|| PathBuf::from(String::from_utf16_lossy(&buf[..len as usize])))
    }
}

fn same_dir(a: &Path, b: &Path) -> bool {
    match (a.parent(), b.parent()) {
        (Some(a), Some(b)) => a.to_string_lossy().eq_ignore_ascii_case(&b.to_string_lossy()),
        _ => false,
    }
}

/// The VN Pathfinder that started this host: its parent process, which must
/// be `vn_pathfinder.exe` from this host's own folder. Anything else (a
/// terminal, another program) gets None, and the host won't run.
pub fn parent_app(procs: &std::collections::HashMap<u32, u32>) -> Option<u32> {
    let me = unsafe { GetCurrentProcessId() };
    let parent = *procs.get(&me)?;
    let path = image_path(parent)?;
    let here = std::env::current_exe().ok()?;
    let name = path.file_name()?.to_string_lossy().to_ascii_lowercase();
    (name == "vn_pathfinder.exe" && same_dir(&path, &here)).then_some(parent)
}

/// Ends this host when the app does, even if it couldn't say so, running
/// [before] first.
pub fn exit_with(pid: u32, before: fn()) {
    std::thread::spawn(move || unsafe {
        if let Ok(h) = OpenProcess(PROCESS_SYNCHRONIZE, false, pid) {
            if WaitForSingleObject(h, INFINITE) == WAIT_OBJECT_0 {
                log::info!("VN Pathfinder closed; stopping");
                before();
                std::process::exit(0);
            }
        }
    });
}
