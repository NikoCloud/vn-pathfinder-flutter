import 'package:flutter/widgets.dart';

import 'all_browser.dart';

/// Where a page load is.
enum BrowserLoading { none, loading, completed }

/// One step of a download. The same steps on every system, whichever browser
/// or downloader is behind it.
enum BrowserDownloadState { started, progress, completed, interrupted, restarted }

class BrowserDownload {
  final int id;
  final BrowserDownloadState state;
  final int received;

  /// -1 when the server doesn't say.
  final int total;
  final String url;

  /// The file's final name from the start, even while it's still arriving.
  final String path;
  final String mime;

  /// Why it stopped, for [BrowserDownloadState.interrupted]. The numbers are
  /// WebView2's interrupt reasons, which `downloadStopMessage` explains.
  final int reason;

  const BrowserDownload({
    required this.id,
    required this.state,
    required this.received,
    required this.total,
    required this.url,
    required this.path,
    required this.mime,
    required this.reason,
  });
}

/// A new window or page the browser kept out of sight, or moved into view.
/// [kind] is `shown`, `hidden`, `redirect` or `dropped`.
class BrowserPopup {
  final String kind;
  final String url;
  const BrowserPopup(this.kind, this.url);
}

typedef BrowserHistory = ({bool canGoBack, bool canGoForward});

/// The app's embedded browser, the same to the rest of the app on every
/// system: webview_all, which is WebView2 on Windows, WebKitGTK on Linux and
/// WKWebView on macOS, with the app's own downloader.
///
/// Every browser in the app shares one profile, so a sign-in in one is a
/// sign-in in all of them.
abstract class AppBrowser {
  /// [hidden] is for a browser that's never shown, like the scraper's.
  factory AppBrowser({bool hidden}) = AllBrowser;

  bool get isInitialized;

  /// Starts the page. With [pageSize], in CSS pixels, it's in a window of its
  /// own in that shape (Windows only), hidden until [setWindowVisible].
  Future<void> initialize({Size? pageSize, String windowTitle = ''});

  /// That window's handle.
  int? get window;
  Future<void> setWindowVisible(bool visible);

  /// Someone closed that window.
  Stream<void> get windowClosed;

  /// Nobody is looking at the page any more, but a download may still run.
  /// Its ads go at once, and so does the page, unless the browser itself is
  /// carrying a download or [keepPage] says the page is. Then nothing new
  /// opens, and the page goes when that download ends.
  /// [initialize] starts it again.
  void leave({bool keepPage = false});

  /// A download has been asked for and hasn't been reported as started yet.
  bool get deciding;

  Future<void> dispose();

  Future<void> setBackgroundColor(Color color);
  Future<void> loadUrl(String url);

  /// Runs [script] in the page and returns its value, decoded from JSON
  /// (strings, numbers, bools, lists and maps). Null for undefined.
  Future<dynamic> executeScript(String script);

  Stream<String> get url;
  Stream<BrowserLoading> get loadingState;
  Stream<BrowserHistory> get historyChanged;
  Stream<String> get title;

  Future<void> goBack();
  Future<void> goForward();
  Future<void> reload();

  /// Popups, and pages that would take the view off the [setStayOn] sites,
  /// open in hidden tabs instead. A download one of them starts is still
  /// reported in [downloads].
  Future<void> keepPopupsHidden();
  Future<void> setStayOn(List<String> sites);
  Stream<BrowserPopup> get popups;

  Future<void> setDownloadFolder(String folder);
  Stream<BrowserDownload> get downloads;
  void cancelDownload(int id);
  void pauseDownload(int id);
  void resumeDownload(int id);

  /// The page, for the widget tree.
  Widget view();
}
