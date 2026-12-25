import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/feed_item.dart';
import '../providers/release_history_provider.dart';
import '../providers/settings_provider.dart';
import '../services/f95_tag_names.dart';
import '../services/feed_history.dart';
import '../services/feed_service.dart';
import '../services/scraping_service.dart';
import '../utils/app_paths.dart';

export '../models/feed_item.dart' show extractFeedVersion;

// ── State ─────────────────────────────────────────────────────────────────────

class FeedState {
  final List<RawFeedItem> items;
  final bool isLoading;
  final DateTime? lastRefreshed;
  final String? error;

  /// Sites that didn't answer properly on the last refresh. See [FeedFetch].
  final Map<String, String> problems;

  const FeedState({
    this.items = const [],
    this.isLoading = false,
    this.lastRefreshed,
    this.error,
    this.problems = const {},
  });

  FeedState copyWith({
    List<RawFeedItem>? items,
    bool? isLoading,
    DateTime? lastRefreshed,
    String? error,
    Map<String, String>? problems,
  }) => FeedState(
    items: items ?? this.items,
    isLoading: isLoading ?? this.isLoading,
    lastRefreshed: lastRefreshed ?? this.lastRefreshed,
    error: error,  // always overwrite (null clears the error)
    problems: problems ?? this.problems,
  );
}

// ── Cache helpers ─────────────────────────────────────────────────────────────

/// What a saved row was read with. Bumped when reading a site changes, so rows
/// saved by an older build don't sit in the Feed until they age out.
const _cacheFormat = 4;

/// The saved Feed: the list, plus what it takes to tell a release from a
/// re-dated row and to catch up after a gap.
class SavedFeed {
  final List<RawFeedItem> items;
  final DateTime? lastRefreshed;
  final bool outdated;
  final ReleaseRecord releases;
  final Map<String, SiteCatchUp> sites;

  /// Banners read from threads, by thread, for rows from a forum's public
  /// feed, which leaves the banner out (#66).
  final Map<String, String> banners;

  /// Tags read from threads, by thread, for the same rows.
  final Map<String, List<String>> threadTags;

  /// F95Zone's names for its tag numbers, and when they were read.
  final Map<int, String> f95Tags;
  final DateTime? f95TagsReadAt;

  SavedFeed({
    this.items = const [],
    this.lastRefreshed,
    this.outdated = false,
    ReleaseRecord? releases,
    this.sites = const {},
    this.banners = const {},
    this.threadTags = const {},
    this.f95Tags = const {},
    this.f95TagsReadAt,
  }) : releases = releases ?? ReleaseRecord();

  /// Rows from an older format are dropped where they can't be trusted: before
  /// format 2 LewdCorner had no covers and Azkosel's Corner no post, image or
  /// proper name, and before format 3 Azkosel's dates were its latest replies.
  /// The rest give the release record a start. Before format 4 many F95Zone
  /// tags had the wrong name and their numbers weren't kept, so those rows
  /// lose their tags and the site's list is read again.
  factory SavedFeed.read(Map<String, dynamic> raw) {
    final format = raw['format'] as int? ?? 1;
    final redone = {if (format < 2) 'lewdcorner', if (format < 3) 'azc'};
    final items = withoutPublicRows((raw['items'] as List? ?? [])
        .map((e) => RawFeedItem.fromJson(e as Map<String, dynamic>))
        .where((i) => !redone.contains(i.source))
        .map((i) => format < 4 && i.source == 'f95zone' ? i.withTags(const []) : i)
        .toList());
    final sites = raw['sites'];
    final banners = raw['banners'];
    final threadTags = raw['thread_tags'];
    final f95Tags = raw['f95_tags'];
    return SavedFeed(
      items: items,
      lastRefreshed: DateTime.tryParse('${raw['last_refreshed']}'),
      outdated: format < _cacheFormat,
      releases: format < 3 ? ReleaseRecord.seeded(items) : ReleaseRecord.fromJson(raw['releases']),
      sites: {
        if (sites is Map)
          for (final e in sites.entries)
            if (format >= 4 || e.key != 'f95zone') '${e.key}': SiteCatchUp.fromJson(e.value),
      },
      banners: {
        if (banners is Map)
          for (final e in banners.entries)
            if (e.value is String) '${e.key}': e.value as String,
      },
      threadTags: {
        if (threadTags is Map)
          for (final e in threadTags.entries)
            if (e.value is List) '${e.key}': [for (final t in e.value as List) '$t'],
      },
      f95Tags: {
        if (f95Tags is Map)
          for (final e in f95Tags.entries)
            if (int.tryParse('${e.key}') case final id? when e.value is String) id: e.value as String,
      },
      f95TagsReadAt: DateTime.tryParse('${raw['f95_tags_read']}'),
    );
  }
}

File _cacheFile() {
  return File(appDataPath('feed_cache.json'));
}

Future<SavedFeed> _loadCache() async {
  try {
    final f = _cacheFile();
    if (!f.existsSync()) return SavedFeed();
    return SavedFeed.read(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
  } catch (e) {
    debugPrint('FeedProvider: cache load failed: $e');
    return SavedFeed();
  }
}

Future<void> _saveCache(
  List<RawFeedItem> items,
  DateTime? lastRefreshed,
  ReleaseRecord releases,
  Map<String, SiteCatchUp> sites,
  Map<String, String> banners,
  Map<String, List<String>> threadTags,
  Map<int, String> f95Tags,
  DateTime? f95TagsReadAt,
) async {
  try {
    final f = _cacheFile();
    await f.parent.create(recursive: true);
    f.writeAsStringSync(jsonEncode({
      'format': _cacheFormat,
      'last_refreshed': lastRefreshed?.toIso8601String(),
      'items': items.map((i) => i.toJson()).toList(),
      'releases': releases.toJson(),
      'sites': sites.map((site, read) => MapEntry(site, read.toJson())),
      'banners': banners,
      'thread_tags': threadTags,
      'f95_tags': f95Tags.map((id, name) => MapEntry('$id', name)),
      'f95_tags_read': f95TagsReadAt?.toIso8601String(),
    }));
  } catch (e) {
    debugPrint('FeedProvider: cache save failed: $e');
  }
}

/// A site's public forum feed only stands in when there's nothing better. Its
/// rows have no art, and their dates are forum activity, so beside the site's
/// real list they'd sit on top of the Feed as releases that never happened.
List<RawFeedItem> withoutPublicRows(List<RawFeedItem> items) {
  final full = {
    for (final i in items)
      if (i.fromSiteList) i.source,
  };
  return items.where((i) => i.fromSiteList || !full.contains(i.source)).toList();
}

/// [cached] with [fresh] on top, newest first, one row per thread, without
/// anything older than the Feed's window. New data always wins over saved data
/// for the same thread, and if a site fails its saved rows stay.
List<RawFeedItem> mergeFeedItems(
  List<RawFeedItem> cached,
  List<RawFeedItem> fresh,
  DateTime now,
) {
  final cutoff = now.subtract(feedWindow);
  final merged = <String, RawFeedItem>{
    for (final i in cached) threadKey(i): i,
  };
  for (final item in fresh) {
    final key = threadKey(item);
    // A public feed only stands in. It never replaces what a site's list said.
    if (merged[key]?.fromSiteList == true && !item.fromSiteList) continue;
    merged[key] = item;
  }
  final kept = withoutPublicRows(merged.values.where((i) {
    final t = i.publishedAt;
    return t == null || t.isAfter(cutoff);
  }).toList());
  kept.sort((a, b) {
    final ta = a.publishedAt;
    final tb = b.publishedAt;
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return tb.compareTo(ta);
  });
  return kept;
}

// ── Notifier ──────────────────────────────────────────────────────────────────

/// A failed refresh is tried again after this long, not every minute.
const feedRetryAfter = Duration(minutes: 15);

/// Whether an automatic refresh is due: [hours] since the last one (or there
/// never was one), and not tried in the last [feedRetryAfter]. Never with
/// [hours] at 0, which means refreshing by hand only.
bool feedRefreshDue({required DateTime? lastRefreshed, required DateTime? lastTry, required int hours, required DateTime now}) {
  if (hours <= 0) return false;
  if (lastTry != null && now.difference(lastTry) < feedRetryAfter) return false;
  return lastRefreshed == null || !now.isBefore(lastRefreshed.add(Duration(hours: hours)));
}

/// When the next automatic refresh happens: [hours] after the last one, or
/// now if that's passed. Null when refreshing by hand only.
DateTime? nextFeedRefresh({required DateTime? lastRefreshed, required int hours, required DateTime now}) {
  if (hours <= 0) return null;
  final next = lastRefreshed?.add(Duration(hours: hours));
  return next == null || next.isBefore(now) ? now : next;
}

class FeedNotifier extends StateNotifier<FeedState> {
  /// A thread that won't open is passed over. This many in a row means the
  /// site itself has stopped answering.
  static const _threadMisses = 3;

  final Ref _ref;
  Timer? _timer;
  ReleaseRecord _releases = ReleaseRecord();
  Map<String, SiteCatchUp> _sites = const {};
  Map<String, String> _banners = {};
  Map<String, List<String>> _threadTags = {};
  Map<int, String> _f95Tags = f95TagNames;
  DateTime? _f95TagsReadAt;

  /// Threads read for their banner and tags per refresh, at most.
  static const _bannerReads = 20;

  Future<void> _ready = Future.value();
  Future<void>? _running;

  FeedNotifier(this._ref) : super(const FeedState()) {
    _ready = _init();
  }

  /// Starts from [seed] without touching the disk or the network.
  @visibleForTesting
  FeedNotifier.seeded(this._ref, FeedState seed) : super(seed);

  /// The real Feed, set aside while the tour shows sample releases.
  FeedState? _real;

  /// Shows [items] in place of the Feed until [endSample]. Refreshes and saves
  /// wait, so sample rows never reach the saved list.
  void showSample(List<RawFeedItem> items) {
    _real ??= state;
    state = FeedState(items: items);
  }

  void endSample() {
    final real = _real;
    if (real == null) return;
    _real = null;
    state = real;
  }

  /// Done once the launch refresh, and any refresh running now, have finished.
  Future<void> get idle async {
    await _ready;
    await _running;
  }

  Future<void> _init() async {
    // 1. Hydrate from disk immediately so the feed isn't empty on launch.
    final cache = await _loadCache();
    _releases = cache.releases;
    _sites = cache.sites;
    _banners = {...cache.banners};
    _threadTags = {...cache.threadTags};
    if (cache.f95Tags.isNotEmpty) _f95Tags = cache.f95Tags;
    _f95TagsReadAt = cache.f95TagsReadAt;
    if (cache.items.isNotEmpty) {
      state = state.copyWith(
        items: cache.items,
        lastRefreshed: cache.lastRefreshed,
      );
      // The saved list goes into the permanent history too, so it starts
      // with what the Feed already knows.
      if (mounted) {
        _ref.read(releaseHistoryProvider)
          ..record(cache.items)
          ..check(cache.items);
      }
    }

    // 2. Check once a minute whether a refresh is due, against the clock:
    //    a timer counting the interval would start from launch rather than the
    //    last refresh, and stops counting while the PC sleeps.
    if (!mounted) return; // closed while the saved list was loading
    _schedule();
    // Going online, or changing the feed settings, checks straight away.
    _ref.listen(settingsProvider.select((s) => (s.lockdown, s.feedEnabled, s.feedRefreshHours)), (_, _) {
      _schedule();
      _refreshIfDue();
    });

    // 3. Refresh on launch if the saved list is due or from an older version.
    if (cache.outdated && _ref.read(settingsProvider).feedEnabled) {
      refresh();
    } else {
      _refreshIfDue();
    }
  }

  /// When the last refresh was tried, so one that fails isn't retried every
  /// minute.
  DateTime? _lastTry;

  void _refreshIfDue() {
    if (!mounted || _running != null || _real != null) return;
    final s = _ref.read(settingsProvider);
    if (!s.feedEnabled || s.lockdown) return;
    if (feedRefreshDue(lastRefreshed: state.lastRefreshed, lastTry: _lastTry, hours: s.feedRefreshHours, now: DateTime.now())) {
      refresh();
    }
  }

  /// Manually trigger a feed refresh. Does nothing new if one is running.
  ///
  /// New items are **merged** into the existing cache rather than replacing it.
  /// This means if one source (e.g. F95Zone) fails or returns nothing, the
  /// previously cached items from that source are preserved for up to 10 days.
  /// Items older than 10 days are pruned as rows land.
  Future<void> refresh() => _running ??= _refresh().whenComplete(() => _running = null);

  Future<void> _refresh() async {
    if (_real != null) return;
    // Lockdown keeps the saved list, and "updated" would be untrue.
    if (_ref.read(settingsProvider).lockdown) return;
    _lastTry = DateTime.now();
    state = state.copyWith(isLoading: true, error: null);
    // Acquire a scraping session so WebView2 initialises for authenticated
    // sources (F95Zone JSON API, LewdCorner/AzC if plain HTTP is blocked).
    _ref.read(scrapingSessionProvider.notifier).update((s) => s + 1);
    try {
      final scraping = _ref.read(scrapingServiceProvider);
      final settings = _ref.read(settingsProvider);
      final undated = <RawFeedItem>[];
      final bannerless = <RawFeedItem>[];
      final fetch = await FeedService.fetchAll(
        scraping,
        settings,
        sites: _sites,
        onRows: (rows) => _land(rows, undated, bannerless),
      );
      _sites = {..._sites, ...fetch.sites};
      state = state.copyWith(lastRefreshed: DateTime.now(), problems: fetch.problems);
      // Persist merged result to disk.
      await _save();

      if (settings.feedSourceF95 && !fetch.problems.containsKey('f95zone')) await _nameF95Tags(scraping);
      await _dateFromThreads(scraping, undated);
      await _bannersFromThreads(scraping, bannerless);
      state = state.copyWith(isLoading: false);
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
      );
    } finally {
      // Release the session — WebView2 disposes when the count drops to zero.
      _ref.read(scrapingSessionProvider.notifier).update((s) => (s - 1).clamp(0, 999));
    }
  }

  /// Reads F95Zone's own tag names when they're a week old, or a day old with
  /// a tag on the Feed they don't cover, and names every row again.
  Future<void> _nameF95Tags(ScrapingService scraping) async {
    final age = _f95TagsReadAt == null ? null : DateTime.now().difference(_f95TagsReadAt!);
    if (age != null && age < const Duration(days: 1)) return;
    final unnamed = state.items.any((i) => i.tagIds.any((id) => !_f95Tags.containsKey(id)));
    if (age != null && age < const Duration(days: 7) && !unnamed) return;
    final names = await FeedService.readF95TagNames(scraping);
    if (!mounted || _real != null || names.isEmpty) return;
    _f95Tags = names;
    _f95TagsReadAt = DateTime.now();
    state = state.copyWith(items: [for (final i in state.items) i.namedTags(names)]);
    await _save();
  }

  /// [row] with what's known beyond what its site's list or feed said:
  /// F95Zone's tag names, and the tags read from a public feed row's thread.
  RawFeedItem _tagged(RawFeedItem row) {
    if (row.fromSiteList) return row.namedTags(_f95Tags);
    final tags = _threadTags[threadKey(row)];
    return tags == null || tags.isEmpty ? row : row.withTags(tags);
  }

  /// Searches the sites for [query] (#58) and keeps what's found: rows go
  /// through the same path as a refresh, so a release from the last ten days
  /// becomes a Feed card at its real date, and every one goes into the
  /// release history. Forum results without a date are dated in the
  /// background by reading their threads, as during a refresh.
  Future<({List<RawFeedItem> items, Set<String> failed})> searchSites(String query, Set<String> sites) async {
    if (_real != null || _ref.read(settingsProvider).lockdown || sites.isEmpty) {
      return (items: <RawFeedItem>[], failed: <String>{});
    }
    final session = _ref.read(scrapingSessionProvider.notifier);
    session.update((s) => s + 1);
    try {
      final scraping = _ref.read(scrapingServiceProvider);
      final answer = await FeedService.searchSites(scraping, query, sites);
      if (!mounted) return answer;
      final found = (items: [for (final i in answer.items) _tagged(i)], failed: answer.failed);
      final undated = <RawFeedItem>[];
      _land(found.items, undated);
      await _save();
      if (undated.isNotEmpty) unawaited(_dateFound(scraping, undated));
      return found;
    } finally {
      session.update((s) => (s - 1).clamp(0, 999));
    }
  }

  Future<void> _dateFound(ScrapingService scraping, List<RawFeedItem> rows) async {
    final session = _ref.read(scrapingSessionProvider.notifier);
    session.update((s) => s + 1);
    try {
      await _dateFromThreads(scraping, rows);
    } finally {
      session.update((s) => (s - 1).clamp(0, 999));
    }
  }

  /// Puts rows into the Feed as they arrive. Rows that can't be dated yet go
  /// to [undated] instead, and show up once their thread has been read.
  void _land(List<RawFeedItem> rows, List<RawFeedItem> undated, [List<RawFeedItem>? bannerless]) {
    if (_real != null) return;
    final now = DateTime.now();
    final settled = <RawFeedItem>[];
    for (var row in rows) {
      row = _tagged(row);
      // A public feed has no banner or tags; use the ones read from the
      // thread before.
      if (!row.fromSiteList) {
        final banner = _banners[threadKey(row)];
        if (banner != null) row = row.withCover(banner);
        if ((banner == null || !_threadTags.containsKey(threadKey(row))) && !_releases.needsThread(row)) {
          bannerless?.add(row);
        }
      }
      if (_releases.needsThread(row)) {
        undated.add(row);
      } else {
        settled.add(_releases.settle(row, now));
      }
    }
    state = state.copyWith(items: mergeFeedItems(state.items, settled, now));
    _ref.read(releaseHistoryProvider).record(settled);
  }

  /// Opens threads one at a time, so a first run takes minutes rather than
  /// asking a small forum for 40 pages at once. Rows left unread have no
  /// record yet, so the next refresh tries them again.
  Future<void> _dateFromThreads(ScrapingService scraping, List<RawFeedItem> rows) async {
    var missed = 0;
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) await Future.delayed(FeedService.threadGap);
      if (!mounted || _ref.read(settingsProvider).lockdown || _real != null) return;
      final row = rows[i];
      final thread = await FeedService.readThreadDates(scraping, row.url);
      if (!mounted) return;
      if (thread == null) {
        state = state.copyWith(problems: {...state.problems, row.source: 'threads'});
        if (++missed == _threadMisses) break;
        continue;
      }
      missed = 0;
      final now = DateTime.now();
      final item = _releases.settle(_keepThread(row, thread), now, thread: thread);
      state = state.copyWith(items: mergeFeedItems(state.items, [item], now));
      _ref.read(releaseHistoryProvider).record([item]);
      if (i % 5 == 4) await _save();
    }
    await _save();
  }

  /// [row] with the banner and tags [thread] gave, which are kept for the
  /// thread's next rows. A row from a site's list has its own.
  RawFeedItem _keepThread(RawFeedItem row, ThreadDates thread) {
    if (row.fromSiteList) return row;
    _threadTags[threadKey(row)] = thread.tags;
    if (thread.tags.isNotEmpty) row = row.withTags(thread.tags);
    if (thread.banner.isEmpty) return row;
    _banners[threadKey(row)] = thread.banner;
    return row.withCover(thread.banner);
  }

  /// Reads the banner and tags of public feed rows already dated, a few
  /// threads per refresh, one at a time (#66).
  Future<void> _bannersFromThreads(ScrapingService scraping, List<RawFeedItem> rows) async {
    var missed = 0;
    final todo = rows.take(_bannerReads).toList();
    for (var i = 0; i < todo.length; i++) {
      if (i > 0) await Future.delayed(FeedService.threadGap);
      if (!mounted || _ref.read(settingsProvider).lockdown || _real != null) return;
      final row = todo[i];
      final thread = await FeedService.readThreadDates(scraping, row.url);
      if (!mounted) return;
      if (thread == null) {
        if (++missed == _threadMisses) break;
        continue;
      }
      missed = 0;
      final key = threadKey(row);
      state = state.copyWith(items: [
        for (final item in state.items) threadKey(item) == key ? _keepThread(item, thread) : item,
      ]);
      if (i % 5 == 4) await _save();
    }
    if (todo.isNotEmpty) await _save();
  }

  Future<void> _save() async {
    if (_real != null) return;
    if (mounted) _ref.read(releaseHistoryProvider).check(state.items);
    // Banners and tags of threads no longer on the Feed are let go.
    final onFeed = {for (final i in state.items) threadKey(i)};
    _banners.removeWhere((key, _) => !onFeed.contains(key));
    _threadTags.removeWhere((key, _) => !onFeed.contains(key));
    await _saveCache(state.items, state.lastRefreshed, _releases, _sites, _banners, _threadTags, _f95Tags, _f95TagsReadAt);
  }

  /// Call when the user changes feed settings: a refresh that's now due
  /// starts at once. The once-a-minute check reads the settings itself.
  void updateSchedule(bool enabled, int refreshHours) {
    _schedule();
    _refreshIfDue();
  }

  /// The minute check runs while the Feed is on with automatic refresh.
  void _schedule() {
    final s = _ref.read(settingsProvider);
    if (!mounted || !s.feedEnabled || s.feedRefreshHours <= 0) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(const Duration(minutes: 1), (_) => _refreshIfDue());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

// ── Provider ──────────────────────────────────────────────────────────────────

final feedProvider = StateNotifierProvider<FeedNotifier, FeedState>(
  (ref) => FeedNotifier(ref),
);

// ── Searching the sites (#58) ─────────────────────────────────────────────────

/// A search of the sites from the Feed: what was asked, and what came back.
class SiteSearchState {
  final String query;
  final Set<String> sites;
  final bool busy;
  final List<RawFeedItem> items;
  final Set<String> failed;
  final bool done;

  const SiteSearchState({
    this.query = '',
    this.sites = const {},
    this.busy = false,
    this.items = const [],
    this.failed = const {},
    this.done = false,
  });

  /// Whether this is the answer for [query] on [sites].
  bool isFor(String q, Set<String> s) => query == q.trim().toLowerCase() && sites.length == s.length && sites.containsAll(s);
}

/// Runs searches and keeps each answer for the session, so going back to a
/// search doesn't ask the sites again.
class SiteSearchNotifier extends StateNotifier<SiteSearchState> {
  final Ref _ref;
  final _answers = <String, SiteSearchState>{};
  SiteSearchNotifier(this._ref) : super(const SiteSearchState());

  static String _key(String q, Set<String> s) => '${q.trim().toLowerCase()}|${(s.toList()..sort()).join(',')}';

  /// Shows a kept answer for [query] on [sites], if there is one.
  void recall(String query, Set<String> sites) {
    final kept = _answers[_key(query, sites)];
    if (kept != null && !state.isFor(query, sites)) state = kept;
  }

  Future<void> search(String query, Set<String> sites) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty || state.busy) return;
    state = SiteSearchState(query: q, sites: sites, busy: true);
    final found = await _ref.read(feedProvider.notifier).searchSites(q, sites);
    if (!mounted) return;
    final answer = SiteSearchState(query: q, sites: sites, items: found.items, failed: found.failed, done: true);
    _answers[_key(q, sites)] = answer;
    state = answer;
  }
}

final siteSearchProvider = StateNotifierProvider<SiteSearchNotifier, SiteSearchState>((ref) => SiteSearchNotifier(ref));
