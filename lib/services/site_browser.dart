import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'browser/app_browser.dart';
import 'in_page_downloads.dart';
import 'redirect_guard.dart';

/// The visible in-app browser the Get flow opens. The page in it is the site's
/// own: nothing is filled in, clicked or skipped, and whatever a site or host
/// asks of a visitor is for the person at the keyboard. All this adds is that a
/// download lands in the library and can be followed.
///
/// It shares its sign-ins with the rest of the app, because every browser in
/// the app uses one profile. After the panel closes its page and ads go, and
/// downloads carry on without them.
class SiteBrowser extends ChangeNotifier {
  SiteBrowser({this.savesInPage = isMegaSite});

  /// Whether a site downloads inside its page instead of through the browser.
  final bool Function(String site) savesInPage;

  AppBrowser? _controller;
  StreamSubscription? _urlSub, _loadingSub, _downloadSub, _historySub, _titleSub, _popupSub, _closedSub;
  List<String> _stayOn = const [];

  String url = '';
  bool loading = false;
  bool canGoBack = false;
  bool canGoForward = false;

  /// Set when the browser can't be started, so the panel can say so.
  String? error;

  final _guard = RedirectGuard();

  /// A page the guard stopped the browser from going to, for the panel's
  /// "Go there anyway". Null when nothing was stopped.
  String? get blocked => _guard.blocked;

  String _downloadFolder = '';
  final _reported = <String>{};

  /// The page in view while it's one that downloads by itself, and earlier
  /// ones still at it.
  _PageWatch? _inPage;
  final _parked = <_PageWatch>[];
  var _nextInPageId = -1;

  /// Called when a page that was downloading by itself is done.
  void Function()? onIdle;

  final _downloads = StreamController<BrowserDownload>.broadcast();
  Stream<BrowserDownload> get downloads => _downloads.stream;

  AppBrowser? get controller => _controller;

  /// The page's own window, while it's on screen (see [open]'s pageSize).
  int? get window => _shown ? _controller?.window : null;
  bool _shown = false;

  /// Called when someone at the PC closes that window.
  void Function()? onWindowClosed;

  /// Takes the page's own window off the screen. Downloads carry on.
  void hideWindow() {
    if (!_shown) return;
    _shown = false;
    unawaited(_controller?.setWindowVisible(false) ?? Future<void>.value());
    notifyListeners();
  }

  /// Goes to [address]. With [pageSize], in CSS pixels, the page is in a
  /// window of its own of that shape, not in the app.
  Future<void> open(String address, {required String downloadFolder, Size? pageSize}) async {
    error = null;
    url = address;
    _guard.reset(address);
    _downloadFolder = downloadFolder;
    _park();
    _inPage?.stop();
    _inPage = null;
    notifyListeners();
    try {
      var c = _controller;
      if (c == null) {
        c = AppBrowser();
        await c.initialize(pageSize: pageSize, windowTitle: 'Download page');
        _closedSub = c.windowClosed.listen((_) => onWindowClosed?.call());
        await c.setBackgroundColor(const Color(0xFFFFFFFF));
        // Ads that open in a new tab, or in place of the host's page, go to
        // hidden tabs; a download one of them starts still lands here.
        await c.keepPopupsHidden();
        _popupSub = c.popups.listen(_onPopup);
        _urlSub = c.url.listen((u) {
          url = u;
          final back = _guard.onUrl(u);
          if (back != null) {
            debugPrint('Site browser: sent back from $u');
            _controller?.loadUrl(back);
          }
          _syncStayOn();
          if (savesInPage(siteOf(u))) _watchPage();
          notifyListeners();
        });
        _loadingSub = c.loadingState.listen((s) {
          loading = s == BrowserLoading.loading;
          notifyListeners();
        });
        _historySub = c.historyChanged.listen((h) {
          canGoBack = h.canGoBack;
          canGoForward = h.canGoForward;
          notifyListeners();
        });
        _titleSub = c.title.listen((_) {});
        _downloadSub = c.downloads.listen((d) {
          if (d.state == BrowserDownloadState.started && _guard.blocked != null) {
            // The page kept out of sight was the file itself.
            _guard.blocked = null;
            notifyListeners();
          }
          _reported.add(p.normalize(d.path).toLowerCase());
          _downloads.add(d);
        });
        _controller = c;
      } else {
        // Its page may have gone while a download carried on.
        await c.initialize(pageSize: pageSize, windowTitle: 'Download page');
      }
      await c.setDownloadFolder(downloadFolder);
      await _syncStayOn();
      await c.loadUrl(address);
      if (c.window != null) {
        // Unless it was shut down while the page was opening.
        if (_controller != c) return;
        _shown = true;
        await c.setWindowVisible(true);
      }
    } catch (e) {
      debugPrint('Site browser: $e');
      error = Platform.isWindows
          ? 'The in-app browser could not start. Is the WebView2 Runtime installed?'
          : 'The in-app browser could not start. Is WebKitGTK (webkit2gtk-4.1) installed?';
    }
    notifyListeners();
  }

  /// "Go there anyway": follows the page the guard stopped.
  void goAnyway() {
    final target = _guard.blocked;
    if (target == null) return;
    _guard.allow(target);
    _syncStayOn().then((_) => _controller?.loadUrl(target));
    notifyListeners();
  }

  /// Tells the browser which sites to keep to, when that changed.
  Future<void> _syncStayOn() async {
    final sites = _guard.stayOn;
    if (sites.length == _stayOn.length && sites.every(_stayOn.contains)) return;
    _stayOn = sites;
    await _controller?.setStayOn(sites);
  }

  void _onPopup(BrowserPopup e) {
    debugPrint('Site browser: popup ${e.kind} ${e.url}');
    if (e.kind == 'redirect') {
      _guard.stopped(e.url);
      notifyListeners();
    }
  }

  void dismissBlocked() {
    _guard.blocked = null;
    notifyListeners();
  }

  /// Mega saves files from inside its page, which the browser doesn't report
  /// as a download (#47), so its page and the download folder are watched.
  void _watchPage() {
    final c = _controller;
    if (_inPage != null || c == null || _downloadFolder.isEmpty) return;
    _inPage = _PageWatch(
      c,
      InPageDownloads(_downloadFolder,
          report: _downloads.add, nextId: () => _nextInPageId--, reported: _reported),
      onQuiet: _onQuiet,
    );
  }

  /// A page that was downloading by itself has nothing left to do.
  void _onQuiet(_PageWatch w) {
    if (_parked.remove(w)) unawaited(w.end());
    onIdle?.call();
  }

  /// Lets a page that's downloading by itself carry on out of sight, so the
  /// next page gets a browser of its own.
  void _park() {
    final w = _inPage, c = _controller;
    if (w == null || c == null || !w.busy) return;
    for (final sub in [_urlSub, _loadingSub, _historySub, _titleSub, _popupSub, _closedSub]) {
      unawaited(sub?.cancel() ?? Future<void>.value());
    }
    w.downloads = _downloadSub;
    _downloadSub = null;
    if (_shown) unawaited(c.setWindowVisible(false));
    _shown = false;
    c.leave(keepPage: true);
    _parked.add(w);
    _inPage = null;
    _controller = null;
    _stayOn = const [];
  }

  void back() => _controller?.goBack();
  void forward() => _controller?.goForward();
  void reload() => _controller?.reload();
  void cancelDownload(int id) {
    if (id >= 0) {
      _controller?.cancelDownload(id);
      for (final w in _parked) {
        w.browser.cancelDownload(id);
      }
      return;
    }
    for (final w in [?_inPage, ..._parked]) {
      if (w.files.has(id)) unawaited(w.cancel(id));
    }
  }

  void pauseDownload(int id) => _controller?.pauseDownload(id);
  void resumeDownload(int id) => _controller?.resumeDownload(id);

  /// A download was asked for and hasn't shown up in [downloads] yet, or a page
  /// is downloading by itself.
  bool get deciding => (_controller?.deciding ?? false) || (_inPage?.busy ?? false) || _parked.isNotEmpty;

  /// Nobody is looking any more: the page and its ads go, and downloads carry
  /// on. One that's downloading by itself, as Mega's does, stays until then.
  void leave() => _controller?.leave(keepPage: _inPage?.busy ?? false);

  Future<void> shutDown() async {
    final c = _controller;
    _controller = null;
    _inPage?.stop();
    _inPage = null;
    final parked = _parked.toList();
    _parked.clear();
    for (final w in parked) {
      await w.end();
    }
    await _urlSub?.cancel();
    await _loadingSub?.cancel();
    await _historySub?.cancel();
    await _titleSub?.cancel();
    await _downloadSub?.cancel();
    await _popupSub?.cancel();
    await _closedSub?.cancel();
    _shown = false;
    _stayOn = const [];
    url = '';
    loading = false;
    canGoBack = canGoForward = false;
    if (c != null) {
      try {
        await c.dispose();
      } catch (e) {
        debugPrint('Site browser: dispose: $e');
      }
    }
    notifyListeners();
  }
}

/// A page that downloads by itself, and the files it writes.
class _PageWatch {
  _PageWatch(this.browser, this.files, {required this.onQuiet}) {
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
  }

  final AppBrowser browser;
  final InPageDownloads files;
  final void Function(_PageWatch) onQuiet;

  /// The browser's own reports from this page, once it's out of sight.
  StreamSubscription? downloads;

  late final Timer _timer;
  bool _ticking = false;
  bool _pageSaysSo = false;

  bool get busy => _pageSaysSo || files.active || browser.deciding;

  /// Mega's page knows about a download before there's any file. Some of its
  /// ways to save only write one at the very end.
  static const _asks =
      '(() => { try { return typeof dlmanager !== "undefined" && !!dlmanager.isDownloading; } catch (e) { return false; } })()';

  Future<void> _tick() async {
    if (_ticking) return;
    _ticking = true;
    final before = busy;
    try {
      files.check();
      // A page that's still loading, or a dialog it has open, may not answer.
      _pageSaysSo = await browser.executeScript(_asks).timeout(const Duration(seconds: 5), onTimeout: () => _pageSaysSo) == true;
    } finally {
      _ticking = false;
    }
    if (before && !busy && _timer.isActive) onQuiet(this);
  }

  Future<void> cancel(int id) async {
    // The page goes first, or it would carry on writing.
    await browser.loadUrl('about:blank');
    await Future<void>.delayed(const Duration(seconds: 1));
    _pageSaysSo = false;
    files.cancel(id);
    if (!busy && _timer.isActive) onQuiet(this);
  }

  void stop() {
    _timer.cancel();
    unawaited(downloads?.cancel() ?? Future<void>.value());
  }

  Future<void> end() async {
    stop();
    await browser.dispose();
  }
}
