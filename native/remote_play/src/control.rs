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
//!   {"t":"feed",…}                      the phone launcher's feed of new
//!                                        releases (#82): kept and sent on
//!                                        untouched, whatever fields the app
//!                                        adds (filter, shelves, tags, total,
//!                                        token, …)
//!   {"t":"page","id","loading",           the full page of a card (#82): kept
//!    "sections":[…]}                     and sent on untouched, like the feed
//!   {"t":"get","id","title","version",    the download choices for an id:
//!    "sites":[…],"site","note","warn",   kept and sent on untouched, like
//!    "text","platforms":[…],             the feed, whatever fields the app
//!    "installed":{…}|null,"footer",      adds
//!    "error","loading"}
//!   {"t":"downloads","jobs":[…]}         the download jobs: kept, sent to a
//!                                         phone when it asks for the library,
//!                                         and on as they change
//!   {"t":"site","open":bool,"hwnd":i,     the download page's window on the
//!    "title","host","loading","back",     PC: kept and sent on, minus the
//!    "blocked":<site>|null,"error"}       hwnd, which only the director uses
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
//!   {"t":"feed_wanted"}                      … and the feed of new releases
//!   {"t":"feed_refresh"}                     … wants it refreshed
//!   {"t":"feed_set","change":{…},"token"}    … changed the feed's filter: only
//!                                            what changed, passed on as it came
//!   {"t":"feed_search"}                       … pressed the Feed's search button
//!   {"t":"page","id"}                          … and opened a card's full page
//!   {"t":"get","id",["site"]}                … wants the download choices for
//!                                            an id, or a different site's
//!   {"t":"get_open","id","site","key",       … picked a download: opens that
//!    "keep","view":{"w","h"}}               site's real page in its own window
//!   {"t":"site_do","do":                    … the download page's own buttons
//!    "back|reload|anyway|dismiss|close"}
//!   {"t":"download_do","id","do":           … a download job's buttons
//!    "cancel|yes|no|dismiss"}
//!   {"t":"thread_answer","id","thread",    … answered "Is this your game?" on a
//!    "yes"}                                 card's page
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
    /// The phone launcher's feed of new releases (#82): the whole message,
    /// kept and sent to every phone untouched, so fields the host doesn't
    /// know of — the app's filter, shelves, tags, total, token — need no
    /// host change. A phone asks for it with `feed`, the app refreshes it
    /// with `feed_refresh`, and a phone changes its filter with `feed_set`.
    Feed(serde_json::Value),
    /// The full page of a card (#82): `{"t":"page","id","loading","sections"}`,
    /// kept and sent on untouched, like the feed. The app may answer again
    /// as more sections arrive.
    Page(serde_json::Value),
    /// The download choices for an id: `{"t":"get","id","title","version",…}`,
    /// kept and sent on untouched, like the feed.
    Get(serde_json::Value),
    /// The download jobs: `{"t":"downloads","jobs":[…]}`. Kept, sent to a
    /// phone when it asks for the library, and on as they change.
    Downloads(serde_json::Value),
    /// The download page's window on the PC: `{"t":"site","open","hwnd",…}`.
    /// Kept and sent on untouched, minus the hwnd, which only the director
    /// uses to stream it.
    Site(serde_json::Value),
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
    /// A phone's launcher wants the feed of new releases (#82).
    FeedWanted,
    /// A phone's launcher wants the feed refreshed.
    FeedRefresh,
    /// A phone changed the feed's filter (#82): `change` holds only what
    /// changed, `token` says which change it is. Passed on as it came.
    FeedSet { change: serde_json::Value, token: serde_json::Value },
    /// A phone pressed the Feed's search button (#82). Passed on as it came.
    FeedSearch,
    /// A phone opened a card and wants its full page (#82). Passed on as it
    /// came; the app answers with `page`.
    Page { id: String },
    /// A phone wants the download choices for an id, or another site's
    /// (#82's downloads). Passed on as it came: `{"t":"get","id",["site"]}`.
    Get(serde_json::Value),
    /// A phone picked a download: `{"t":"get_open","id","site","key","keep",
    /// "view":{"w","h"}}`. Passed on as it came; the app opens that site's
    /// real page in its own window.
    GetOpen(serde_json::Value),
    /// The download page's own buttons: `{"t":"site_do","do":"back|reload|
    /// anyway|dismiss|close"}`. Passed on as it came.
    SiteDo(serde_json::Value),
    /// A download job's buttons: `{"t":"download_do","id","do":"cancel|yes|
    /// no|dismiss"}`. Passed on as it came.
    DownloadDo(serde_json::Value),
    /// "Is this your game?" on a card's page: `{"t":"thread_answer","id",
    /// "thread","yes"}`. Passed on as it came.
    ThreadAnswer(serde_json::Value),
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_feed_order() {
        let msg: FromApp = serde_json::from_str(concat!(
            r#"{"t":"feed","releases":[{"id":"feed:ab12","title":"Glass Garden 2","kind":"update"}],"#,
            r#""sites":[{"id":"f95zone","name":"F95Zone"}],"refreshing":false,"offline":false,"off":false,"#,
            r#""refreshed":1764619200000,"problems":["LewdCorner"],"discreet":false,"#,
            r#""shelves":[{"id":"all","label":"All releases"}],"total":7,"token":3,"brand_new":true}"#,
        ))
        .unwrap();
        match msg {
            // The whole message, untouched: fields the host doesn't know of
            // go to the phones as the app wrote them. (serde consumes the
            // tag; main.rs puts it back.)
            FromApp::Feed(v) => {
                assert!(v.get("t").is_none());
                assert_eq!(v["releases"].as_array().map(|r| r.len()), Some(1));
                assert_eq!(v["refreshed"].as_i64(), Some(1764619200000));
                assert_eq!(v["problems"], serde_json::json!(["LewdCorner"]));
                assert_eq!(v["total"], 7);
                assert_eq!(v["token"], 3);
                assert_eq!(v["brand_new"], true);
            }
            _ => panic!("expected a feed order"),
        }
    }

    #[test]
    fn a_bare_feed_order_works() {
        let msg: FromApp = serde_json::from_str(r#"{"t":"feed"}"#).unwrap();
        assert!(matches!(msg, FromApp::Feed(_)));
    }

    #[test]
    fn feed_orders_to_the_app() {
        assert_eq!(serde_json::to_string(&ToApp::FeedWanted).unwrap(), r#"{"t":"feed_wanted"}"#);
        assert_eq!(serde_json::to_string(&ToApp::FeedRefresh).unwrap(), r#"{"t":"feed_refresh"}"#);
    }

    #[test]
    fn a_feed_set_goes_on_as_it_came() {
        let out = serde_json::to_string(&ToApp::FeedSet {
            change: serde_json::json!({ "query": "tide", "any": false }),
            token: serde_json::json!(7),
        })
        .unwrap();
        assert_eq!(out, r#"{"t":"feed_set","change":{"any":false,"query":"tide"},"token":7}"#);
    }

    #[test]
    fn reads_a_page_order() {
        let msg: FromApp = serde_json::from_str(concat!(
            r#"{"t":"page","id":"g1","loading":true,"sections":[{"type":"text","text":"hi"}],"#,
            r#""brand_new":true}"#,
        ))
        .unwrap();
        match msg {
            // Untouched, like the feed: fields the host doesn't know of go on.
            FromApp::Page(v) => {
                assert!(v.get("t").is_none()); // the tag serde consumes; main puts it back
                assert_eq!(v["id"], "g1");
                assert_eq!(v["loading"], true);
                assert_eq!(v["sections"].as_array().map(|s| s.len()), Some(1));
                assert_eq!(v["brand_new"], true);
            }
            _ => panic!("expected a page order"),
        }
    }

    #[test]
    fn pages_and_search_go_to_the_app() {
        assert_eq!(serde_json::to_string(&ToApp::Page { id: "g1".to_string() }).unwrap(), r#"{"t":"page","id":"g1"}"#);
        assert_eq!(serde_json::to_string(&ToApp::FeedSearch).unwrap(), r#"{"t":"feed_search"}"#);
    }

    #[test]
    fn reads_download_orders() {
        let msg: FromApp = serde_json::from_str(r#"{"t":"get","id":"g0","title":"Glass Garden 0","version":"0.5","sites":[{"id":"f95zone","label":"F95Zone"}]}"#).unwrap();
        match msg {
            // The whole message, untouched: the tag serde consumes, main.rs
            // and the launcher put back or serde re-adds.
            FromApp::Get(v) => {
                assert!(v.get("t").is_none());
                assert_eq!(v["id"], "g0");
                assert_eq!(v["version"], "0.5");
                assert_eq!(v["sites"].as_array().map(|s| s.len()), Some(1));
            }
            _ => panic!("expected a get order"),
        }
        let msg: FromApp = serde_json::from_str(r#"{"t":"downloads","jobs":[{"id":1,"title":"Glass Garden 0","status":"Downloading","progress":0.4,"active":true,"cancel":true}]}"#).unwrap();
        match msg {
            FromApp::Downloads(v) => assert_eq!(v["jobs"].as_array().map(|j| j.len()), Some(1)),
            _ => panic!("expected a downloads order"),
        }
        let msg: FromApp = serde_json::from_str(r#"{"t":"site","open":true,"hwnd":42,"title":"t","host":"h","loading":false,"back":true,"blocked":null,"error":""}"#).unwrap();
        match msg {
            FromApp::Site(v) => {
                assert_eq!(v["open"], true);
                assert_eq!(v["hwnd"], 42);
            }
            _ => panic!("expected a site order"),
        }
    }

    #[test]
    fn download_messages_go_on_untouched() {
        // The tag serde re-adds (it writes the tag first, then the fields
        // sorted); the rest goes on exactly as the page wrote it.
        let out = serde_json::to_string(&ToApp::Get(serde_json::json!({ "id": "g0", "site": "azc" }))).unwrap();
        assert_eq!(out, r#"{"t":"get","id":"g0","site":"azc"}"#);
        let out = serde_json::to_string(&ToApp::GetOpen(serde_json::json!({ "id": "g0", "key": "win", "view": { "w": 360, "h": 640 } }))).unwrap();
        assert_eq!(out, r#"{"t":"get_open","id":"g0","key":"win","view":{"h":640,"w":360}}"#);
        let out = serde_json::to_string(&ToApp::SiteDo(serde_json::json!({ "do": "back" }))).unwrap();
        assert_eq!(out, r#"{"t":"site_do","do":"back"}"#);
        let out = serde_json::to_string(&ToApp::DownloadDo(serde_json::json!({ "id": 3, "do": "cancel" }))).unwrap();
        assert_eq!(out, r#"{"t":"download_do","do":"cancel","id":3}"#);
        let out = serde_json::to_string(&ToApp::ThreadAnswer(serde_json::json!({ "id": "g0", "thread": "azc:3", "yes": true }))).unwrap();
        assert_eq!(out, r#"{"t":"thread_answer","id":"g0","thread":"azc:3","yes":true}"#);
    }
}
