# Changes from webview_all_windows 1.5.6

VN Pathfinder uses `webview_all` on every system. This is its Windows part with
what the app needs and the package doesn't have. `pubspec.yaml` points to it
under `dependency_overrides`. Everything else is the upstream package, under its
own licence in `LICENSE`. The native additions are reached through the package's
own browser channel, in `WindowsHostApi::HandlePageMethod`.

`tool/browser_check.dart` tests all of this against the real browser. Run it
after changing or updating this copy.

**Pages the app allows open untouched.** To ask whether a page may open, the
package cancels the navigation and sends it again as a plain GET. That loses
what a form sends (signing in, a host's "Free download" button) and the
referrer. So the app gives it a list of sites, and only a page outside that rule
is cancelled and asked about. WebView2 sends the request of a cancelled
navigation anyway, which would use up a one-time link, so that request is
answered inside the browser.

- `Webview::SetNavigationRule`, `PassesNavigationRule` and
  `AnswerRefusedNavigations`; `setNavigationRule` in Dart.

**A page in a window of its own.** The phone launcher shows a site's page by
streaming a window (#82), and a texture inside the app isn't one. The window is
borderless, in the phone's shape and as big as fits the main screen, with the
same sign-ins. It uses WebView2's windowed controller, which takes mouse, wheel
and keyboard input by itself. Closing it is reported as `windowCloseRequested`.

- `Webview::CreatePageWindow`, `PageWindowProc`, `SetPageWindowVisible`,
  `WebviewHost::CreatePageWebview` and the `Webview` constructor's
  `page_controller`; `pageSize` and `pageTitle` in
  `WindowsWebViewControllerCreationParams`, `pageWindow` and
  `setPageWindowVisible`.

**Pausing the browser's own downloads.** `Webview::ControlDownload` pauses,
resumes or cancels one. WebView2 calls a paused download interrupted, which the
package took for its end.

**Pages nobody sees.** `Webview::KeepActive` lets a page that's never drawn run
like one on screen instead of as a background tab.

**Crashes.** Windows can take the graphics device away (sleep, a driver update),
and the package keeps the one it made first. `GraphicsContext::IsLost` and
`WebviewPlatform::graphics_context` get a new one, and each webview shares
ownership of the one it was made with. `WebviewBridge` doesn't unregister its
texture from an engine that has shut down.
