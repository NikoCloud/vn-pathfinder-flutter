import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:webview_all/webview_all.dart';
import 'package:webview_all_linux/webview_all_linux.dart';
import 'package:webview_all_windows/webview_all_windows.dart';

import '../../utils/app_paths.dart';
import '../redirect_guard.dart' show siteOf;
import 'app_browser.dart';
import 'file_downloader.dart';

/// [AppBrowser] through webview_all.
///
/// Files are fetched by the app's own [FileDownloader], so pausing and picking
/// up a dropped connection work the same everywhere, and the page isn't needed
/// once a download runs. A host that won't give the file to a second request
/// leaves it to the browser, whose own download waits for that answer.
///
/// Hidden tabs: a popup, or a page that would take the view off the stayed-on
/// sites, opens out of sight and muted; one that reaches a stayed-on site
/// moves into view. Any other closes when a download starts, when the page is
/// left, or after 30 seconds, and at most six are open. One that carries a
/// download stays until that ends.
class AllBrowser implements AppBrowser {
  AllBrowser({this.hidden = false}) {
    _downloader.events.listen(_downloads.add);
  }

  final bool hidden;

  static const _profile = 'vn-pathfinder';
  static const _maxSinks = 6;
  static const _sinkLifetime = Duration(seconds: 30);

  /// The shared browser data, set up once per run before the first browser.
  /// On Linux a named profile is what keeps cookies (sign-ins) on disk;
  /// without one WebKitGTK forgets them when the app closes. macOS keeps the
  /// default store's cookies by itself.
  static Future<void>? _environment;
  static Future<void> _ensureEnvironment() {
    final f = _environment ??= _startEnvironment();
    // A failed start can be tried again.
    return f.catchError((Object e) {
      _environment = null;
      throw e;
    });
  }

  static Future<void> _startEnvironment() async {
    if (Platform.isLinux) {
      await LinuxWebViewController.ensureEnvironment(
        userDataPath: p.join(appDataPath(), 'browser', 'data'),
        cachePath: p.join(appDataPath(), 'browser', 'cache'),
      );
    } else if (Platform.isWindows) {
      // Where versions up to 2.0.0-beta.4.2 kept it, so sign-ins carry over.
      final local = Platform.environment['LOCALAPPDATA'];
      await WindowsWebViewController.ensureEnvironment(
        userDataPath: local == null || local.isEmpty
            ? null
            : p.join(local, 'flutter_webview_windows', p.basenameWithoutExtension(Platform.resolvedExecutable)),
      );
    }
  }

  static WebViewController _newController({Size? pageSize, String title = ''}) {
    if (Platform.isWindows && pageSize != null) {
      return WebViewController.fromPlatformCreationParams(
          WindowsWebViewControllerCreationParams(pageSize: pageSize, pageTitle: title));
    }
    return Platform.isLinux
        ? WebViewController.fromPlatformCreationParams(
            const PlatformWebViewControllerCreationParams(profileName: _profile))
        : WebViewController();
  }

  WebViewController? _c;
  WebViewCookieManager? _cookies;
  bool _initialized = false;

  final _url = StreamController<String>.broadcast();
  final _loading = StreamController<BrowserLoading>.broadcast();
  final _history = StreamController<BrowserHistory>.broadcast();
  final _title = StreamController<String>.broadcast();
  final _popups = StreamController<BrowserPopup>.broadcast();
  final _windowClosed = StreamController<void>.broadcast();
  final _downloads = StreamController<BrowserDownload>.broadcast();

  String _current = '';
  String _userAgent = '';
  String _folder = '';
  bool _hidePopups = false;
  List<String> _stayOn = const [];
  final _sinks = <_Sink>[];
  Timer? _sweep;

  late final FileDownloader _downloader = FileDownloader(cookiesFor: _cookieHeader);

  /// Cookies already read, by host: a download outlives its page.
  final _cookiesByHost = <String, String>{};

  /// Downloads the browser itself is saving, by our number for them.
  final _carried = <int, _Carried>{};

  /// Never the same number twice, whichever browser it's from.
  static var _nextCarried = 1;
  int _deciding = 0;

  bool _left = false;
  bool _keepPage = false;

  @override
  bool get isInitialized => _initialized;

  @override
  bool get deciding => _deciding > 0;

  @override
  Future<void> initialize({Size? pageSize, String windowTitle = ''}) async {
    _left = false;
    if (_initialized) return;
    await _ensureEnvironment();
    final c = _newController(pageSize: pageSize, title: windowTitle);
    try {
      await _prepare(c, main: true);
      if (hidden) await _keepActive(c);
      try {
        _cookies = WebViewCookieManager.fromPlatform(c.platform.createSessionCookieManager());
      } catch (_) {
        _cookies = WebViewCookieManager();
      }
      try {
        _userAgent = await c.getUserAgent() ?? '';
      } catch (_) {}
    } catch (_) {
      await _close(c);
      rethrow;
    }
    _c = c;
    _initialized = true;
  }

  /// A page that's never drawn runs like one on screen: sites check for that,
  /// and a background tab's timers are slowed.
  static Future<void> _keepActive(WebViewController c) async {
    final w = c.platform;
    if (w is WindowsWebViewController) await w.keepActive();
  }

  /// Ends a page and its processes.
  static Future<void> _close(WebViewController c) async {
    try {
      await c.platform.closeWebViewSession();
    } catch (_) {
      // Not on this system: the native view goes with its widget. Leaving the
      // page stops anything still running in it.
      try {
        await c.loadRequest(Uri.parse('about:blank'));
      } catch (_) {}
    }
  }

  /// Settings every view gets, the main one and hidden tabs alike.
  Future<void> _prepare(WebViewController c, {required bool main, _Sink? sink}) async {
    await c.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _pushRule(c, main: main);
    await c.setDownloadDelegate(_downloadDelegate(c, sink));
    await c.setNavigationDelegate(main
        ? NavigationDelegate(
            onNavigationRequest: _onMainNavigation,
            onPageStarted: (u) {
              // On Windows this is still the page before.
              if (!Platform.isWindows) _setUrl(u);
              _loading.add(BrowserLoading.loading);
            },
            onPageFinished: (u) {
              _setUrl(u);
              _loading.add(BrowserLoading.completed);
              unawaited(_updateHistory());
            },
            onUrlChange: (change) {
              if (change.url != null) _setUrl(change.url!);
              unawaited(_updateHistory());
            },
            onTitleChange: _title.add,
          )
        : NavigationDelegate(onNavigationRequest: (r) => _onSinkNavigation(r, sink)));
    if (main) {
      await c.setNewWindowDelegate(_onNewWindow);
      await c.setOnWindowCloseRequested(() => _windowClosed.add(null));
    } else {
      try {
        await c.setAudioMuted(true);
      } catch (_) {}
    }
  }

  /// Tells the Windows browser which pages it may open without asking. When it
  /// asks, it sends the request again as a plain GET, which would break forms
  /// (sign-ins, "Free download" buttons) and one-time links.
  Future<void> _pushRule(WebViewController c, {required bool main}) async {
    final w = c.platform;
    if (w is! WindowsWebViewController) return;
    await w.setNavigationRule(_hidePopups ? _stayOn : const [], keep: main);
  }

  Future<void> _pushRules() async {
    final c = _c;
    if (c != null) await _pushRule(c, main: true);
    for (final s in _sinks.toList()) {
      await _pushRule(s.controller, main: false);
    }
  }

  void _setUrl(String u) {
    if (u == _current || u.isEmpty) return;
    _current = u;
    _url.add(u);
  }

  Future<void> _updateHistory() async {
    final c = _c;
    if (c == null) return;
    try {
      _history.add((canGoBack: await c.canGoBack(), canGoForward: await c.canGoForward()));
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    for (final job in _carried.values.toList()) {
      _endCarried(job, BrowserDownloadState.interrupted, reason: _cancelled);
    }
    _downloader.cancelAll();
    await _closeAll();
  }

  /// Every page and hidden tab. Downloads the app fetches carry on.
  Future<void> _closeAll() async {
    final c = _c;
    _c = null;
    _cookies = null;
    _initialized = false;
    _current = '';
    _sweep?.cancel();
    _sweep = null;
    final open = _sinks.toList();
    _sinks.clear();
    await Future.wait([for (final s in open) _close(s.controller), if (c != null) _close(c)]);
  }

  @override
  void leave({bool keepPage = false}) {
    _left = true;
    _keepPage = keepPage;
    if (keepPage) {
      // Taking the view off the screen turns the page into a background tab.
      for (final ms in const [0, 1000]) {
        Timer(Duration(milliseconds: ms), () {
          final c = _c;
          if (_left && _keepPage && c != null) unawaited(_keepActive(c));
        });
      }
    }
    _dropSpareSinks();
    _closeIfLeft();
  }

  void _closeIfLeft() {
    if (!_left || _keepPage || _deciding > 0 || _carried.isNotEmpty || !_initialized) return;
    unawaited(_closeAll());
  }

  @override
  int? get window {
    final w = _c?.platform;
    return w is WindowsWebViewController ? w.pageWindow : null;
  }

  @override
  Future<void> setWindowVisible(bool visible) async {
    final w = _c?.platform;
    if (w is WindowsWebViewController) await w.setPageWindowVisible(visible);
  }

  @override
  Stream<void> get windowClosed => _windowClosed.stream;

  @override
  Future<void> setBackgroundColor(Color color) async => _c?.setBackgroundColor(color);

  @override
  Future<void> loadUrl(String url) async {
    final c = _c;
    if (c == null) return;
    await c.loadRequest(Uri.parse(url));
  }

  @override
  Future<dynamic> executeScript(String script) async {
    final c = _c;
    if (c == null) return null;
    try {
      return await c.runJavaScriptReturningResult(script);
    } on ArgumentError {
      return null; // null or undefined
    } catch (e) {
      debugPrint('Browser: script failed: $e');
      return null;
    }
  }

  @override
  Stream<String> get url => _url.stream;

  @override
  Stream<BrowserLoading> get loadingState => _loading.stream;

  @override
  Stream<BrowserHistory> get historyChanged => _history.stream;

  @override
  Stream<String> get title => _title.stream;

  @override
  Future<void> goBack() async => _c?.goBack();

  @override
  Future<void> goForward() async => _c?.goForward();

  @override
  Future<void> reload() async => _c?.reload();

  // Hidden tabs.

  @override
  Future<void> keepPopupsHidden() async {
    _hidePopups = true;
    await _pushRules();
  }

  @override
  Future<void> setStayOn(List<String> sites) async {
    _stayOn = List.of(sites);
    await _pushRules();
  }

  @override
  Stream<BrowserPopup> get popups => _popups.stream;

  /// Pages that aren't web pages (about:blank, blob:, data:) stay where they
  /// are.
  bool _staysOn(String url) {
    if (_stayOn.isEmpty) return true;
    final site = siteOf(url);
    return site.isEmpty || _stayOn.contains(site);
  }

  FutureOr<NavigationDecision> _onMainNavigation(NavigationRequest r) {
    if (!r.isMainFrame || !_hidePopups || _stayOn.isEmpty || _staysOn(r.url)) {
      return NavigationDecision.navigate;
    }
    // An ad taking over after a Download click: it goes to a hidden tab, so
    // the host's page and its countdown stay where they were. A download it
    // starts there still lands in the library.
    if (!_left) {
      unawaited(_openSinkAt(r.url));
      _popups.add(BrowserPopup('redirect', r.url));
    }
    return NavigationDecision.prevent;
  }

  FutureOr<NavigationDecision> _onSinkNavigation(NavigationRequest r, _Sink? sink) {
    if (!r.isMainFrame || siteOf(r.url).isEmpty) return NavigationDecision.navigate;
    if (_stayOn.isNotEmpty && _staysOn(r.url)) {
      // A host opening its own next step in a new tab: it moves into view.
      if (sink != null) sink.done = true;
      unawaited(loadUrl(r.url));
      _popups.add(BrowserPopup('shown', r.url));
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  Future<void> _onNewWindow(WebViewNewWindowRequest<WebViewController> req) async {
    final url = req.url?.toString() ?? '';
    final real = url.isNotEmpty && url != 'about:blank';
    // Nobody is there to have asked for it.
    if (_left) return req.reject();
    if (!_hidePopups || _stayOn.isEmpty || (real && _staysOn(url))) {
      // Shown in this view instead of a new window.
      await req.reject();
      if (real) {
        await loadUrl(url);
        if (_hidePopups && _stayOn.isNotEmpty) _popups.add(BrowserPopup('shown', url));
      }
      return;
    }
    if (_sinks.length >= _maxSinks) {
      await req.reject();
      _popups.add(BrowserPopup('dropped', url));
      return;
    }
    final child = await req.createController();
    if (child == null) {
      await req.reject();
      return;
    }
    final sink = _Sink(child);
    _addSink(sink);
    await _prepare(child, main: false, sink: sink);
    await _keepActive(child);
    if (await req.attach(child)) {
      _popups.add(BrowserPopup('hidden', url));
    } else {
      await _closeSink(sink);
    }
  }

  /// Opens [url] in a new hidden tab, with this page as the referrer.
  Future<void> _openSinkAt(String url) async {
    if (_sinks.length >= _maxSinks) {
      _popups.add(BrowserPopup('dropped', url));
      return;
    }
    final sink = _Sink(_newController());
    _addSink(sink);
    try {
      await _prepare(sink.controller, main: false, sink: sink);
      await _keepActive(sink.controller);
      await sink.controller
          .loadRequest(Uri.parse(url), headers: {if (_current.startsWith('http')) 'Referer': _current});
    } catch (e) {
      debugPrint('Browser: hidden tab failed: $e');
      _popups.add(BrowserPopup('dropped', url));
      await _closeSink(sink);
    }
  }

  void _addSink(_Sink sink) {
    _sinks.add(sink);
    _sweep ??= Timer.periodic(const Duration(seconds: 5), (_) => _sweepSinks());
  }

  void _sweepSinks() {
    final now = DateTime.now();
    for (final s in _sinks.toList()) {
      if (s.carrying > 0) continue;
      if (s.done || now.difference(s.opened) >= _sinkLifetime) unawaited(_closeSink(s));
    }
    if (_sinks.isEmpty) {
      _sweep?.cancel();
      _sweep = null;
    }
  }

  /// Every hidden tab that isn't carrying a download: they've done their job.
  void _dropSpareSinks() {
    for (final s in _sinks.toList()) {
      if (s.carrying == 0) unawaited(_closeSink(s));
    }
  }

  Future<void> _closeSink(_Sink s) async {
    if (_sinks.remove(s)) await _close(s.controller);
  }

  // Downloads.

  static const _cancelled = 26;

  @override
  Future<void> setDownloadFolder(String folder) async => _folder = folder;

  @override
  Stream<BrowserDownload> get downloads => _downloads.stream;

  WebViewDownloadDelegate _downloadDelegate(WebViewController c, _Sink? sink) {
    final mine = <String, _Carried>{};
    return WebViewDownloadDelegate(
      onDownloadRequest: (r) async {
        final folder = _folder;
        if (folder.isEmpty) return const WebViewDownloadDecision.cancel();
        // The browser picking up a dropped connection asks again: it's the
        // same download, under the same number and name.
        final again = _carried.values.where((j) => j.url == r.url && identical(j.controller, c)).firstOrNull;
        if (again != null) {
          mine[r.id] = again..browserId = r.id;
          _report(again, BrowserDownloadState.restarted);
          return WebViewDownloadDecision.saveToFile(again.path);
        }
        _deciding++;
        sink?.carrying++;
        try {
          final name = _nameFromDisposition(r.contentDisposition) ?? r.suggestedFilename;
          if (r.url.startsWith('http://') || r.url.startsWith('https://')) {
            final id = await _downloader.tryStart(
              url: r.url,
              folder: folder,
              fileName: name,
              userAgent: (r.userAgent?.isNotEmpty ?? false) ? r.userAgent : _userAgent,
              referer: _current,
              mime: r.mimeType ?? '',
              expected: r.contentLength,
            );
            if (id != null) {
              return r.supportedActions.contains(WebViewDownloadAction.handledExternally)
                  ? const WebViewDownloadDecision.handledExternally()
                  : const WebViewDownloadDecision.cancel();
            }
            debugPrint('Browser: ${Uri.tryParse(r.url)?.host} keeps its download in the browser');
          }
          // Made inside the page (blob: and data:), or for the browser only.
          final job = mine[r.id] = _Carried(
            id: _nextCarried++,
            browserId: r.id,
            controller: c,
            sink: sink,
            url: r.url,
            path: freePath(folder, safeFileName(name ?? '')),
            mime: r.mimeType ?? '',
            total: r.contentLength ?? -1,
          );
          _carried[job.id] = job;
          sink?.carrying++;
          _report(job, BrowserDownloadState.started);
          return WebViewDownloadDecision.saveToFile(job.path);
        } finally {
          _deciding--;
          sink?.carrying--;
          // Once the browser has had its answer.
          Timer(const Duration(milliseconds: 500), () {
            _dropSpareSinks();
            _closeIfLeft();
          });
        }
      },
      onDownloadProgress: (progress) {
        final job = mine[progress.id];
        if (job == null || job.browserId != progress.id) return;
        job.received = progress.bytesReceived;
        job.total = progress.totalBytes ?? job.total;
        final now = DateTime.now();
        if (now.difference(job.reported).inMilliseconds < 250) return;
        job.reported = now;
        _report(job, BrowserDownloadState.progress);
      },
      onDownloadResult: (result) {
        final job = mine.remove(result.id);
        // An earlier try of one that's running again.
        if (job == null || job.browserId != result.id) return;
        final ok = result.status == WebViewDownloadStatus.completed;
        _endCarried(
          job,
          ok ? BrowserDownloadState.completed : BrowserDownloadState.interrupted,
          reason: ok
              ? 0
              : result.status == WebViewDownloadStatus.cancelled
                  ? _cancelled
                  : int.tryParse(result.errorCode ?? '') ?? 1,
        );
      },
    );
  }

  void _report(_Carried job, BrowserDownloadState state, {int reason = 0}) => _downloads.add(BrowserDownload(
        id: job.id,
        state: state,
        received: job.received,
        total: job.total,
        url: job.url,
        path: job.path,
        mime: job.mime,
        reason: reason,
      ));

  void _endCarried(_Carried job, BrowserDownloadState state, {int reason = 0}) {
    if (_carried.remove(job.id) == null) return;
    job.sink?.carrying--;
    _report(job, state, reason: reason);
    _sweepSinks();
    _closeIfLeft();
  }

  Future<String?> _cookieHeader(Uri url) async {
    final m = _cookies;
    if (m != null) {
      try {
        final cookies = await m.getCookies(domain: url);
        return _cookiesByHost[url.host] = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      } catch (e) {
        debugPrint('Browser: cookies for ${url.host}: $e');
      }
    }
    return _cookiesByHost[url.host];
  }

  static String? _nameFromDisposition(String? header) {
    if (header == null) return null;
    final star = RegExp(r"filename\*=(?:UTF-8'')?([^;]+)", caseSensitive: false).firstMatch(header);
    if (star != null) return star[1]!.replaceAll('"', '').trim();
    final plain = RegExp(r'filename="?([^";]+)"?', caseSensitive: false).firstMatch(header);
    return plain == null ? null : p.basename(plain[1]!.trim());
  }

  void _control(int id, String what) {
    final job = _carried[id];
    final w = job?.controller.platform;
    if (job == null || w is! WindowsWebViewController) return;
    unawaited(w.controlDownload(job.browserId, what));
  }

  @override
  void cancelDownload(int id) {
    _downloader.cancel(id);
    _control(id, 'cancel');
  }

  @override
  void pauseDownload(int id) {
    _downloader.pause(id);
    // Its answer has to reach the browser before there's a download to pause.
    if (_carried.containsKey(id)) Timer(const Duration(milliseconds: 300), () => _control(id, 'pause'));
  }

  @override
  void resumeDownload(int id) {
    _downloader.resume(id);
    _control(id, 'resume');
  }

  @override
  Widget view() {
    final c = _c;
    if (hidden || c == null) return const SizedBox.shrink();
    return WebViewWidget(key: ObjectKey(c), controller: c);
  }
}

class _Sink {
  _Sink(this.controller);
  final WebViewController controller;
  final DateTime opened = DateTime.now();
  bool done = false;

  /// Downloads that need this tab, or are still being decided on.
  int carrying = 0;
}

/// A download the browser itself is saving.
class _Carried {
  _Carried({
    required this.id,
    required this.browserId,
    required this.controller,
    required this.sink,
    required this.url,
    required this.path,
    required this.mime,
    required this.total,
  });
  final int id;
  String browserId;
  final WebViewController controller;
  final _Sink? sink;
  final String url;
  final String path;
  final String mime;
  int total;
  int received = 0;
  DateTime reported = DateTime.fromMillisecondsSinceEpoch(0);
}
