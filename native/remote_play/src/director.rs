//! Which window is streamed: a game the app started, the app itself ("home",
//! only with PC view on), or nothing while the phone shows its launcher (#77).
//!
//! The app is found by its window title. A game is any window owned by a
//! process the app started (or one those started), so nothing has to tell the
//! host a game is launching. A new game window is followed straight away; when
//! the game's windows are gone the phone goes back to its launcher and nothing
//! is captured. The viewer can switch to the app (with PC view on) and back,
//! ask the game to close, or force-close it.

use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::sync::atomic::{AtomicIsize, AtomicU32, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError};
use std::time::{Duration, Instant};

use libwebrtc::data_channel::{DataChannel, DataChannelState};
use libwebrtc::video_source::native::NativeVideoSource;
use parking_lot::Mutex;
use serde::Serialize;
use windows::Win32::Foundation::{CloseHandle, HWND, LPARAM, RECT, WPARAM};
use windows::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW, TH32CS_SNAPPROCESS,
};
use windows::Win32::System::Threading::{OpenProcess, PROCESS_TERMINATE, TerminateProcess};
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GW_OWNER, GWL_EXSTYLE, GetWindow, GetWindowLongPtrW, GetWindowPlacement, GetWindowRect,
    GetWindowTextW, GetWindowThreadProcessId, IsIconic, IsWindow, IsWindowVisible, PostMessageW, SW_RESTORE, SW_SHOW,
    ShowWindow, WINDOWPLACEMENT, WM_CLOSE, WS_EX_TOOLWINDOW,
};
use windows::core::BOOL;
use windows_capture::window::Window;

use crate::capture::{self, Capture, Last, Stats};

/// What the viewer asked for.
pub enum Cmd {
    /// Show the game (true) or the app (false; only with PC view on).
    Show(bool),
    /// Show the download page (the app's site window).
    ShowSite,
    /// The download page's window on the PC, as the app follows it. Open
    /// with an hwnd: show it at once, unless a game wins over it. Closed
    /// (or an hwnd of 0): stop showing it.
    Site { hwnd: isize, open: bool },
    /// Back to the launcher: stop showing the app. The download page stays
    /// open on the PC; the middle tab then reads "Page" and goes back to it.
    Launcher,
    /// Ask the game to close, as its window's close button does.
    Quit,
    /// Force-close the game.
    Close,
    /// Whether the viewer may switch to the app's own window.
    PcView(bool),
    /// A viewer connected: send everyone the current state.
    Hello,
    /// The game's processes, as the app follows them. The app sees a game
    /// that starts through a stub which exits at once; this host, looking
    /// twice a second, can miss the stub and so the game under it (#72).
    Game(Vec<u32>),
}

/// Sent to the page whenever what's on screen changes.
#[derive(Serialize, Clone, PartialEq)]
struct State {
    t: &'static str,
    /// "game", "site" (the download page), "home" (the app, with PC view),
    /// "launcher" (nothing streamed) or "none" (the app's window isn't open).
    showing: &'static str,
    home: Option<String>,
    game: Option<String>,
    /// The viewer may switch to the app.
    pc_view: bool,
}

#[derive(Clone)]
struct Game {
    hwnd: isize,
    title: String,
    /// The game's processes: the one the app started and everything under it.
    tree: Vec<u32>,
}

pub struct Director {
    home_title: Option<String>,
    /// The app that started the host: its windows are the app's. When unset
    /// (dev test runs), the app is found by its title.
    home_process: Option<u32>,
    source: NativeVideoSource,
    stats: Stats,
    last: Last,
    start: Instant,
    /// The window on screen, which input goes to (0 when none).
    pub hwnd: Arc<AtomicIsize>,
    /// The app's process, whose sound (and its games') is captured (0 when closed).
    pub home_pid: Arc<AtomicU32>,
    /// Every viewer's input channel, for sending the state back.
    pub channels: Mutex<Vec<Arc<Mutex<Option<DataChannel>>>>>,
}

struct Inner {
    want_game: bool,
    /// The viewer asked for the app's window (honoured only with PC view on).
    want_home: bool,
    /// The viewer asked for the download page (the app's site window).
    want_site: bool,
    pc_view: bool,
    capture: Option<Capture>,
    showing: isize,
    home_pid: u32,
    /// Processes started by the app, followed even after their parent exits.
    started: HashSet<u32>,
    /// The game's processes the app last sent.
    from_app: HashSet<u32>,
    game: Option<Game>,
    /// The download page's window, as the app last said (0: none).
    site_hwnd: isize,
    site_open: bool,
    sent: Option<State>,
}

impl Director {
    pub fn new(home_title: Option<String>, home_process: Option<u32>, source: NativeVideoSource, stats: Stats, last: Last, start: Instant) -> Self {
        Self {
            home_title,
            home_process,
            source,
            stats,
            last,
            start,
            hwnd: Arc::new(AtomicIsize::new(0)),
            home_pid: Arc::new(AtomicU32::new(0)),
            channels: Mutex::new(Vec::new()),
        }
    }

    /// Runs forever: checks the windows twice a second, or at once on a command.
    pub fn run(&self, commands: Receiver<Cmd>) {
        let mut inner = Inner {
            want_game: false,
            want_home: false,
            want_site: false,
            pc_view: false,
            capture: None,
            showing: 0,
            home_pid: 0,
            started: HashSet::new(),
            from_app: HashSet::new(),
            game: None,
            site_hwnd: 0,
            site_open: false,
            sent: None,
        };
        loop {
            let mut force_send = false;
            match commands.recv_timeout(Duration::from_millis(500)) {
                Ok(Cmd::Show(game)) => {
                    inner.want_game = game;
                    inner.want_home = !game;
                }
                Ok(Cmd::ShowSite) => {
                    inner.want_site = true;
                    inner.want_game = false;
                    inner.want_home = false;
                }
                Ok(Cmd::Site { hwnd, open }) => {
                    // A new page is shown at once; a game wins over it. Later
                    // news of the same page (it loaded, it moved on) doesn't
                    // bring back a viewer who went to the library.
                    inner.want_site = open && (inner.want_site || !inner.site_open || hwnd != inner.site_hwnd);
                    inner.site_hwnd = hwnd;
                    inner.site_open = open;
                }
                Ok(Cmd::Launcher) => {
                    inner.want_game = false;
                    inner.want_home = false;
                    inner.want_site = false;
                }
                Ok(Cmd::PcView(on)) => {
                    inner.pc_view = on;
                    if !on {
                        inner.want_home = false;
                    }
                }
                Ok(Cmd::Quit) => {
                    if let Some(game) = &inner.game {
                        log::info!("asking {} to close at the viewer's request", game.title);
                        unsafe {
                            let _ = PostMessageW(Some(HWND(game.hwnd as *mut _)), WM_CLOSE, WPARAM(0), LPARAM(0));
                        }
                    }
                }
                Ok(Cmd::Close) => {
                    if let Some(game) = &inner.game {
                        log::info!("closing {} at the viewer's request", game.title);
                        for pid in &game.tree {
                            kill(*pid);
                        }
                    }
                    inner.want_game = false;
                }
                Ok(Cmd::Hello) => force_send = true,
                Ok(Cmd::Game(pids)) => inner.from_app = pids.into_iter().collect(),
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return,
            }
            self.tick(&mut inner, force_send);
        }
    }

    fn tick(&self, inner: &mut Inner, force_send: bool) {
        let windows = top_windows(false);
        // The app may be minimised or hidden in the tray, so look at every window.
        // The download page's window belongs to the app's process too, but it
        // isn't the app itself: never treat it as the home window.
        let site_hwnd = inner.site_hwnd;
        let home = match self.home_process {
            // Its main window: the one titled VN Pathfinder, else its biggest.
            Some(pid) => {
                let mine: Vec<TopWindow> = top_windows(true).into_iter().filter(|w| w.pid == pid && w.hwnd != site_hwnd).collect();
                mine.iter().find(|w| w.title.starts_with("VN Pathfinder")).cloned().or_else(|| mine.into_iter().max_by_key(|w| w.area))
            }
            None => top_windows(true).into_iter().find(|w| self.is_home(&w.title)),
        };

        // Follow the app's processes.
        let procs = processes();
        let home_pid = home.as_ref().map_or(0, |w| w.pid);
        if home_pid != inner.home_pid {
            inner.started.clear();
            inner.home_pid = home_pid;
            self.home_pid.store(home_pid, Ordering::Relaxed);
        }
        if home_pid != 0 {
            let alive: HashSet<u32> = procs.keys().copied().collect();
            inner.started.retain(|p| alive.contains(p));
            inner.started.extend(inner.from_app.iter().filter(|p| alive.contains(p) && **p != home_pid));
            loop {
                let before = inner.started.len();
                for (&pid, &parent) in &procs {
                    if pid != home_pid && (parent == home_pid || inner.started.contains(&parent)) {
                        inner.started.insert(pid);
                    }
                }
                if inner.started.len() == before {
                    break;
                }
            }
        }

        // The game: the biggest window among them.
        let game = windows
            .iter()
            .filter(|w| inner.started.contains(&w.pid))
            .max_by_key(|w| w.area)
            .map(|w| Game { hwnd: w.hwnd, title: w.title.clone(), tree: tree_of(w.pid, &procs, &inner.started) });
        let new_game = match (&inner.game, &game) {
            (None, Some(_)) => true,
            (Some(old), Some(new)) => old.tree.first() != new.tree.first(),
            _ => false,
        };
        if new_game {
            log::info!("game opened: {}", game.as_ref().unwrap().title);
            inner.want_game = true;
        }
        if game.is_none() {
            if inner.game.is_some() {
                log::info!("game closed; back to the launcher");
                inner.want_home = false;
            }
            inner.want_game = false;
        }
        inner.game = game;

        // The download page: the app's own window, streamed like a game.
        // Only while it belongs to the app's process and is still there.
        let site_ok = inner.site_open
            && inner.site_hwnd != 0
            && unsafe { IsWindow(Some(HWND(inner.site_hwnd as *mut _))).as_bool() }
            && {
                let mut pid = 0u32;
                unsafe { GetWindowThreadProcessId(HWND(inner.site_hwnd as *mut _), Some(&mut pid)) };
                pid != 0 && home.as_ref().is_some_and(|h| h.pid == pid)
            };

        let (target, showing) = match (&inner.game, &home) {
            (Some(g), _) if inner.want_game => (g.hwnd, "game"),
            // The download page: a game wins over it; the page wins over
            // the app's window and the launcher.
            _ if site_ok && inner.want_site => (inner.site_hwnd, "site"),
            (_, Some(h)) if inner.want_home && inner.pc_view => (h.hwnd, "home"),
            (_, Some(_)) => (0, "launcher"),
            _ => (0, "none"),
        };
        let viewers = self.viewers();
        let before = self.stats.viewers.swap(viewers as u64, Ordering::Relaxed);
        if before == 0 && viewers > 0 {
            // Frames were skipped while nobody watched; start from a fresh one.
            inner.showing = 0;
        }
        // Windows can't capture a minimised or hidden window, so bring it back
        // while someone is watching.
        if target != 0 && viewers > 0 {
            let hwnd = HWND(target as *mut _);
            unsafe {
                // Minimised: restore (back to maximised if it was). Hidden in the
                // tray: just show it, which keeps its size.
                let how = if IsIconic(hwnd).as_bool() {
                    Some(SW_RESTORE)
                } else if !IsWindowVisible(hwnd).as_bool() {
                    Some(SW_SHOW)
                } else {
                    None
                };
                if let Some(how) = how {
                    log::info!("bringing the streamed window back for the viewer");
                    let _ = ShowWindow(hwnd, how);
                    inner.showing = 0; // capture again from the shown window
                }
            }
        }
        if target != inner.showing || (target != 0 && inner.capture.as_ref().is_some_and(|c| c.is_finished())) {
            self.switch(inner, target);
        }

        let state = State {
            t: "state",
            showing,
            home: home.map(|w| w.title),
            game: inner.game.as_ref().map(|g| g.title.clone()),
            pc_view: inner.pc_view,
        };
        if force_send || inner.sent.as_ref() != Some(&state) {
            self.broadcast(&state);
            inner.sent = Some(state);
        }
    }

    fn is_home(&self, title: &str) -> bool {
        match &self.home_title {
            Some(part) => title.contains(part.as_str()),
            None => title == "VN Pathfinder" || title == "VN Pathfinder Dev",
        }
    }

    fn switch(&self, inner: &mut Inner, target: isize) {
        if let Some(old) = inner.capture.take() {
            let _ = old.stop();
        }
        self.last.clear();
        inner.showing = target;
        self.hwnd.store(target, Ordering::Relaxed);
        if target == 0 {
            log::info!("nothing streamed (launcher)");
            return;
        }
        let window = Window::from_raw_hwnd(target as *mut _);
        log::info!("streaming: {}", window.title().unwrap_or_default());
        match capture::start(window, self.source.clone(), self.stats.clone(), self.last.clone(), self.start) {
            Ok(c) => inner.capture = Some(c),
            Err(e) => log::warn!("{e:#}"),
        }
    }

    fn viewers(&self) -> usize {
        self.channels
            .lock()
            .iter()
            .filter(|c| c.lock().as_ref().is_some_and(|dc| dc.state() == DataChannelState::Open))

            .count()
    }

    fn broadcast(&self, state: &State) {
        let Ok(json) = serde_json::to_vec(state) else { return };
        let mut channels = self.channels.lock();
        // Viewers who disconnected: forget their channels.
        channels.retain(|c| !c.lock().as_ref().is_some_and(|dc| dc.state() == DataChannelState::Closed));
        for channel in channels.iter() {
            if let Some(dc) = channel.lock().as_ref() {
                if dc.state() == DataChannelState::Open {
                    let _ = dc.send(&json, false);
                }
            }
        }
    }
}

#[derive(Clone)]
struct TopWindow {
    hwnd: isize,
    pid: u32,
    title: String,
    area: i64,
}

/// Titled top-level windows. Normally only ones big enough to be a game, on
/// screen or minimised; with `all`, hidden ones too (for finding the app).
///
/// A minimised game still counts: many fullscreen games minimise themselves
/// when they lose focus, and the phone has to be able to switch back to them
/// (the window is restored once it's shown).
fn top_windows(all: bool) -> Vec<TopWindow> {
    struct Out {
        all: bool,
        list: Vec<TopWindow>,
    }
    unsafe extern "system" fn each(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let out = unsafe { &mut *(lparam.0 as *mut Out) };
        unsafe {
            if (!out.all && !IsWindowVisible(hwnd).as_bool())
                || GetWindow(hwnd, GW_OWNER).is_ok_and(|o| !o.is_invalid())
                || (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW.0) != 0
            {
                return true.into();
            }
            let mut buf = [0u16; 256];
            let n = GetWindowTextW(hwnd, &mut buf);
            if n <= 0 {
                return true.into();
            }
            let mut rect = RECT::default();
            // Minimised, a window reports a tiny rectangle off screen: use the
            // size it goes back to.
            let mut placement = WINDOWPLACEMENT { length: std::mem::size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
            if IsIconic(hwnd).as_bool() && GetWindowPlacement(hwnd, &mut placement).is_ok() {
                rect = placement.rcNormalPosition;
            } else {
                let _ = GetWindowRect(hwnd, &mut rect);
            }
            let (w, h) = ((rect.right - rect.left) as i64, (rect.bottom - rect.top) as i64);
            if !out.all && (w < 200 || h < 150) {
                return true.into();
            }
            let mut pid = 0u32;
            GetWindowThreadProcessId(hwnd, Some(&mut pid));
            out.list.push(TopWindow { hwnd: hwnd.0 as isize, pid, title: String::from_utf16_lossy(&buf[..n as usize]), area: w * h });
        }
        true.into()
    }
    let mut out = Out { all, list: Vec::new() };
    unsafe {
        let _ = EnumWindows(Some(each), LPARAM(&mut out as *mut _ as isize));
    }
    out.list
}

/// Every running process and its parent.
pub fn processes() -> HashMap<u32, u32> {
    let mut map = HashMap::new();
    unsafe {
        let Ok(snap) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else { return map };
        let mut entry = PROCESSENTRY32W { dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
        let mut ok = Process32FirstW(snap, &mut entry).is_ok();
        while ok {
            map.insert(entry.th32ProcessID, entry.th32ParentProcessID);
            ok = Process32NextW(snap, &mut entry).is_ok();
        }
        let _ = CloseHandle(snap);
    }
    map
}

/// The process the app started for this window, then everything under it.
fn tree_of(pid: u32, procs: &HashMap<u32, u32>, started: &HashSet<u32>) -> Vec<u32> {
    let mut root = pid;
    while let Some(&parent) = procs.get(&root) {
        if !started.contains(&parent) {
            break;
        }
        root = parent;
    }
    let mut tree = vec![root];
    let mut i = 0;
    while i < tree.len() {
        let p = tree[i];
        tree.extend(procs.iter().filter(|&(c, &par)| par == p && !tree.contains(c)).map(|(&c, _)| c).collect::<Vec<_>>());
        i += 1;
    }
    tree
}

fn kill(pid: u32) {
    unsafe {
        if let Ok(h) = OpenProcess(PROCESS_TERMINATE, false, pid) {
            let _ = TerminateProcess(h, 1);
            let _ = CloseHandle(h);
        }
    }
}

