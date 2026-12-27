import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/thread_links.dart';
import '../services/update_check_service.dart';
import '../services/remote_feed.dart';
import '../services/remote_library.dart';
import '../services/remote_page.dart';
import '../services/remote_play_service.dart';
import '../services/scanner_service.dart' show groupCarouselPaths;
import '../services/upnp_service.dart';
import '../models/feed_item.dart';
import '../models/game_group.dart';
import '../utils/formatters.dart' show fmtVersion;
import '../widgets/game/game_actions.dart' show ageText, siteName;
import '../widgets/game/screenshot_gallery.dart' show gameScreenshotsProvider;
import 'feed_images_provider.dart';
import 'feed_provider.dart';
import 'feed_view_provider.dart';
import 'game_details_provider.dart';
import 'library_provider.dart';
import 'play_tracker_provider.dart';
import 'remote_get_provider.dart';
import 'settings_provider.dart';
import 'thread_provider.dart';
import 'update_provider.dart';

enum RemotePlayStatus { off, starting, running, failed }

/// A phone that has the pairing code and waits for the user's answer.
class PairRequest {
  final String device;
  final String name;
  final String key;
  const PairRequest({required this.device, required this.name, required this.key});
}

class RemotePlayState {
  final RemotePlayStatus status;

  /// Why it isn't running, when it failed.
  final String error;

  /// This PC's address on the home network, as the host sees it.
  final String? lan;
  final List<PairedDevice> devices;

  /// Paired phones streaming right now.
  final Set<String> connected;
  final Pairing? pairing;
  final PairRequest? request;

  /// Last pairing's outcome, shown under the button.
  final String pairNote;
  final TailscaleInfo? tailscale;

  /// Tailscale has been looked for at least once.
  final bool tailscaleChecked;

  /// The host serves HTTPS with Tailscale's certificate.
  final bool https;

  /// Why HTTPS isn't on, when it was tried and failed.
  final String httpsNote;

  /// The router forwards remote play's port: its internet address. Null when
  /// it doesn't (or isn't asked to).
  final String? publicIp;

  /// What the router setup is doing, or why it failed.
  final String routerNote;

  const RemotePlayState({
    this.status = RemotePlayStatus.off,
    this.error = '',
    this.lan,
    this.devices = const [],
    this.connected = const {},
    this.pairing,
    this.request,
    this.pairNote = '',
    this.tailscale,
    this.tailscaleChecked = false,
    this.https = false,
    this.httpsNote = '',
    this.publicIp,
    this.routerNote = '',
  });

  RemotePlayState copyWith({
    RemotePlayStatus? status,
    String? error,
    String? lan,
    List<PairedDevice>? devices,
    Set<String>? connected,
    Pairing? Function()? pairing,
    PairRequest? Function()? request,
    String? pairNote,
    TailscaleInfo? Function()? tailscale,
    bool? tailscaleChecked,
    bool? https,
    String? httpsNote,
    String? Function()? publicIp,
    String? routerNote,
  }) =>
      RemotePlayState(
        status: status ?? this.status,
        error: error ?? this.error,
        lan: lan ?? this.lan,
        devices: devices ?? this.devices,
        connected: connected ?? this.connected,
        pairing: pairing != null ? pairing() : this.pairing,
        request: request != null ? request() : this.request,
        pairNote: pairNote ?? this.pairNote,
        tailscale: tailscale != null ? tailscale() : this.tailscale,
        tailscaleChecked: tailscaleChecked ?? this.tailscaleChecked,
        https: https ?? this.https,
        httpsNote: httpsNote ?? this.httpsNote,
        publicIp: publicIp != null ? publicIp() : this.publicIp,
        routerNote: routerNote ?? this.routerNote,
      );
}

/// Starts and stops the host with the setting (and Lockdown), and runs
/// pairing. The host is a child of the app: it ends when the app does.
class RemotePlayNotifier extends StateNotifier<RemotePlayState> {
  final Ref ref;
  Process? _host;
  Timer? _pairTimer;
  final _stderr = <String>[];
  List<int> _gamePids = const [];

  /// The name a certificate was asked for (or is being), so it's asked once.
  String _certFor = '';
  Timer? _certTimer;

  /// The router forwarding remote play's port, and the ports it forwards.
  UpnpRouter? _router;
  final _mapped = <(int, String)>{};
  Timer? _routerTimer;
  bool _routerBusy = false;

  /// A phone's launcher has asked for the game list: it's sent again when
  /// the library changes, while a phone is connected (#77).
  bool _libraryWanted = false;
  Timer? _libraryTimer;

  /// The same for its Feed tab (#82).
  bool _feedWanted = false;
  Timer? _feedTimer;

  /// The releases last sent, by their id on the phone, and how often each
  /// one's cover couldn't be had.
  final _feedRows = <String, FeedRow>{};
  final _feedArtTries = <String, int>{};

  /// Where the pictures on a phone's game page are, by [remoteShotKey]: a file
  /// here, or an address.
  final _shots = <String, String>{};

  /// Downloads from a phone (#82).
  late final _get = RemoteGet(ref, send: _send, find: _findGame);

  /// How many releases phones get, more as one scrolls, and the last filter
  /// change's token, which tells a phone its tap has been counted.
  static const _feedPage = 60;
  int _feedShow = _feedPage;
  Object? _feedToken;

  RemotePlayNotifier(this.ref) : super(RemotePlayState(devices: loadPairedDevices())) {
    ref.listen<(bool, bool)>(
      settingsProvider.select((s) => (s.remotePlay, s.lockdown)),
      (_, next) => _apply(next.$1 && !next.$2),
      fireImmediately: true,
    );
    _get;
    // The host follows the game too, but can miss one that starts through a
    // stub; the app's list fills that in (#72).
    ref.listen<PlayTrackerState>(playTrackerProvider, (_, _) {
      _sendGame();
      _libraryChanged();
    });
    // The phone launcher's list follows the library (#77).
    ref.listen(libraryProvider.select((s) => s.groups), (_, _) => _libraryChanged());
    ref.listen(userDataProvider, (_, _) => _libraryChanged());
    ref.listen(availableUpdatesProvider, (_, _) => _libraryChanged());
    ref.listen(possibleUpdatesProvider, (_, _) => _feedChanged());
    ref.listen(imageEpochProvider, (_, _) => _libraryChanged());
    ref.listen<bool>(settingsProvider.select((s) => s.discreet), (_, _) {
      _libraryChanged();
      _feedChanged();
    });
    // Its Feed tab follows the Feed (#82), and shares its filters and search.
    ref.listen(siteSearchProvider, (_, _) => _feedChanged(const Duration(milliseconds: 60)));
    ref.listen(feedFilterProvider, (_, _) => _feedChanged(const Duration(milliseconds: 60)));
    ref.listen(feedProvider, (_, _) => _feedChanged());
    ref.listen(libraryProvider.select((s) => s.groups), (_, _) => _feedChanged());
    ref.listen(userDataProvider.select((u) => (u.watching, u.muted, u.hidden, u.rejectedThreads)), (_, _) => _feedChanged());
    ref.listen<(bool, bool)>(settingsProvider.select((s) => (s.lockdown, s.feedEnabled)), (_, _) => _feedChanged());
    ref.listen(settingsProvider.select((s) => (s.feedSourceF95, s.feedSourceLC, s.feedSourceAzc)), (_, _) => _feedChanged());
    ref.listen<bool>(settingsProvider.select((s) => s.remotePlayPcView), (_, _) => _sendLauncher());
    ref.listen<bool>(settingsProvider.select((s) => s.remotePlayRouter), (_, on) {
      unawaited(on ? _openRouter() : _closeRouter());
    });
    ref.listen<bool>(settingsProvider.select((s) => s.remotePlayTailscale), (_, on) {
      _sendNetwork();
      unawaited(_maybeHttps());
      if (on && !state.tailscaleChecked) unawaited(checkTailscale());
    });
  }

  /// Tells the host who may connect: with "I use Tailscale" and Tailscale
  /// connected, only this PC and the tailnet, not the rest of the local
  /// network. Not connected, the link falls back to the home network address,
  /// so the home network stays open. Also gives the host this PC's Tailscale
  /// name, the one name besides its addresses it answers to.
  void _sendNetwork() {
    if (_host == null) return; // nothing to tell (and the app may be closing)
    final ts = state.tailscale;
    final useTailscale = ref.read(settingsProvider).remotePlayTailscale;
    _send({
      't': 'network',
      'tailscale_only': useTailscale && ts != null && ts.running,
      'names': [if (ts != null && ts.name.isNotEmpty) ts.name],
      'internet': state.publicIp != null,
      'public_ip': state.publicIp,
    });
  }

  void _sendGame({bool always = false}) {
    final pids = ref.read(playTrackerProvider.notifier).pids.toList()..sort();
    if (!always && pids.length == _gamePids.length && pids.every(_gamePids.contains)) return;
    _gamePids = pids;
    _send({'t': 'game', 'pids': pids});
  }

  /// What the phone may do besides the launcher: switch to the app's own
  /// window ("PC view"), off unless the user turns it on.
  void _sendLauncher() => _send({'t': 'launcher', 'pc_view': ref.read(settingsProvider).remotePlayPcView});

  /// The library changed: send the list again soon, if a phone wants it.
  void _libraryChanged() {
    if (!_libraryWanted || _host == null || state.connected.isEmpty) return;
    _libraryTimer?.cancel();
    _libraryTimer = Timer(const Duration(seconds: 1), _sendLibrary);
  }

  void _sendLibrary() {
    _libraryTimer?.cancel();
    if (_host == null) return;
    final ud = ref.read(userDataProvider);
    _send({
      't': 'library',
      'games': remoteLibrary(
        ref.read(libraryProvider).groups,
        ud,
        updates: ref.read(availableUpdatesProvider).keys.toSet(),
        running: ref.read(playTrackerProvider).runningBaseKey,
        artEpoch: ref.read(imageEpochProvider),
      ),
      'discreet': ref.read(settingsProvider).discreet,
    });
  }

  /// Nobody is connected: the next phone starts over.
  void _forgetPhones() {
    _libraryWanted = _feedWanted = false;
    _feedShow = _feedPage;
    _feedToken = null;
    _feedRows.clear();
    _shots.clear();
  }

  /// The Feed changed: send it again soon, if a phone wants it. Not put off
  /// by more changes, so a long refresh shows its rows as they land.
  void _feedChanged([Duration wait = const Duration(seconds: 1)]) {
    if (!_feedWanted || _host == null || state.connected.isEmpty) return;
    // A filter change doesn't wait for a slower one already on its way.
    if (wait < const Duration(seconds: 1)) _feedTimer?.cancel();
    if (_feedTimer?.isActive ?? false) return;
    _feedTimer = Timer(wait, _sendFeed);
  }

  void _sendFeed() {
    _feedTimer?.cancel();
    _feedTimer = null;
    if (_host == null) return;
    final settings = ref.read(settingsProvider);
    final feed = ref.read(feedProvider);
    final filter = ref.read(feedFilterProvider);
    final all = settings.feedEnabled ? ref.read(feedRowsProvider) : const <FeedRow>[];
    final rows = all.take(_feedShow).toList();
    final tags = feedTagList(
      settings.feedEnabled ? ref.read(feedAllRowsProvider).map((r) => r.item) : const [],
      added: settings.feedAddedTags,
      picked: {...filter.wanted, ...filter.unwanted},
    );
    // Kept while phones are connected: a card can stay open after its release
    // has left the list.
    void keep(Iterable<FeedRow> rows) {
      for (final r in rows) {
        _feedRows[remoteFeedId(r.item)] = r;
      }
    }

    keep(rows);
    final searching = settings.feedEnabled && filter.query.trim().isNotEmpty;
    if (searching) {
      ref.read(siteSearchProvider.notifier).recall(filter.query, ref.read(siteSearchSitesProvider));
    }
    final prompt = ref.read(siteSearchPromptProvider);
    final found = searching ? ref.read(currentSiteSearchRowsProvider) : const <FeedRow>[];
    final matcher = ref.read(feedMatcherProvider);
    final earlier = [
      if (searching)
        for (final e in ref.read(feedEarlierMatchesProvider).take(_feedPage))
          (FeedRow(item: earlierItem(e), version: e.version, game: matcher.match(earlierItem(e)).$1), e),
    ];
    keep(found);
    keep(earlier.map((e) => e.$1));
    _send({
      't': 'feed',
      'releases': remoteFeed(rows, siteName: siteName, artTries: _feedArtTries),
      'total': all.length,
      if (searching)
        'search': {
          'label': prompt.label,
          'can': prompt.can,
          'busy': prompt.busy,
          'note': prompt.note,
          'warning': ?prompt.warning,
          'found': remoteFeed(found, siteName: siteName, artTries: _feedArtTries),
          'library': [for (final g in ref.read(feedLibraryMatchesProvider).take(_feedPage)) g.baseKey],
          'earlier': [
            for (final (row, e) in earlier) remoteEarlier(row, sites: e.sites.keys.map(siteName).join(', ')),
          ],
        },
      'filter': remoteFeedFilter(filter),
      'token': ?_feedToken,
      'shelves': [for (final s in FeedShelf.values) {'id': s.name, 'label': s.label}],
      'tags': [for (final t in tags) {'key': t.key, 'label': t.label, 'count': t.count}],
      'sites': [
        // The ones turned on in Settings, as the PC's filters list them.
        for (final (on, id) in [
          (settings.feedSourceF95, 'f95zone'),
          (settings.feedSourceLC, 'lewdcorner'),
          (settings.feedSourceAzc, 'azc'),
        ])
          if (on) {'id': id, 'name': siteName(id)},
      ],
      'refreshing': feed.isLoading,
      'offline': settings.lockdown,
      'off': !settings.feedEnabled,
      'refreshed': ?feed.lastRefreshed?.toUtc().millisecondsSinceEpoch,
      'problems': [for (final site in feed.problems.keys) siteName(site)],
      'discreet': settings.discreet,
    });
  }

  /// A phone changed a filter: it changes the Feed's own, so the PC shows the
  /// same (#82). Answered at once, even when nothing changed.
  void _setFeed(Map<String, dynamic> m) {
    _feedWanted = true;
    _feedToken = m['token'] ?? _feedToken;
    if (m['change'] case final Map<String, dynamic> change) {
      ref.read(feedFilterProvider.notifier).update((f) => changeFeedFilter(f, change));
      // A new filter starts at the top, with a short list again.
      final show = change['show'];
      _feedShow = show is int ? show.clamp(_feedPage, 2000) : _feedPage;
    }
    _sendFeed();
  }

  /// A phone pressed Refresh: the Feed's own, with its Lockdown rule. The
  /// list goes out as it changes, and once now for the phone's button.
  void _refreshFeed() {
    _feedWanted = true;
    final settings = ref.read(settingsProvider);
    if (settings.feedEnabled && !settings.lockdown) unawaited(ref.read(feedProvider.notifier).refresh());
    _sendFeed();
  }

  /// The game a phone means by [id]: a release's, or a library game's.
  (GameGroup?, FeedRow?, String) _gameOf(String id) {
    final row = _feedRows[id];
    final key = isRemoteFeedId(id) ? row?.game?.baseKey : id;
    final game = key == null ? null : ref.read(libraryProvider).groups.where((g) => g.baseKey == key).firstOrNull;
    return (game, row, game?.effectiveTitle ?? row?.item.title ?? '');
  }

  /// What a phone's Download gets for [id]: the version it was shown.
  RemoteGame? _findGame(String id) {
    final (game, row, title) = _gameOf(id);
    if (title.isEmpty) return null;
    final update = game == null ? null : ref.read(availableUpdatesProvider)[game.baseKey]?.version;
    final item = itemForGame(row?.item, game, feedForGame(title, game, ref.read), ref.read);
    return (title: title, version: row?.version ?? update ?? '', item: item, group: game);
  }

  /// A phone opened a game's page: what the app's own page says, at once with
  /// what's known here, then again when its thread has been read.
  Future<void> _sendPage(String id, {String askError = ''}) async {
    final (game, row, title) = _gameOf(id);
    if (title.isEmpty) {
      _send({'t': 'page', 'id': id, 'loading': false, 'sections': const []});
      return;
    }
    final related = feedForGame(title, game, ref.read);
    final item = itemForGame(row?.item, game, related, ref.read);
    final sources = threadSourcesFrom(item, game, ref.read);
    final settings = ref.read(settingsProvider);
    final url = settings.lockdown ? '' : sources.firstOrNull?.url ?? '';

    final waiting = <Future<void>>[];
    ThreadInfo? thread;
    var yours = const <String>[];
    final read = url.isEmpty ? null : ref.read(threadProvider(url));
    if (read != null) {
      if (read.isLoading) {
        waiting.add(ref.read(threadProvider(url).future).then((t) => thread = t));
      } else {
        thread = read.valueOrNull;
      }
    }
    if (game != null) {
      waiting.add(ref.read(gameScreenshotsProvider(game).future).then((s) => yours = [for (final e in s.take(30)) e.file.path]));
    }
    _sendPageNow(id, game, item, related, sources, thread, yours, loading: waiting.isNotEmpty, askError: askError);
    if (waiting.isEmpty) return;
    try {
      await Future.wait(waiting).timeout(const Duration(minutes: 1));
    } catch (_) {
      // Shown with what there is.
    }
    if (mounted) _sendPageNow(id, game, item, related, sources, thread, yours, askError: askError);
  }

  /// A phone answered "Is this your game?" on [id]'s page. Only the thread it
  /// was shown counts: the PC may have settled it meanwhile.
  Future<void> _answerThread(String id, Object? thread, Object? yes) async {
    final game = _gameOf(id).$1;
    final p = game == null ? null : ref.read(possibleUpdatesProvider)[game.baseKey];
    String? error;
    if (game != null && p != null && yes is bool && threadVersionKey(p.url) == thread) {
      yes ? error = await followThread(game, p, ref.read) : rejectThread(game, p, ref.read);
    }
    if (mounted) await _sendPage(id, askError: error ?? '');
  }

  void _sendPageNow(String id, GameGroup? game, RawFeedItem? item, List<RawFeedItem> related, List<ThreadSource> sources,
      ThreadInfo? thread, List<String> yours, {bool loading = false, String askError = ''}) {
    final settings = ref.read(settingsProvider);
    final possible = game == null ? null : ref.read(possibleUpdatesProvider)[game.baseKey];
    final ud = ref.read(userDataProvider);
    final d = gameDetails(
      group: game,
      item: item,
      related: related,
      thread: thread,
      update: game == null ? null : ref.read(availableUpdatesProvider)[game.baseKey]?.version,
      art: game == null ? const [] : groupCarouselPaths(game, ud.customArt[game.baseKey]),
    );
    for (final s in [...d.shots, ...yours]) {
      _shots[remoteShotKey(s)] = s;
    }
    final rating = [
      if (game != null) ref.read(gameRatingsProvider)[game.baseKey] ?? 0.0,
      d.rating,
      item?.rating ?? 0.0,
    ].firstWhere((r) => r > 0, orElse: () => 0);
    final engine = game?.latestVersion?.engineName ?? '';
    _send(remotePage(
      id,
      d,
      loading: loading,
      ask: game == null || possible == null
          ? null
          : (
              text: threadQuestion(game, possible),
              thread: threadVersionKey(possible.url) ?? '',
              url: settings.allowDownloadLinks && !settings.lockdown ? possible.url : '',
              error: askError,
            ),
      note: settings.lockdown && game == null
          ? 'The PC is offline: Lockdown is on. Go online there to see screenshots and what changed.'
          : '',
      personal: game == null ? '' : ud.notes[game.baseKey] ?? '',
      facts: [
        if (d.latest.isNotEmpty) (label: 'Latest', value: fmtVersion(d.latest)),
        (label: 'You have', value: game == null ? 'Not installed' : game.versions.map((v) => fmtVersion(v.versionStr)).join(', ')),
        if (item?.publishedAt case final at?) (label: 'Updated', value: '${ageText(at)} ago'),
        if (engine.isNotEmpty) (label: 'Engine', value: engine),
        if (rating > 0) (label: 'Rating', value: '★ ${rating.toStringAsFixed(1)}'),
        if (sources.isNotEmpty) (label: 'Available on', value: sources.map((s) => siteName(s.source)).join(', ')),
      ],
      // Shown when the PC's page shows them.
      siteLinks: [
        if (settings.allowDownloadLinks)
          for (final s in sources) (label: 'Open on ${siteName(s.source)}', url: s.url),
      ],
      supportLinks: settings.lockdown ? const [] : d.supportLinks,
      otherGames: [
        if (!settings.lockdown)
          for (final o in d.otherGames) (label: o.title, url: o.url),
      ],
      yourShots: yours,
    ));
  }

  /// A picture on a game's page, small or big: the host makes the size.
  Future<void> _sendShot(String id, String key) async {
    final source = _shots[key];
    final path = source == null || !source.startsWith('http') ? source : await feedImagePath(ref, source);
    if (mounted) _send({'t': 'art', 'id': id, 'path': path});
  }

  /// A release's cover: your copy's if you have the game, else the Feed's
  /// picture, fetched by this PC when it isn't saved yet.
  Future<void> _sendFeedArt(String id) async {
    final row = _feedRows[id];
    String? path;
    final game = row?.game;
    if (game != null) path = _coverPath(game);
    final url = row?.item.coverUrl ?? '';
    if (path == null && url.isNotEmpty) path = await feedImagePath(ref, url);
    if (path == null && url.isNotEmpty) _feedArtTries[id] = (_feedArtTries[id] ?? 0) + 1;
    if (mounted) _send({'t': 'art', 'id': id, 'path': path});
  }

  String? _coverPath(GameGroup g) {
    try {
      final images = groupCarouselPaths(g, ref.read(userDataProvider).customArt[g.baseKey]);
      return images.isEmpty ? null : images.first.path;
    } catch (_) {
      return null;
    }
  }

  /// Where a game's cover is on this PC, for the host to send the phone a
  /// small copy. Null when it has none.
  void _sendArt(String id) {
    if (shotKeyOf(id) case final key?) {
      unawaited(_sendShot(id, key));
      return;
    }
    if (isRemoteFeedId(id)) {
      unawaited(_sendFeedArt(id));
      return;
    }
    final game = ref.read(libraryProvider).groups.where((g) => g.baseKey == id).firstOrNull;
    _send({'t': 'art', 'id': id, 'path': game == null ? null : _coverPath(game)});
  }

  /// A phone's launcher pressed Play: the newest version, as if pressed here.
  Future<void> _launch(String id) async {
    String? error;
    final group = ref.read(libraryProvider).groups.where((g) => g.baseKey == id).firstOrNull;
    final version = group?.latestVersion;
    if (group == null || version == null) {
      error = "That game isn't in the library any more.";
    } else {
      error = await ref.read(playTrackerProvider.notifier).launch(version, group.baseKey);
    }
    if (mounted) _send({'t': 'launched', 'id': id, 'error': ?error});
  }

  void _apply(bool on) {
    if (on && _host == null && state.status != RemotePlayStatus.starting) {
      unawaited(_start());
    } else if (!on) {
      _stop();
    }
  }

  Future<void> _start() async {
    final exe = remotePlayExe;
    if (!File(exe).existsSync()) {
      state = state.copyWith(status: RemotePlayStatus.failed, error: "This copy of VN Pathfinder doesn't include remote play (remote_play.exe is missing from its folder).");
      return;
    }
    state = state.copyWith(status: RemotePlayStatus.starting, error: '');
    _stderr.clear();
    try {
      final proc = await Process.start(exe, ['--serve']);
      _host = proc;
      proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_onLine);
      proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
        _stderr.add(l);
        if (_stderr.length > 20) _stderr.removeAt(0);
      });
      _send({'t': 'init', 'devices': [for (final d in state.devices) {'id': d.id, 'key': d.key}]});
      _sendNetwork();
      _sendGame(always: true);
      _sendLauncher();
      if (!state.tailscaleChecked) unawaited(checkTailscale());
      unawaited(proc.exitCode.then((code) => _onExit(proc, code)));
    } catch (e) {
      _host = null;
      state = state.copyWith(status: RemotePlayStatus.failed, error: 'Remote play could not start: $e');
    }
  }

  void _stop() {
    final proc = _host;
    _host = null;
    _pairTimer?.cancel();
    _certTimer?.cancel();
    _certTimer = null;
    _certFor = '';
    _libraryTimer?.cancel();
    _feedTimer?.cancel();
    _feedTimer = null;
    _forgetPhones();
    _get
      ..phones(false)
      ..closePage();
    unawaited(_closeRouter());
    if (proc != null) {
      // Closing its input ends it; kill in case it doesn't.
      unawaited(proc.stdin.close().catchError((_) {}));
      Future.delayed(const Duration(seconds: 2), () => proc.kill());
    }
    if (mounted) {
      state = state.copyWith(
          status: RemotePlayStatus.off, error: '', connected: const {}, pairing: () => null, request: () => null, https: false, httpsNote: '');
    }
  }

  void _onExit(Process proc, int code) {
    if (_host != proc || !mounted) return; // stopped on purpose
    _host = null;
    _forgetPhones();
    _get.phones(false);
    _certTimer?.cancel();
    _certTimer = null;
    _certFor = '';
    unawaited(_closeRouter());
    final last = _stderr.isEmpty ? '' : ' (${_stderr.last})';
    state = state.copyWith(
      status: RemotePlayStatus.failed,
      error: state.error.isNotEmpty ? state.error : 'Remote play stopped unexpectedly, code $code$last.',
      connected: const {},
      pairing: () => null,
      request: () => null,
      https: false,
    );
  }

  void _send(Map<String, dynamic> msg) {
    try {
      _host?.stdin.writeln(jsonEncode(msg));
    } catch (_) {}
  }

  void _onLine(String line) {
    if (!mounted) return;
    Map<String, dynamic> m;
    try {
      m = Map<String, dynamic>.from(jsonDecode(line) as Map);
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'ready':
        state = state.copyWith(status: RemotePlayStatus.running, lan: m['lan'] as String?);
        unawaited(_maybeHttps());
        if (ref.read(settingsProvider).remotePlayRouter) unawaited(_openRouter());
      case 'map_udp':
        unawaited(_mapUdp([for (final p in (m['ports'] as List? ?? const [])) p as int]));
      case 'https':
        state = state.copyWith(https: true, httpsNote: '');
      case 'https_failed':
        state = state.copyWith(httpsNote: m['message'] as String? ?? 'HTTPS failed');
      case 'error':
        state = state.copyWith(error: m['message'] as String? ?? 'Remote play failed');
      case 'connected':
        state = state.copyWith(connected: {for (final d in (m['devices'] as List? ?? const [])) d as String});
        if (state.connected.isEmpty) _forgetPhones();
        _get.phones(state.connected.isNotEmpty);
      case 'library_wanted':
        _libraryWanted = true;
        // A game open since before the app was: the phone should offer it.
        ref.read(playTrackerProvider.notifier).adoptRunning();
        _sendLibrary();
        _get.sendAll();
      case 'get':
        if (m['id'] case final String id) unawaited(_get.choices(id, m['site'] as String?));
      case 'get_open':
        unawaited(_get.openPage(m));
      case 'site_do':
        _get.pageButton(m['do']);
      case 'download_do':
        _get.downloadButton(m['id'], m['do']);
      case 'feed_wanted':
        _feedWanted = true;
        _sendFeed();
      case 'feed_set':
        _setFeed(m);
      case 'feed_search':
        _feedWanted = true;
        searchFeedOnline(ref.read);
        _sendFeed();
      case 'page':
        if (m['id'] case final String id) unawaited(_sendPage(id));
      case 'thread_answer':
        if (m['id'] case final String id) unawaited(_answerThread(id, m['thread'], m['yes']));
      case 'feed_refresh':
        _refreshFeed();
      case 'art_wanted':
        if (m['id'] case final String id) _sendArt(id);
      case 'launch':
        if (m['id'] case final String id) unawaited(_launch(id));
      case 'pair_request':
        _pairTimer?.cancel();
        state = state.copyWith(
          pairing: () => null,
          pairNote: '',
          request: () => PairRequest(device: m['device'] as String, name: m['name'] as String? ?? 'Phone', key: m['key'] as String),
        );
      case 'pair_failed':
        _pairTimer?.cancel();
        state = state.copyWith(pairing: () => null, pairNote: 'Pairing called off: ${m['reason'] ?? 'it failed'}. Start again.');
    }
  }

  /// Opens a pairing for [pairingSeconds].
  void startPairing() {
    if (state.status != RemotePlayStatus.running) return;
    final pairing = Pairing.create();
    _send({'t': 'pair', 'secret': pairing.secret, 'code': pairing.code, 'seconds': pairingSeconds});
    _pairTimer?.cancel();
    _pairTimer = Timer(const Duration(seconds: pairingSeconds), () {
      if (mounted && state.pairing == pairing) state = state.copyWith(pairing: () => null, pairNote: 'The code ran out. Start again.');
    });
    state = state.copyWith(pairing: () => pairing, pairNote: '');
  }

  void cancelPairing() {
    _pairTimer?.cancel();
    _send({'t': 'pair_cancel'});
    state = state.copyWith(pairing: () => null, pairNote: '');
  }

  /// The user's answer to a phone asking to pair.
  void answer(bool allow) {
    final r = state.request;
    if (r == null) return;
    var devices = state.devices;
    if (allow) {
      devices = [
        ...devices.where((d) => d.id != r.device),
        PairedDevice(id: r.device, name: r.name, key: r.key, pairedAt: DateTime.now()),
      ];
      savePairedDevices(devices);
    }
    _send({'t': allow ? 'allow' : 'deny', 'device': r.device});
    state = state.copyWith(request: () => null, devices: devices, pairNote: allow ? '${r.name} is paired.' : 'Not paired.');
  }

  /// Forgets a phone: it can't connect again until paired again, and a
  /// stream it has open is dropped.
  void remove(String id) {
    final devices = state.devices.where((d) => d.id != id).toList();
    savePairedDevices(devices);
    _send({'t': 'revoke', 'device': id});
    state = state.copyWith(devices: devices, connected: state.connected.difference({id}));
  }

  Future<void> checkTailscale() async {
    final info = await detectTailscale();
    if (!mounted) return;
    state = state.copyWith(tailscale: () => info, tailscaleChecked: true);
    _sendNetwork();
    unawaited(_maybeHttps());
  }

  /// Asks the router to forward remote play's port to this PC (UPnP), so a
  /// phone can reach it from the internet without Tailscale. Forwards last an
  /// hour and are renewed every half hour while remote play is on, so they
  /// lapse by themselves if the app stops without removing them.
  Future<void> _openRouter() async {
    final lan = state.lan;
    if (_routerBusy || state.status != RemotePlayStatus.running || lan == null || lan.isEmpty) return;
    _routerBusy = true;
    state = state.copyWith(routerNote: 'Looking for your router…');
    try {
      final router = _router ?? await findRouter();
      if (router == null) {
        throw const UpnpError(
            "No router answered. Its UPnP setting may be off (it's usually under Advanced or NAT in the router's settings), "
            "or it doesn't have one. Tailscale works without it.");
      }
      final ip = await externalIp(router);
      if (isUnreachablePublicIp(ip)) {
        throw UpnpError("Your router's internet address ($ip) is shared through your provider's network, so nothing "
            "outside can reach it, whatever the router forwards. Tailscale works anyway.");
      }
      await addMapping(router, port: remotePlayPort, protocol: 'TCP', client: lan);
      for (final (port, proto) in _mapped.toList()) {
        await addMapping(router, port: port, protocol: proto, client: lan);
      }
      _router = router;
      _mapped.add((remotePlayPort, 'TCP'));
      _routerTimer ??= Timer.periodic(const Duration(minutes: 30), (_) => unawaited(_openRouter()));
      if (!mounted) return;
      state = state.copyWith(publicIp: () => ip, routerNote: '');
      _sendNetwork();
    } catch (e) {
      if (mounted) state = state.copyWith(publicIp: () => null, routerNote: '$e');
      _sendNetwork();
    } finally {
      _routerBusy = false;
    }
  }

  /// The video's ports for a phone on the internet, as the host asks.
  Future<void> _mapUdp(List<int> ports) async {
    final router = _router, lan = state.lan;
    if (router == null || lan == null || state.publicIp == null) return;
    for (final port in ports) {
      if (port <= 0 || port > 65535 || _mapped.contains((port, 'UDP'))) continue;
      try {
        await addMapping(router, port: port, protocol: 'UDP', client: lan);
        _mapped.add((port, 'UDP'));
      } catch (e) {
        if (mounted) state = state.copyWith(routerNote: 'The router refused a video port: $e');
      }
    }
  }

  /// Takes every forward this app made off the router.
  Future<void> _closeRouter() async {
    _routerTimer?.cancel();
    _routerTimer = null;
    final router = _router;
    final mapped = _mapped.toList();
    _router = null;
    _mapped.clear();
    if (mounted) state = state.copyWith(publicIp: () => null, routerNote: '');
    _sendNetwork();
    if (router == null) return;
    for (final (port, proto) in mapped) {
      await deleteMapping(router, port: port, protocol: proto);
    }
  }

  /// With "I use Tailscale" and HTTPS switched on for the tailnet, gets
  /// Tailscale's certificate for this PC and has the host serve HTTPS too,
  /// so the link can be https:// (the phone page can then keep the screen on
  /// and be added to the home screen). Asked again daily, as Tailscale renews
  /// it near its end. Plain HTTP keeps working either way.
  Future<void> _maybeHttps({bool renew = false}) async {
    final ts = state.tailscale;
    final want = state.status == RemotePlayStatus.running &&
        ref.read(settingsProvider).remotePlayTailscale &&
        ts != null &&
        ts.running &&
        ts.https &&
        ts.name.isNotEmpty &&
        ts.exe.isNotEmpty;
    if (!want || (!renew && _certFor == ts.name)) return;
    _certFor = ts.name;
    try {
      final (cert, key) = await fetchTailscaleCert(ts);
      if (!mounted || _host == null) return;
      _send({'t': 'tls', 'cert': cert, 'key': key});
      _certTimer ??= Timer.periodic(const Duration(hours: 24), (_) => unawaited(_maybeHttps(renew: true)));
    } catch (e) {
      if (mounted) state = state.copyWith(httpsNote: "Tailscale didn't give a certificate: $e");
    }
  }

  @override
  void dispose() {
    _get.dispose();
    _stop();
    super.dispose();
  }
}

final remotePlayProvider = StateNotifierProvider<RemotePlayNotifier, RemotePlayState>((ref) => RemotePlayNotifier(ref));
