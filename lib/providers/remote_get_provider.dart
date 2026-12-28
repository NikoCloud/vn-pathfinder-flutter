import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/browser/app_browser.dart' show BrowserDownloadState;

import '../models/feed_item.dart';
import '../models/game_group.dart';
import '../services/redirect_guard.dart' show siteOf;
import '../services/remote_get.dart';
import '../services/site_browser.dart';
import '../services/thread_parser.dart' show ThreadLink;
import 'downloads_provider.dart';
import 'game_details_provider.dart';
import 'get_provider.dart';
import 'library_provider.dart';
import 'play_tracker_provider.dart';
import 'settings_provider.dart';
import 'thread_provider.dart';

/// Said on the phone too, under its greyed Download button.
const oneWindowNote = 'Remote play can only track one window at a time. Close your game to download.';

/// A game a phone can download, found by the id the phone knows it by.
typedef RemoteGame = ({String title, String version, RawFeedItem? item, GameGroup? group});

/// Downloading from a phone (#82): the choices the PC's Get sheet offers, then
/// the site's own page in a window of its own, which the host streams to the
/// phone. Whoever holds the phone finishes it there; the download itself is
/// the PC's, like any other.
class RemoteGet {
  final Ref ref;
  final void Function(Map<String, dynamic>) send;
  final RemoteGame? Function(String id) find;

  /// How long an open page waits for a phone that lost its connection.
  final Duration patience;

  RemoteGet(this.ref, {required this.send, required this.find, this.patience = const Duration(minutes: 2)}) {
    _browser = ref.read(phoneBrowserProvider);
    _browser.onWindowClosed = closePage;
    ref.listen(phoneBrowserProvider, (_, _) => _sendSite());
    ref.listen(downloadsProvider, (_, _) => _sendDownloads());
    ref.listen(libraryProvider.select((s) => s.groups), (_, _) => _sendDownloads());
    // A game started at the PC: the stream follows it, so the page goes.
    ref.listen(playTrackerProvider.select((t) => t.runningBaseKey != null), (_, running) {
      if (running) closePage();
    });
    ref.listen<bool>(lockdownProvider, (_, on) {
      if (on) closePage();
    });
  }

  late final SiteBrowser _browser;
  StreamSubscription? _started;
  Timer? _alone;
  bool _open = false;
  bool _connected = false;
  String _title = '';
  String _lastSite = '', _lastDownloads = '';

  /// The last choices asked for, so a slow answer doesn't replace a newer one.
  int _ask = 0;

  void dispose() {
    // The app is closing, and its windows with it.
    _open = false;
    _alone?.cancel();
    _started?.cancel();
    _browser.onWindowClosed = null;
  }

  /// Whether any phone is connected.
  void phones(bool connected) {
    if (_connected == connected) return;
    _connected = connected;
    _alone?.cancel();
    if (connected) {
      sendAll();
    } else if (_open) {
      _alone = Timer(patience, closePage);
    }
  }

  /// The host is new, or a phone just asked for everything.
  void sendAll() {
    _lastSite = _lastDownloads = '';
    _sendDownloads();
    _sendSite();
  }

  void _sendDownloads() {
    if (!_connected) return;
    final msg = remoteDownloads(ref.read(downloadsProvider), ref.read(libraryProvider).groups);
    final text = jsonEncode(msg);
    if (text == _lastDownloads) return;
    _lastDownloads = text;
    send(msg);
  }

  void _sendSite() {
    final msg = {
      't': 'site',
      'open': _open,
      'hwnd': _open ? _browser.window : null,
      'title': _title,
      'host': siteOf(_browser.url),
      'loading': _open && _browser.loading,
      'back': _browser.canGoBack,
      'blocked': _browser.blocked == null ? null : siteOf(_browser.blocked!),
      'error': _open ? _browser.error ?? '' : '',
    };
    final text = jsonEncode(msg);
    if (text == _lastSite) return;
    _lastSite = text;
    send(msg);
  }

  void _fail(String id, String error) => send({'t': 'get', 'id': id, 'loading': false, 'error': error});

  bool get _gameRunning => ref.read(playTrackerProvider).runningBaseKey != null;

  /// A phone opened the choices for [id], or picked another site there.
  Future<void> choices(String id, String? site) async {
    final ask = ++_ask;
    final game = find(id);
    if (game == null) return _fail(id, "That game isn't in the list any more. Refresh and try again.");
    final why = _gameRunning ? oneWindowNote : await whyNoDownload(ref.read);
    if (ask != _ask) return;
    if (why != null) return _fail(id, why);
    final sources = threadSourcesFrom(game.item, game.group, ref.read);
    if (sources.isEmpty) return _fail(id, 'No site is linked to this game yet. Fetch its metadata on the PC first.');
    final versions = siteVersions(sources, ref.read);
    final source = sources.where((s) => s.source == site).firstOrNull ?? bestSource(sources, versions);

    void answer(List<ThreadLink>? links) => send(remoteGet(
          id,
          title: game.title,
          version: game.version,
          sources: sources,
          source: source,
          versions: versions,
          links: links,
          keepOld: ref.read(settingsProvider).keepOldVersion,
          group: game.group,
        ));

    final thread = threadProvider(source.url);
    if (ref.read(thread).isLoading) answer(null);
    ThreadInfo? read;
    try {
      read = await ref.read(thread.future).timeout(const Duration(minutes: 1));
    } catch (_) {
      // Answered as a thread that couldn't be read.
    }
    if (ask == _ask) answer(read?.downloads.links ?? const []);
  }

  /// A phone picked a host: its page opens, shaped like the phone's screen.
  Future<void> openPage(Map<String, dynamic> m) async {
    final id = m['id'];
    if (id is! String) return;
    final game = find(id);
    if (game == null) return _fail(id, "That game isn't in the list any more. Refresh and try again.");
    final why = _gameRunning ? oneWindowNote : await whyNoDownload(ref.read);
    if (why != null) return _fail(id, why);
    final sources = threadSourcesFrom(game.item, game.group, ref.read);
    final source = sources.where((s) => s.source == m['site']).firstOrNull;
    final thread = source == null ? null : ref.read(threadProvider(source.url)).valueOrNull;
    // Only a page the phone was offered: it sends a link's id, never an address.
    final link = thread?.downloads.links.where((l) => remoteLinkKey(l.url) == m['key']).firstOrNull;
    final url = m['key'] == remoteThreadKey ? source?.url : link?.url;
    if (source == null || url == null) return _fail(id, 'That link has changed. Open the list again.');

    final old = OldVersion.values.where((o) => o.name == m['keep']).firstOrNull ?? OldVersion.keep;
    final downloads = ref.read(downloadsProvider.notifier);
    downloads.phonePageOpened(getIntent(
      title: game.title,
      version: game.version,
      source: source,
      versions: siteVersions(sources, ref.read),
      old: old,
      item: game.item,
      group: game.group,
      thread: thread,
      isGame: link?.platform != 'Extras',
    ));
    final settings = ref.read(settingsProvider);
    final keep = old == OldVersion.keep;
    if (game.group?.latestVersion != null &&
        !isOtherChapter(game.version, game.group?.latestVersion) &&
        settings.keepOldVersion != keep) {
      ref.read(settingsProvider.notifier).setKeepOldVersion(keep);
    }
    _open = true;
    _title = game.title;
    // The moment a download starts, the page has done its job.
    unawaited(_started?.cancel());
    _started = _browser.downloads.listen((d) {
      // A page that downloads by itself (a number below 0) stays until it's done.
      if (d.state == (d.id < 0 ? BrowserDownloadState.completed : BrowserDownloadState.started)) closePage();
    });
    final view = m['view'];
    double side(String k, double or) {
      final v = view is Map ? view[k] : null;
      return v is num && v.isFinite ? v.toDouble().clamp(240, 2000) : or;
    }

    _sendSite();
    await _browser.open(url, downloadFolder: settings.libraryDir, pageSize: Size(side('w', 390), side('h', 760)));
    // Closed while it was still opening.
    if (!_open) _browser.hideWindow();
  }

  /// The page leaves the screen, and the phone is back in its launcher.
  void closePage() {
    _alone?.cancel();
    if (!_open) return;
    _open = false;
    unawaited(_started?.cancel());
    _started = null;
    _browser.hideWindow();
    _sendSite();
    ref.read(downloadsProvider.notifier).phonePageClosed();
  }

  /// A button beside the page on the phone.
  void pageButton(Object? what) {
    if (!_open) return;
    switch (what) {
      case 'back':
        _browser.back();
      case 'reload':
        _browser.reload();
      case 'anyway':
        _browser.goAnyway();
      case 'dismiss':
        _browser.dismissBlocked();
      case 'close':
        closePage();
    }
  }

  /// A button on one of the phone's downloads.
  void downloadButton(Object? id, Object? what) {
    final job = ref.read(downloadsProvider).where((j) => j.id == id).firstOrNull;
    if (job == null) return;
    final downloads = ref.read(downloadsProvider.notifier);
    switch (what) {
      case 'cancel':
        downloads.cancel(job);
      case 'yes':
        downloads.answer(job, download: true);
      case 'no':
        downloads.answer(job, download: false);
      case 'dismiss':
        if (!job.active) downloads.dismiss(job);
    }
  }
}
