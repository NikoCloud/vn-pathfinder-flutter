# Changes from webview_windows 0.4.0

The package has no way to see a download start, and VN Pathfinder needs one to
put a game's archive in the library and follow its progress. WebView2 has the
event, so this copy passes it through.

- `Webview::SetDownloadFolder`, `Webview::CancelDownload`,
  `Webview::PauseDownload`, `Webview::ResumeDownload`, and a
  `DownloadStarting` handler in `windows/webview.cc`. The handler takes ":"
  and control characters out of file names.
- The `setDownloadFolder`, `cancelDownload`, `pauseDownload` and
  `resumeDownload` methods and the `downloadEvent` event in
  `windows/webview_bridge.cc`.
- `WebviewController.downloads`, `setDownloadFolder`, `cancelDownload`,
  `pauseDownload`, `resumeDownload` and the `WebviewDownload` class in
  `lib/src/webview.dart`.

File hosts open ads in new tabs, or send the page to one, when you press their
Download button. So there's a fourth popup policy, `background`: a popup, or a
navigation of the main page to a site not in `setStayOn`, opens in a hidden,
muted tab (a windowed controller from the same environment, never shown) instead
of replacing the page. Downloads in those tabs go through the same handler and
ids as the main view's, and a tab stays open while one of its downloads runs.
Any other hidden tab closes 30 seconds after it opened, and at most six are
open. A popup, or a hidden tab's page, on a stayed-on site moves into the main
view. Each of these is reported as a `popupEvent` (`WebviewController.popups`).

- `WebviewPopupWindowPolicy::Background`, `Webview::SetStayOn`, the hidden-tab
  code (`HandleNewWindow`, `OpenSink`, `AttachSink`, `SweepSinks`) and a
  `NavigationStarting` handler in `windows/webview.cc`; the download handler
  is now `HandleDownloadStarting`, shared with the hidden tabs.
- The `setStayOn` method, policy index 3 and the `popupEvent` event in
  `windows/webview_bridge.cc`.
- `WebviewPopupWindowPolicy.background`, `WebviewController.setStayOn`,
  `popups` and the `WebviewPopupEvent` class in `lib/src/`.

The browser retries a dropped download by itself, resuming if the host allows
it, and each try fires `DownloadStarting` again. So a download with the same
address as one in progress keeps its id and file, and sends a `restarted` event.
Earlier tries stay alive until the download ends, because releasing one silences
the events of the try after it.

The phone launcher shows a site's page by streaming a window (#82), and a
texture inside the app isn't one. So a page can have a borderless window of its
own instead, in the phone's shape and as big as fits the main screen, from the
same environment, so with the same sign-ins. It uses WebView2's windowed
controller, which takes mouse, wheel and keyboard input by itself. Downloads and
popups go through the same code as before.

- `Webview::CreatePageWindow`, `PageWindowProc`, `SetWindowVisible`, the second
  constructor and `WebviewHost::CreateWindowedWebview`; the `initialize`
  method's `width`, `height` and `title`, the `setWindowVisible` method and the
  `windowClosed` event.
- `WebviewController.initialize(pageSize:, windowTitle:)`, `window`,
  `setWindowVisible` and `windowClosed` in `lib/src/webview.dart`.

The upstream package makes one graphics device and keeps it. Windows can take it
away (sleep, a driver update), and the next webview then crashed on a capture
that couldn't be made. It also crashed when the app closed with a webview open,
or still opening.

- `GraphicsContext::IsLost` and `WebviewPlatform::graphics_context`, which makes
  a new device when the last one is gone. Each webview shares ownership of the
  one it was made with.
- `TextureBridge` and its two kinds check what they create, and give no picture
  rather than crash. `CloseCapture` also cleans up a start that failed halfway.
- `WebviewBridge::DetachFromEngine`: closing the app doesn't unregister from an
  engine that has shut down.
- `WebviewHost::alive_`: a webview that arrives after the host is gone is closed.

Those fixes always apply. Otherwise, nothing changes unless a download folder is set, the `background` policy is chosen or a page asks for its own window. Everything else is the upstream
package, under its own licence in `LICENSE`.
