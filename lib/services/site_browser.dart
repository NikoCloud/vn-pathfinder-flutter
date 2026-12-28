import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'browser/app_browser.dart';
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
  Timer? _folderWatch;
  Set<String> _folderBefore = {};
  final _reported = <String>{};
  final _sizes = <String, int>{};
  var _nextFolderId = -1;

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
    _folderWatch?.cancel();
    _folderWatch = null;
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
          if (isMegaSite(siteOf(u))) _watchFolder();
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
  /// as a download (#47). While a Mega page has been open, an archive that
  /// appears in the download folder and stops growing is reported as one, so
  /// it shows in the dock and unpacks like any other.
  void _watchFolder() {
    if (_folderWatch != null || _downloadFolder.isEmpty) return;
    _folderBefore = _archivesIn(_downloadFolder).keys.toSet();
    _sizes.clear();
    _folderWatch = Timer.periodic(const Duration(seconds: 2), (_) => _checkFolder());
  }

  /// The folder's archives, keyed the way paths compare on Windows.
  static Map<String, String> _archivesIn(String folder) {
    try {
      return {
        for (final f in Directory(folder).listSync().whereType<File>())
          if (const {'.zip', '.rar', '.7z'}.contains(p.extension(f.path).toLowerCase()))
            p.normalize(f.path).toLowerCase(): f.path,
      };
    } catch (_) {
      return {};
    }
  }

  void _checkFolder() {
    for (final MapEntry(key: path, value: original) in _archivesIn(_downloadFolder).entries) {
      if (_folderBefore.contains(path) || _reported.contains(path)) continue;
      int size;
      try {
        size = File(original).lengthSync();
      } catch (_) {
        continue;
      }
      // Reported once it's the same size two checks running.
      if (size == 0 || _sizes[path] != size) {
        _sizes[path] = size;
        continue;
      }
      _reported.add(path);
      final id = _nextFolderId--;
      for (final state in [BrowserDownloadState.started, BrowserDownloadState.completed]) {
        _downloads.add(BrowserDownload(
            id: id, state: state, received: size, total: size, url: url, path: original, mime: '', reason: 0));
      }
    }
  }

  void back() => _controller?.goBack();
  void forward() => _controller?.goForward();
  void reload() => _controller?.reload();
  void cancelDownload(int id) => _controller?.cancelDownload(id);
  void pauseDownload(int id) => _controller?.pauseDownload(id);
  void resumeDownload(int id) => _controller?.resumeDownload(id);

  /// A download was asked for and hasn't shown up in [downloads] yet.
  bool get deciding => _controller?.deciding ?? false;

  /// Nobody is looking any more: the page and its ads go, and downloads carry
  /// on. Mega's stays, since it downloads inside its page.
  void leave() => _controller?.leave(keepPage: isMegaSite(siteOf(url)));

  Future<void> shutDown() async {
    final c = _controller;
    _controller = null;
    _folderWatch?.cancel();
    _folderWatch = null;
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
