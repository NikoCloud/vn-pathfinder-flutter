# Remote play: options and prior art

Reference list for remote play ([#49](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/49)): every tool, library and project looked at so far, so the choice can be revisited. Researched 2026-12-03 from project pages, changelogs and docs. Nothing here has been tried in code yet; claims marked *to check* came from secondary sources or weren't confirmed.

## Ground rules that filter the list

- **No outside server** in the picture, sound or input path; peer to peer and encrypted on every route (from #49).
- **Open source and cross-platform wherever possible**, because RC1 brings Linux and macOS (NikoCloud, 2026-12-03).
- **Licence.** VN Pathfinder is Apache 2.0.
  - MIT, BSD, Apache: use freely.
  - MPL-2.0 and LGPL: fine to use as a library. Changes to *their* files stay open.
  - GPL and AGPL: **ideas only.** Copying their code would make the whole app GPL. They're still worth reading for how they solved things.
- **The phone needs nothing installed.** A page in its browser.

## Decisions so far

- **Size isn't a deciding factor** (NikoCloud, 2026-12-03). Today's release is 13.1 MB (installer) and 16.1 MB (portable ZIP); a few tens of MB more is fine. The line is around 500 MB.
- **Route: B2, a Rust core with Google's WebRTC** (the LiveKit `libwebrtc` crate) called from Dart through `dart:ffi`, the same way `game_process.dart` and `disk_space.dart` already call Windows. We own capture, audio, input and frame pacing; Google's engine does encoding, Opus audio, connections and encryption. B1 (a small engine where we write encoding and pacing) lost only on effort, once size stopped mattering.
- Keep the WebRTC part behind one small interface (start a session, push a video frame, push audio, send a message), so it can be swapped later without touching capture, audio, input or the phone page.
- Prior art the owner has used: Steam Remote Play (where the idea comes from), Sunshine with Moonlight, and Chrome Remote Desktop. Chrome Remote Desktop is the same shape as this plan: a browser client and a libwebrtc host. Its Linux host runs a separate virtual session instead of showing the real desktop, which is why it feels wrong there; ours should capture the real session through PipeWire.

## Recommendation (first pass, 2026-12-03, before the second review)

Keep the plan in #49: the app captures the game window, encodes it, and sends it over WebRTC to a page it serves itself. Nothing found beats that for "nothing to install on the phone, always encrypted, no outside server".

The open question was *which layer carries it*. The first-pass candidates (route A has since been dropped, see "Second review"):

| Route | What it is | For | Against |
|---|---|---|---|
| **A. Flutter WebRTC package** (`flutter_webrtc` or `medea_flutter_webrtc`) | Google's WebRTC through a Flutter plugin: capture, encode and send in one | Least code; stays in Dart; WebRTC's own window capture uses Windows Graphics Capture | Less control over encoder and latency settings; package desktop maturity *to check* |
| **B. Rust core through `flutter_rust_bridge`** | `scap` capture + an encoder + `str0m` or `webrtc-rs` + `enigo` | Full control, permissive licences, one codebase for all three systems | Most work; we own the encoder and pacing |
| **C. GStreamer** | `d3d11screencapturesrc` (window capture) → hardware encoder → `webrtcsink` | Mature hardware encoding on every system; LGPL | Large runtime to bundle (*size to check*); a second framework to learn |
| **D. libdatachannel + our own capture/encode** | The small C++ WebRTC library OBS uses for WHIP | Small, MPL-2.0, proven in OBS | We write capture and encoding per system |

## Second review (2026-12-03)

A second model reviewed this list against the code. Its findings, checked:

### Confirmed, and they change the plan

- **`medea_flutter_webrtc` rules out Windows 10.** It needs build 20348; consumer Windows 10 ends at 19045. The README promises Windows 10 and 11.
- **`flutter_webrtc` gives no control over frames or per-game audio**, which the points below need. Together these drop route A.
- **Audio was missing from this list.**
  - Capturing only the game's sound (WASAPI process loopback, using the process tree `game_process.dart` already tracks) needs Windows 11 (build 20348+). Windows 10 falls back to all PC sound.
  - macOS: ScreenCaptureKit per app. Linux: the game's PipeWire node.
- **Text clarity.** By default WebRTC lowers resolution when the network dips, which makes dialogue unreadable. Set the track for detail and the encoder to keep resolution and drop frame rate instead. 4:2:0 colour also softens coloured names.
- **HTTPS on the phone matters beyond connecting.** Keeping the screen awake while reading (Screen Wake Lock) needs a secure page too. iPhone Safari also doesn't allow full screen for page elements; Add to Home Screen is the usual way round.
- **Locking Windows (Win+L) stops window capture**, and minimizing the game freezes it. Hiding the game on the PC needs something else (see the curtain below).
- **Ren'Py takes no clicks while not focused.** SDL drops mouse messages sent to a window without focus.
- **Licences:**
  - Wolf and its input library `inputtino`: MIT, so their code can be used.
  - webrtc-streamer: Unlicense.
  - Rubylight and moonlight-web-stream: GPL-3.0, ideas only.
  - `stream_webrtc_flutter` and `rustrtc`: MIT.
  - `scap` MIT, `xcap` Apache-2.0, CrabGrab MIT/Apache.
- **`windows-capture`** (Rust, MIT) is better maintained than `scap` on Windows, and can hide the yellow capture border.
- **OpenH264:** the Cisco terms still require downloading Cisco's binary at run time, not shipping it. Use the system's hardware encoders, or VP8/VP9.
- **Ren'Py extra script folder** (checked in Ren'Py's source): `RENPY_SEARCHPATH` *adds* `::`-separated folders to the search path, on desktop, since Ren'Py 7.2.1. So a helper script kept in the app's own folder can load into a game at launch. It's real in-game control instead of blind clicks: rollback, skip, auto, quick save, and a phone keyboard when the game asks for a name. Games older than 7.2.1, or with custom loaders, fall back to normal clicks.

### Corrected

- **Size:** B2 uses the same Google engine as route A, so it adds about the same (tens of MB). Only B1 is small. Moot now that size isn't a factor.
- **The privacy curtain** (a black window over the PC screen while the game streams from underneath it): `HTTRANSPARENT` only passes clicks to windows of the same thread, so it would block clicks to the game. A click-through curtain needs the `WS_EX_LAYERED | WS_EX_TRANSPARENT` styles. Window capture still sees the game under it.
- **Local HTTPS:** the review proposed the app making its own root certificate authority and installing it on the phone. That key could then fake any website to that phone. If a certificate goes on the phone, it has to be limited to the PC's own address (a name-constrained authority or a single certificate). On iPhone it's several steps, including a Settings toggle. Tailscale's own certificate is the clean answer away from home.

### Unverified, test before relying on them

- **Muting the PC speakers while streaming** by muting the whole output device. Does the stream keep its sound? It also takes over the PC's mute, which has to come back after a crash.
- **"No files in the game folder"** with the Ren'Py helper: Ren'Py may update its cache files in `game/` when extra code loads.
- **WebCodecs and WebTransport on iPhone Safari** (reported as shipping in Safari 26.x). Only matters as a fallback.
- **`webrtc_dart`**, a pure-Dart WebRTC (MIT), as another transport.
- **Virtual-Display-Driver** (MIT) for streaming with the monitor off or at the phone's shape. A power-user add-on at most.

### Later improvements (not for the test build)

- Stop sending frames when the picture hasn't changed. Windows' capture mostly does this already.
- Send a sharp full-colour still image over the data channel once the screen stops changing, then go back to video on the next change.
- Send the current dialogue line as text so the phone can show it at a readable size.

## What the test build must answer

## Hosts and full streaming projects (prior art)

| Project | What it is | Licence | Use for us |
|---|---|---|---|
| **Sunshine** (LizardByte) | The standard open-source game-streaming host for Moonlight | GPL-3.0 | Ideas only: capture, encoders, input, pacing. Set aside as a dependency in #49 |
| **Apollo** | Sunshine fork with a virtual display sized per client | GPL | Ideas only: per-device virtual display |
| **Vibepollo** | Sunshine fork that adds browser WebRTC streaming | GPL (Sunshine-based) | Ideas only; closest to what we're building on the host side |
| **Rubylight** | New Windows host (AMD/NVIDIA), Moonlight protocol plus WebRTC to a browser or TV. Its standalone browser client doesn't send input | *to check* | Read `docs/webrtc.md` for its browser path |
| **Moonlight-Web** (linckosz) | Browser client for Sunshine/Apollo/Wolf, or its own host. C++/Qt engine, WebRTC to the browser with a WebSocket fallback. Claims under 20 ms on Wi-Fi | GPL-3.0 | Ideas only: browser player, input over DataChannels, fallback transport. Several mirrors exist; check which is upstream |
| **moonlight-web-stream** (MrCreativ3001) | Web server that forwards Sunshine to a browser over WebRTC | *to check* | Ideas: signalling over WebSocket, self-signed HTTPS setup |
| **Wolf** (Games on Whales) | Moonlight host for Linux and containers | *to check* | Linux capture ideas |
| **Selkies / selkies-gstreamer** | Linux desktop to browser over WebRTC, GStreamer-based, started at Google | MPL-2.0 | Usable as reference and possibly code; Linux X11 only today |
| **Neko** (m1k1o) | Self-hosted desktop or browser streamed over WebRTC, Go backend (Pion) | Apache-2.0 (per listings) | Reference for a Go/Pion stack and its web player |
| **webrtc-streamer** (mpromonet) | C++ server that streams `window://` or `screen://` captures to a browser over WebRTC, with WHEP | *to check* (believed permissive) | Very close to what we need on Windows; good reference for libwebrtc window capture |
| **RustDesk** | Remote desktop in Rust and Flutter. `libs/scrap` captures (DXGI, X11, PipeWire, CoreGraphics), libvpx and hardware encoders, `libs/enigo` for input | AGPL-3.0 | Ideas only, but the most relevant: Flutter UI over a Rust capture/encode/input core on all three systems |
| **OBS Studio** | Capture and encoding; WHIP (WebRTC) output since 30.0, built on libdatachannel | GPL-2.0+ | Ideas only: window capture per system, encoder setup. Its WHIP plugin shows libdatachannel in production |
| **ALVR** | VR streaming from PC to headset, in Rust | MIT | Ideas: latency and pacing in a Rust pipeline |
| **noVNC / Guacamole** | Remote desktop in the browser (VNC, RDP) | MPL / Apache | A simple fallback model: still images over WebSocket, no video encoding |

## Building blocks

### WebRTC

| Library | Language | Licence | Notes |
|---|---|---|---|
| `flutter_webrtc` | Dart/C++ plugin | MIT | Google's libwebrtc. Desktop window capture through `desktopCapturer` *to check* |
| `medea_flutter_webrtc` | Dart/Rust plugin | MPL-2.0 | `getDisplayMedia` on Windows, macOS and Linux, system audio (Win/mac 0.17.1, Linux PipeWire 0.19.0). Docs say Windows 10 build 20348+ (*to check*: may mean Windows 11 only) and X11 for screen sharing on Linux |
| `stream_webrtc_flutter` | Dart plugin | *to check* | Fork of flutter_webrtc with Windows/Linux work |
| libwebrtc (Google) | C++ | BSD | The engine under most of the above; huge to build ourselves |
| LiveKit `libwebrtc` crate | Rust | Apache-2.0 | Safe Rust bindings with `peer_connection` and `desktop_capturer`; usable without a LiveKit server *to check* |
| libdatachannel | C++17, C API | MPL-2.0 (since 0.18) | Small; media tracks optional. Used by OBS (WHIP) and FFmpeg's WebRTC work |
| `str0m` | Rust | MIT | Sans-I/O: we drive sockets and threads. Used by BitWHIP |
| `webrtc-rs` | Rust | MIT/Apache-2.0 | Port of Pion; says it's early-stage |
| `rustrtc` | Rust | *to check* | Newer; claims less memory than webrtc-rs and Pion (its own benchmarks) |
| Pion | Go | MIT | Mature; would need a Go library alongside the app |
| GStreamer `webrtcbin` / `webrtcsink` | C / Rust | LGPL / MPL | Full pipelines; `webrtcsink` has d3d11 and QSV encoder work |

### Window capture

| Option | Systems | Licence | Notes |
|---|---|---|---|
| Windows Graphics Capture | Windows 10 1903+ | System API | Captures one window even when covered; minimized windows give no frames (*to check*) |
| DXGI Desktop Duplication | Windows | System API | Whole screen, not one window |
| ScreenCaptureKit | macOS 12.3+ | System API | Per window |
| PipeWire via xdg-desktop-portal ScreenCast | Linux (Wayland and X11) | System API | The user picks the window in the system's own dialog |
| `scap` (CapSoftware) | All three | MIT (*to check*) | WGC, ScreenCaptureKit and PipeWire behind one API |
| `xcap` | All three | Apache-2.0 (*to check*) | Screenshots mature, video recording still in progress |
| CrabGrab | Windows, macOS | *to check* | Continuous frame capture for video |
| GStreamer `d3d11screencapturesrc` / `d3d12screencapturesrc` | Windows | LGPL | Window handle plus WGC since 1.24; reports of low frame rates on Windows 11 and wrong HDR colours |
| libwebrtc `desktop_capture` | All three | BSD | What the Flutter WebRTC packages use; WGC on Windows |

### Video encoding

| Option | Notes |
|---|---|
| Hardware: NVENC, AMD AMF, Intel QSV, Media Foundation (Windows), VideoToolbox (macOS), VA-API (Linux) | Lowest latency and CPU; one code path per vendor or system, or through FFmpeg or GStreamer |
| FFmpeg (`libavcodec`) | One API over all hardware encoders. LGPL if built without GPL parts |
| libvpx (VP8/VP9) | BSD, royalty-free. VP8 plays in every browser. RustDesk uses it |
| OpenH264 (Cisco) | BSD. Cisco pays the H.264 royalties **only if** the app downloads Cisco's own binary and shows "OpenH264 Video Codec provided by Cisco Systems, Inc." Building it ourselves moves the royalty to us. Terms dated 2013; *check the current FAQ* |
| AV1 (SVT-AV1, hardware AV1) | Best quality per bit; newer phones decode it; encoding cost high without hardware |

Visual novels are mostly still images with text, so a modest bitrate goes a long way. VP8 or VP9 avoids the H.264 patent question entirely.

### Input (taps back to the game)

| Option | Systems | Licence | Notes |
|---|---|---|---|
| `enigo` | Windows, macOS, Linux | MIT | Solid on Windows, macOS (needs Accessibility permission) and X11. Wayland and libei experimental. RustDesk ships its own copy |
| Windows `SendInput` | Windows | System API | Needs the game window in front |
| macOS `CGEvent` | macOS | System API | Accessibility permission |
| xdg-desktop-portal RemoteDesktop + libei | Linux Wayland | System API | The proper Wayland route: the portal asks the user, libei carries the events. GNOME 46+ and KDE Plasma 6 have it; Hyprland didn't as of the source checked |
| uinput / ydotool | Linux | System / AGPL (ydotool) | Works anywhere but needs device permissions |

Ren'Py games are SDL windows; whether they accept input while not focused is *to check* in the test build.

### Reaching the phone

| Option | Notes |
|---|---|
| Our own web server in the app | Serves the phone page and does the WebRTC handshake; no STUN or TURN needed on the LAN or Tailscale |
| mDNS / DNS-SD | Lets the phone find the PC at home |
| Tailscale | Already in #49. Can also issue a real HTTPS certificate for the PC's `*.ts.net` name, which would solve the HTTPS question below away from home |
| UPnP / NAT-PMP | The guided router option in #49 |
| WHIP / WHEP | Standard HTTP handshakes for WebRTC; worth following so the page stays simple |

### Alternatives to WebRTC in the browser

| Option | For | Against |
|---|---|---|
| WebCodecs + WebTransport | Full control of decode and timing | Client-server, needs HTTPS with a trusted certificate, we own loss handling and sync; Safari support *to check* |
| WebCodecs or Media Source Extensions over a WebSocket | Simple; works where WebRTC is blocked | TCP, so latency climbs on bad Wi-Fi |
| Still images (JPEG/WebP) over a WebSocket | Very simple, suits mostly still visual novels; works over plain HTTP | Poor for animations and video scenes |

Moonlight-Web keeps a WebSocket fallback beside WebRTC for this reason.

The Windows test build is on route B2 and answers these:

1. **iPhone Safari at home.** Over plain HTTP: does it connect if the PC offers its real local addresses plus a dummy data channel? Either way, Wake Lock needs HTTPS, so test a certificate limited to the PC's address, and the Tailscale certificate away from home. Android Chrome is expected to be easier.
2. **Capture:** one game window while covered, with no yellow border, at a steady frame rate.
3. **Audio:** only the game's sound on Windows 11, all sound on Windows 10. Test whether muting the PC's output keeps the stream's sound.
4. **Input:** clicks reaching a Ren'Py game through a click-through curtain while it keeps focus.
5. **The Ren'Py helper** on several real games (Ren'Py 7 and 8, packed `.rpa`): rollback, skip, auto, name prompts. Check which files in the game folder change.
6. **Text clarity** on a phone with resolution held, and frame rate dropped instead.
7. **Latency** from tap to picture on Wi-Fi, and CPU/GPU cost on the PC.
8. **Build:** the Rust toolchain and the prebuilt WebRTC library fitting into `tool/package_windows.ps1`, and the size it adds (for the record).

## Sources

- Moonlight-Web: https://github.com/linckosz/moonlight-web
- Rubylight: https://github.com/RamazanKara/Rubylight
- Vibepollo: https://github.com/Nonary/Vibepollo
- moonlight-web-stream: https://github.com/MrCreativ3001/moonlight-web-stream
- Sunshine: https://github.com/LizardByte/Sunshine
- Selkies: https://github.com/selkies-project/selkies-gstreamer
- Neko: https://github.com/m1k1o/neko
- webrtc-streamer: https://github.com/mpromonet/webrtc-streamer
- RustDesk: https://github.com/rustdesk/rustdesk
- OBS WHIP: https://obsproject.com/kb/whip-streaming-guide, https://github.com/obsproject/obs-studio/pull/7926
- medea_flutter_webrtc: https://pub.dev/packages/medea_flutter_webrtc
- libdatachannel: https://libdatachannel.org/
- str0m: https://docs.rs/str0m
- rustrtc: https://docs.rs/crate/rustrtc/latest
- LiveKit Rust SDKs: https://github.com/livekit/rust-sdks
- scap: https://docs.rs/scap, xcap: https://docs.rs/crate/xcap/latest, CrabGrab: https://docs.rs/crate/crabgrab/latest
- GStreamer d3d11screencapturesrc: https://gstreamer.freedesktop.org/documentation/d3d11/d3d11screencapturesrc.html
- webrtcsink d3d11/QSV: https://gitlab.freedesktop.org/gstreamer/gst-plugins-rs/-/merge_requests/1322
- enigo: https://docs.rs/crate/enigo/latest
- libei portal support: https://gitlab.freedesktop.org/libinput/libei/-/issues/1
- OpenH264 terms: https://en.wikipedia.org/wiki/OpenH264
- WebTransport: https://developer.chrome.com/docs/capabilities/web-apis/webtransport
- WebCodecs, WebTransport and WebRTC: https://webrtchacks.com/webcodecs-webtransport-and-webrtc/
- Safari WebRTC: https://webkit.org/blog/7763/a-closer-look-into-webrtc, https://developer.apple.com/forums/thread/803537

## Test build notes (2026-12-03)

The first Windows test build is in `native/remote_play` (Rust): Windows Graphics Capture → LiveKit `libwebrtc` → a page the PC serves on port 8777, with taps, wheel, keys and text sent back over a data channel. Checked on this PC in a browser: a window streams at full resolution (VP8, 1 ms round trip locally), and a tap plus Enter reached the window.

What it took:

- **Windows path length.** Google's prebuilt headers sit so deep that the default `target` folder in the repo pushes one past 260 characters, and the compiler can't open it. Build with a short `CARGO_TARGET_DIR`: the packaging script uses `.rp-target` in the repo (gitignored). Use the same one by hand, so there's only one build folder.
- **Static C++ runtime.** The prebuilt library uses `/MT`, so the crate builds with `+crt-static` (`native/remote_play/.cargo/config.toml`).
- **Build times on the laptop:** about 16 minutes for a clean build (download plus the C++ bridge), 15–30 seconds after a change. The debug executable is 29 MB.
- **Still windows send no frames.** Windows Graphics Capture only delivers a frame when the picture changes, so a viewer joining a still scene saw nothing. The host now repeats the last frame twice a second while nothing changes.
- **Input is only sent to the game.** Windows won't let a background program bring a window to the front, so the host taps Alt first (the usual workaround), and drops the input if the game still isn't in front or another window covers the spot. Without that, taps landed on whatever window was on top.

### Frame rate and codecs (2026-12-03)

The first phone test (over Tailscale, 72 ms round trip, no loss) showed about 6 fps on Baking With Chocolate's menus. Measured on the laptop (4-core Ryzen 5 3550H, AMD Vega, no NVIDIA):

- **The 6 fps came from the game.** Windows delivered only about 5 frames a second from the game window, in front or not. Ren'Py only redraws when something changes, and those menus have no animation. The host's own work per frame (read back, convert, hand over) is 15–25 ms, and a constantly animating window captures at 40–47 fps.
- **Encoders, uncapped, on a 2364×1360 animated window**, with the viewer decoding on the same laptop:

  | Codec | Encoder | Frames per second | Time per frame |
  |---|---|---|---|
  | VP8 | libvpx (software) | 31–38 | 22–28 ms |
  | VP9 | libvpx (software) | 24–27 | 17–19 ms |
  | H.264 | OpenH264 (software) | 22–24 | 41 ms |

- **Capped at 15 fps, VP9** gives 12–14 fps at full resolution, about 1.6 Mbps, using 9% of the laptop's CPU. VP9 is now the default.
- **The codec is picked by the phone's offer order**, not the PC's answer, so the page puts the wanted codec first (`?codec=vp9|vp8|h264|av1`).
- **Hardware encoding:** Google's WebRTC build only has NVIDIA's encoder on Windows (`--encoders` lists what's available). AMD and Intel would need Windows' Media Foundation encoder feeding pre-encoded frames into the library (`NativeVideoSource::new_encoded`). Not needed for 12–15 fps; worth it later for battery and laptops with weaker CPUs. Software H.264 is OpenH264, which raises the Cisco licence question, so VP9 avoids it.

### Device tests (2026-12-03)

- **iPad (Chrome, which runs on Apple's WebKit like every iPad browser):** connected over plain HTTP through Tailscale on 5G, decoded VP9, and played Baking With Chocolate. Typed text worked from the start.
- **Enter didn't work at first.** Keys were sent as bare virtual-key codes, and SDL (which Ren'Py runs on) reads the scan code, so Enter arrived as an unknown key. Keys now carry their scan code, and Enter then confirmed the name box on the iPad. Text goes in as Unicode characters and never had the problem.
- **Auto and Hide type "a" and "h" while a name box is open**, the same as a real keyboard. Telling the two cases apart needs to know the game's state (the Ren'Py helper).
- **Button layout follows the letterboxing.** The page puts the buttons under the picture or in a rail on each side, whichever leaves the bigger picture: side rails on wide phones in landscape (checked on an Android phone: Enter lands under the right thumb), a scrolling bottom bar in portrait and on the iPad. The page reports its screen size, pixel ratio, touch and browser to the host on connect and on rotation, for choosing the stream size later.
- **Taps stopped working when the game ended.** Taps worked throughout the playthrough. At the end the game returned to its main menu, and from then on nothing could be tapped. The host log shows the game's window closed at that moment, and every tap after it was dropped. The page kept showing the last frame, because the host repeats it for still scenes, so the game looked open. The game itself was still running. Ren'Py draws its quit confirmation inside its own window, so that wasn't it; the likely cause is Ren'Py replacing its window (it can, for example when switching between full screen and a window), which a host tied to one window can't follow.

### Following the app and its games (2026-12-03)

The host now streams VN Pathfinder (the window titled "VN Pathfinder" or "VN Pathfinder Dev") and follows the games it starts, with no change to the app:

- **A game is any window of a process the app started**, or one those started. Processes are followed even after their parent exits (launchers that start the real game and quit). The game's biggest window is the one streamed, so a game that replaces its window is picked up again.
- **A new game window is followed at once**; when the game's windows are all gone, the stream goes back to the app.
- **The page gets the state from the host** (app, game or nothing) over the input channel. It shows App/Game to switch at any time and Close game, which asks first and then ends the game's processes. Ren'Py's buttons (Back, Skip, Auto, Hide) are hidden while the app is on screen, and Skip's held Ctrl is let go on every switch.
- **When nothing is streaming** (the app is closed), the picture is dimmed and the page says it's waiting for VN Pathfinder, so a frozen last frame no longer looks live.
- Checked with a stand-in app window that starts Baking With Chocolate as its child, as the app does: launch followed, switching both ways, Close game ending the game and returning to the app, and the waiting state.

### Sound (2026-12-03)

- **Captured per process tree:** Windows 10 version 2004 and later can capture one process together with the processes it started (`wasapi` crate, MIT, `new_application_loopback_client` with the tree included). The host points it at VN Pathfinder's process, so the app and every game it launches are covered by one capture that never switches, and other programs' sound (music, calls, notifications) stays out.
- **Sent as stereo Opus at up to 128 kbps** on the same call. Browsers offer mono speech by default, so the page asks for stereo and a music bitrate in its offer. Voice processing (echo cancelling, noise suppression, gain control) is off.
- **Sound travels as its own stream, played by its own player.** With sound and picture in one stream, the phone (Android Chrome) showed the first frame and then froze, while frames kept arriving and the fps counter kept moving. The browser holds each frame to line it up with the sound, and that stalled. Desktop Chrome on the PC played the same stream normally. A few milliseconds of drift between voice and picture doesn't matter for these games.
- **Browsers only play sound after a touch**, so the first touch anywhere on the page starts it.
- Checked in a browser on the PC: audio and video arrive, Opus negotiated as two channels. Listening on the phone is the real test. Not done yet: muting the PC's own speakers while streaming.
- **The app minimised or in the tray:** the host now finds VN Pathfinder's window however it's hidden. Windows can't capture a minimised or hidden window, so while a viewer is connected the host brings it back: restored if minimised (back to maximised if it was), shown at its own size if hidden in the tray. Checked on the PC both ways.

### Keyboard and full screen (2026-12-03)

- **Pass-through keyboard** (the Keyboard button), like Chrome Remote Desktop's: the phone's own keyboard opens and every key goes straight to the PC, replacing the old Type dialog (a page dialog, then the phone's text box, then the game). Phone keyboards rarely report single keys (Android reports "unidentified" while it builds words), so the page keeps a hidden text box, compares what it holds after each change, and sends new text as typed and removed characters as Backspace. Autocorrect replacing a word comes out as Backspaces and the new word. Enter, Escape, Tab, arrows, Home, End, Page Up/Down and Delete go through as keys.
- **Text is sent as real key presses** (Shift added when needed), which is what games expect; characters with no key on the PC's layout (emoji, letters from other layouts) go as Unicode characters. Caps Lock on the PC is allowed for.
- **Every key event is paced (8 ms).** Windows 11 Notepad and Flutter apps (VN Pathfinder included) read the keyboard through Windows' text framework, which looks at the key state late: sent in a burst, Shift was lost, Backspaces were dropped, and Unicode characters came out as copies of the last one ("line two" as "oooooooo"). Paced, all of it typed correctly in Notepad, including the Backspace-and-correct sequence. That still allows about 60 keys a second.
- **The focus trick no longer uses Alt.** To bring the game to the front, Windows needs the host to have sent input; tapping Alt (the usual workaround) opens the window's menu bar, and the letters after it acted as menu shortcuts. A key code Windows leaves unassigned (0xE8) does the job without side effects.
- **Full screen stays on once asked for.** The phone drops full screen for a dialog, the keyboard or a turn of the screen; the next touch puts it back. The Full screen button turns it off.
- Not yet tried on a phone: the keyboard with Gboard's word suggestions, and full screen coming back.
- **Disconnect and Connect.** Disconnect closes the call and stops the page retrying; the tab stays open on a still "Not connected" screen, and Connect starts a new call. The host forgets a viewer's input channel once it closes.
- **No work while nobody watches.** With no viewer connected, the host skips frames before reading them back (VN Pathfinder's own animation was costing about a quarter of a CPU core for nothing), and captures afresh when someone connects.

### Controls layout (2026-12-03, after the first phone session)

- **Only the game's own buttons stay on screen:** Back and Enter (bigger, highlighted, on opposite sides: Back on the left, Enter on the right), plus Skip, Hide and Menu. In landscape they sit in a rail on each side (Skip, Back, Hide on the left; Menu, Enter on the right); in portrait in one bar, Back first and Enter last. While the app is on screen there are no buttons at all and the picture gets the whole screen.
- **Everything else is in a drawer** behind a small tab at the top of the picture, like Chrome Remote Desktop's: switching between the app and the game, Keyboard, Auto-forward, Stats (now off by default), Full screen, Disconnect and Close game. Two columns on short screens so it all fits in landscape.
- **The Keyboard button follows the phone's keyboard.** Android's own "hide keyboard" key closes the keyboard but leaves the hidden input focused, so the button stayed lit. The page now watches the visible height: once the keyboard has opened and then gone, it lets go of the input.
- **The layout holds still while the keyboard is open.** The keyboard changes the page's height, which could flip the buttons between rails and bar; that's the likeliest reason the keyboard flashed and closed the first time it was opened in full screen. Not confirmed on the phone yet.
- Seen on the phone: with the keyboard open in full screen, Android scrolls the picture up so the line being typed stays visible.
