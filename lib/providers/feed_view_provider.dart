import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/feed_card.dart';
import '../models/feed_item.dart';
import '../models/game_group.dart';
import '../models/game_status.dart';
import '../services/feed_history.dart' show feedWindow;
import '../services/feed_service.dart';
import '../services/release_history.dart';
import '../services/thread_links.dart';
import '../services/update_check_service.dart';
import 'feed_provider.dart';
import 'library_provider.dart';
import 'release_history_provider.dart';
import 'settings_provider.dart';
import 'update_provider.dart';
import '../widgets/game/game_actions.dart' show siteName;
import 'filter_provider.dart' show groupTags;
import '../services/fetch_merge.dart' show mergeTags, tagKey, tagsPass;

enum FeedShelf {
  all('All releases'),
  newGames('New games'),
  updates('Updates'),
  complete('Complete'),
  myGames('My games'),
  watching('Watching');

  const FeedShelf(this.label);
  final String label;
}

/// Tri-state tag filtering: a tag is ignored, wanted or unwanted.
class FeedFilter {
  final FeedShelf shelf;
  final String query;

  /// Sites left out. Empty means every enabled site.
  final Set<String> hiddenSites;
  final Set<String> wanted;
  final Set<String> unwanted;

  /// A release needs any of [wanted] (OR) instead of every one (AND).
  final bool anyWanted;
  final bool list;

  const FeedFilter({
    this.shelf = FeedShelf.all,
    this.query = '',
    this.hiddenSites = const {},
    this.wanted = const {},
    this.unwanted = const {},
    this.anyWanted = false,
    this.list = false,
  });

  int get active => hiddenSites.length + wanted.length + unwanted.length;

  FeedFilter copyWith({
    FeedShelf? shelf,
    String? query,
    Set<String>? hiddenSites,
    Set<String>? wanted,
    Set<String>? unwanted,
    bool? anyWanted,
    bool? list,
  }) =>
      FeedFilter(
        shelf: shelf ?? this.shelf,
        query: query ?? this.query,
        hiddenSites: hiddenSites ?? this.hiddenSites,
        wanted: wanted ?? this.wanted,
        unwanted: unwanted ?? this.unwanted,
        anyWanted: anyWanted ?? this.anyWanted,
        list: list ?? this.list,
      );
}

final feedFilterProvider = StateProvider<FeedFilter>((ref) => const FeedFilter());

/// A Feed item and what it means for this library.
class FeedRow {
  final RawFeedItem item;

  /// The same version on other sites, in the order they posted it.
  final List<RawFeedItem> also;
  final String version;
  final GameGroup? game;

  /// [game] was found through a thread link, so version comparisons are safe.
  /// A match on the title alone only says "In library".
  final bool linked;

  /// This release is newer than the newest version installed.
  final bool newer;

  /// A newer version for [game], matched by title alone: the game page asks
  /// whether it's the same game.
  final bool possible;
  final bool watching;
  final bool fresh;

  const FeedRow({
    required this.item,
    this.also = const [],
    required this.version,
    this.game,
    this.linked = false,
    this.newer = false,
    this.possible = false,
    this.watching = false,
    this.fresh = false,
  });

  bool get inLibrary => game != null;

  /// Every site with this version, the first to post it first.
  List<String> get sites => [item.source, for (final i in also) i.source];

  String get installed => game?.latestVersion?.versionStr ?? '';
}

/// Finds library games for Feed items: by thread ID, then by title, except
/// for the threads you said aren't that game ([rejected]).
class FeedMatcher {
  final _byThread = <(String, int), GameGroup>{};
  final _byTitle = <String, GameGroup>{};
  final Set<String> Function(GameGroup)? rejected;

  FeedMatcher(Iterable<GameGroup> groups, Map<String, int> titleLinks, {this.rejected}) {
    void link(String source, String url, GameGroup g) {
      final id = UpdateCheckService.threadId(url);
      if (id != null) _byThread[(source, id)] = g;
    }

    for (final g in groups) {
      if (g.versions.isEmpty) continue;
      link('f95zone', g.newestMeta((v) => v.metaF95Url), g);
      link('lewdcorner', g.newestMeta((v) => v.metaLcUrl), g);
      link('azc', g.newestMeta((v) => v.metaAzcUrl), g);
      final found = titleLinks[g.baseKey];
      if (found != null) _byThread.putIfAbsent(('f95zone', found), () => g);
      final key = feedTitleKey(g.effectiveTitle);
      if (key.isNotEmpty) _byTitle.putIfAbsent(key, () => g);
    }
  }

  (GameGroup?, bool linked) match(RawFeedItem item) {
    final id = UpdateCheckService.threadId(item.url);
    final linked = id == null ? null : _byThread[(item.source, id)];
    if (linked != null) return (linked, true);
    final game = _byTitle[feedTitleKey(item.title)];
    if (game != null && (rejected?.call(game).contains('${item.source}:$id') ?? false)) return (null, false);
    return (game, false);
  }
}

/// [rows] with the tags every site in [all] gives the same game: one row
/// stands for a release several sites have, and each site tags it its own
/// way. The same game is the same title by the same developer, or the same
/// title and version. The row's own site's tags come first.
List<RawFeedItem> withSharedTags(List<RawFeedItem> rows, List<RawFeedItem> all) {
  final byTitle = <String, List<RawFeedItem>>{};
  for (final i in all) {
    final key = feedTitleKey(i.title);
    if (key.isNotEmpty) byTitle.putIfAbsent(key, () => []).add(i);
  }
  return [
    for (final row in rows)
      () {
        final maker = tagKey(row.developer), version = feedVersionKey(row);
        final same = [
          for (final o in byTitle[feedTitleKey(row.title)] ?? const <RawFeedItem>[])
            if (!identical(o, row) &&
                ((maker.isNotEmpty && tagKey(o.developer) == maker) || (version.isNotEmpty && feedVersionKey(o) == version)))
              o,
        ];
        if (same.isEmpty) return row;
        final tags = mergeTags([for (final o in [row, ...same]) (o.source, o.tags)]);
        return tags.length == row.tags.length ? row : row.withTags(tags.map((t) => t.tag));
      }(),
  ];
}

/// Every Feed item for the enabled sites, minus the sites filtered out and the
/// games muted, with one row per game across what's left (see [feedCards]).
List<FeedRow> buildFeedRows({
  required List<RawFeedItem> items,
  required FeedMatcher matcher,
  required Set<String> hiddenSites,
  required Set<String> watching,
  required Set<String> muted,
  required DateTime? seenAt,
  List<String> Function(GameGroup)? youHave,
  Map<String, AvailableUpdate> possible = const {},
}) {
  final visible = items.where((i) => !hiddenSites.contains(i.source) && !muted.contains(feedTitleKey(i.title))).toList();
  final cards = feedCards(visible);
  final tagged = withSharedTags([for (final c in cards) c.item], visible);
  return [
    for (final (n, item) in tagged.indexed)
      () {
        final also = cards[n].also;
        final version = extractFeedVersion(item) ?? '';
        // Your thread may be on a site that posted this version later.
        final posts = [item, ...also];
        final yours = posts.where((i) => matcher.match(i).$2).firstOrNull;
        final (game, linked) = matcher.match(yours ?? item);
        final linkedVersion = extractFeedVersion(yours ?? item) ?? '';
        final installed = game?.latestVersion?.versionStr ?? '';
        final at = item.publishedAt;
        // The same finding the game page asks about, so the two agree.
        final maybe = linked || game == null ? null : possible[game.baseKey];
        final threads = {for (final i in posts) ?threadVersionKey(i.url)};
        return FeedRow(
          item: item,
          also: also,
          version: version,
          game: game,
          linked: linked,
          newer: linked &&
              installed.isNotEmpty &&
              isClearlyNewer(linkedVersion, installed) &&
              !(youHave?.call(game!) ?? const []).any((h) => posts.any((i) => coversRelease(h, extractFeedVersion(i) ?? ''))),
          possible: maybe != null &&
              compareReleases(maybe.version, version) == 0 &&
              maybe.sites.values.any((url) => threads.contains(threadVersionKey(url))),
          watching: watching.contains(feedTitleKey(item.title)),
          fresh: at != null && (seenAt == null || at.isAfter(seenAt)),
        );
      }(),
  ];
}

/// [rows] narrowed to one shelf.
List<FeedRow> shelfRows(List<FeedRow> rows, FeedShelf shelf) => switch (shelf) {
      FeedShelf.all => rows,
      FeedShelf.newGames => rows.where((r) => r.item.isNewGame).toList(),
      FeedShelf.updates => rows.where((r) => r.item.kind == FeedKind.update).toList(),
      FeedShelf.complete => rows.where((r) => r.item.isComplete).toList(),
      FeedShelf.myGames => rows.where((r) => r.inLibrary).toList(),
      FeedShelf.watching => rows.where((r) => r.watching).toList(),
    };

/// [tags] against the filter's, by the rule the Library uses too.
bool _feedTagsPass(Iterable<String> tags, FeedFilter filter) =>
    tagsPass(tags, include: filter.wanted, exclude: filter.unwanted, all: !filter.anyWanted);

/// Search and tags.
bool matchesFeedFilter(FeedRow row, FeedFilter filter) {
  final item = row.item;
  if (filter.query.trim().isNotEmpty && !matchesWords(filter.query, [item.title, item.developer])) return false;
  return _feedTagsPass(item.tags, filter);
}

final feedAllRowsProvider = Provider<List<FeedRow>>((ref) {
  final ud = ref.watch(userDataProvider);
  final seen = ref.watch(settingsProvider.select((s) => s.feedSeenAt));
  final hidden = ref.watch(feedFilterProvider.select((f) => f.hiddenSites));
  return buildFeedRows(
    items: ref.watch(feedProvider).items,
    matcher: ref.watch(feedMatcherProvider),
    possible: ref.watch(possibleUpdatesProvider),
    hiddenSites: hidden,
    watching: ud.watching,
    muted: ud.muted,
    youHave: (g) => releasesYouHave(g, ud),
    seenAt: DateTime.tryParse(seen ?? ''),
  );
});

/// What the Feed tab shows.
final feedRowsProvider = Provider<List<FeedRow>>((ref) {
  final filter = ref.watch(feedFilterProvider);
  return shelfRows(ref.watch(feedAllRowsProvider), filter.shelf)
      .where((r) => matchesFeedFilter(r, filter))
      .toList();
});

/// The Spotlight: updates for your games first, then new games.
List<FeedRow> pickSpotlight(List<FeedRow> rows) {
  final picks = <FeedRow>[];
  final titles = <String>{};
  void take(Iterable<FeedRow> from) {
    for (final row in from) {
      if (picks.length == 4) return;
      if (row.item.coverUrl.isEmpty) continue;
      if (titles.add(feedTitleKey(row.item.title))) picks.add(row);
    }
  }

  take(rows.where((r) => r.newer));
  take(rows.where((r) => r.item.isNewGame));
  take(rows);
  return picks;
}

/// The Feed's items. Everything that shows or searches the Feed's items reads
/// them here or from [buildFeedRows].
final listedFeedItemsProvider = Provider<List<RawFeedItem>>((ref) {
  return ref.watch(feedProvider.select((f) => f.items));
});

/// Releases older than the Feed's ten days, newest first, from the release
/// history, on the sites the filter hasn't left out and on the shelf that's
/// open. Search and tags aren't applied: the history keeps no tags.
final earlierReleasesProvider = Provider<List<ReleaseEntry>>((ref) {
  final (hidden, shelf) = ref.watch(feedFilterProvider.select((f) => (f.hiddenSites, f.shelf)));
  final items = ref.watch(feedProvider.select((f) => f.items));
  final muted = ref.watch(userDataProvider.select((u) => u.muted));
  final releases = ref.watch(releaseHistoryProvider).history.earlier(
        DateTime.now().subtract(feedWindow),
        onFeed: {
          for (final i in items)
            if (!hidden.contains(i.source)) FeedService.releaseKey(i),
        },
        muted: muted,
        hiddenSites: hidden,
      );
  List<ReleaseEntry> ofKind(FeedKind kind) => [for (final e in releases) if (e.kind == kind) e];
  switch (shelf) {
    case FeedShelf.all:
      return releases;
    case FeedShelf.newGames:
      return ofKind(FeedKind.newGame);
    case FeedShelf.updates:
      return ofKind(FeedKind.update);
    case FeedShelf.complete:
      return ofKind(FeedKind.complete);
    case FeedShelf.myGames:
      final matcher = ref.watch(feedMatcherProvider);
      return [for (final e in releases) if (matcher.match(earlierItem(e)).$1 != null) e];
    case FeedShelf.watching:
      final watching = ref.watch(userDataProvider.select((u) => u.watching));
      return [for (final e in releases) if (watching.contains(feedTitleKey(e.title))) e];
  }
});

/// Finds the library's games for releases on the Feed.
final feedMatcherProvider = Provider<FeedMatcher>((ref) {
  ref.watch(userDataProvider.select((u) => u.rejectedThreads));
  final ud = ref.read(userDataProvider);
  return FeedMatcher(
    ref.watch(libraryGroupsProvider),
    ref.watch(confirmedTitleLinksProvider),
    rejected: (g) => rejectedThreadsOf(ud, g),
  );
});

/// The Feed items for a title, newest first, across every site.
final feedForGameProvider = Provider.family<List<RawFeedItem>, String>((ref, titleKey) {
  return ref.watch(listedFeedItemsProvider).where((i) => feedTitleKey(i.title) == titleKey).toList();
});

/// One tag in the Feed's filter list (#61).
typedef FeedTag = ({String key, String label, int count, bool added});

/// Every tag on [items], merged by spelling (see [tagKey]) and listed A to Z:
/// shown in its most common spelling, with how many releases have it. Tags
/// in [added] (the user's own) and in [picked] (keys chosen in the filter)
/// are always listed, with a count of 0 while no release has them.
List<FeedTag> feedTagList(Iterable<RawFeedItem> items, {List<String> added = const [], Set<String> picked = const {}}) {
  final counts = <String, int>{};
  final spellings = <String, Map<String, int>>{};
  for (final item in items) {
    final seen = <String>{};
    for (final raw in item.tags) {
      final tag = raw.trim();
      final key = tagKey(tag);
      if (key.isEmpty) continue;
      final spelled = spellings.putIfAbsent(key, () => {});
      spelled[tag.toLowerCase()] = (spelled[tag.toLowerCase()] ?? 0) + 1;
      if (seen.add(key)) counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  String label(String key) {
    final s = spellings[key];
    if (s == null || s.isEmpty) return key;
    final best = s.entries.toList()..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
    return best.first.key;
  }

  final addedKeys = {for (final t in added) tagKey(t): t.trim()};
  final keys = {...counts.keys, ...addedKeys.keys, ...picked}..removeWhere((k) => k.isEmpty);
  final list = [
    for (final k in keys)
      (key: k, label: counts.containsKey(k) ? label(k) : (addedKeys[k] ?? k).toLowerCase(), count: counts[k] ?? 0, added: addedKeys.containsKey(k)),
  ];
  list.sort((a, b) => a.label.compareTo(b.label));
  return list;
}

/// The sites a Feed search asks (#58): the enabled ones the filter hasn't
/// left out.
final siteSearchSitesProvider = Provider<Set<String>>((ref) {
  final s = ref.watch(settingsProvider);
  final hidden = ref.watch(feedFilterProvider.select((f) => f.hiddenSites));
  return {
    if (s.feedSourceF95) 'f95zone',
    if (s.feedSourceLC) 'lewdcorner',
    if (s.feedSourceAzc) 'azc',
  }.difference(hidden);
});

/// What a Feed search found, as rows: one per game (the Feed's rule), leaving
/// out games the Feed's own rows show in that version or a newer one, and passed through
/// the shelf and tag filters like the Feed's rows. The search text itself
/// isn't re-applied: a site may match words a title doesn't spell out.
final siteSearchRowsProvider = Provider<List<FeedRow>>((ref) {
  final search = ref.watch(siteSearchProvider);
  if (search.items.isEmpty) return const [];
  final ud = ref.watch(userDataProvider);
  final filter = ref.watch(feedFilterProvider);
  final seen = ref.watch(settingsProvider.select((s) => s.feedSeenAt));
  final shown = {for (final r in ref.watch(feedRowsProvider)) feedGameKey(r.item): r.version};
  bool isShown(FeedRow r) {
    final version = shown[feedGameKey(r.item)];
    return version != null && (compareReleases(r.version, version) ?? 0) <= 0;
  }

  final rows = buildFeedRows(
    items: search.items,
    matcher: ref.watch(feedMatcherProvider),
    possible: ref.watch(possibleUpdatesProvider),
    hiddenSites: filter.hiddenSites,
    watching: ud.watching,
    muted: ud.muted,
    youHave: (g) => releasesYouHave(g, ud),
    seenAt: DateTime.tryParse(seen ?? ''),
  );
  final unfiltered = filter.copyWith(query: '');
  return shelfRows(rows, filter.shelf)
      .where((r) => !isShown(r) && matchesFeedFilter(r, unfiltered))
      .toList();
});

/// Whether every word of [query] is in one of [texts], in any order.
bool matchesWords(String query, Iterable<String> texts) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final all = texts.join('\n').toLowerCase();
  return words.isNotEmpty && words.every(all.contains);
}

/// Library games a Feed search finds by title or developer, besides those
/// already on screen as a release, with the tag filter on their own tags.
/// Nothing is asked online. They have no kind, so other shelves leave them out.
final feedLibraryMatchesProvider = Provider<List<GameGroup>>((ref) {
  final filter = ref.watch(feedFilterProvider);
  final query = filter.query.trim();
  if (query.isEmpty) return const [];
  if (filter.shelf != FeedShelf.all && filter.shelf != FeedShelf.myGames) return const [];
  final ud = ref.watch(userDataProvider);
  final shown = {
    for (final r in [...ref.watch(feedRowsProvider), ...ref.watch(currentSiteSearchRowsProvider)]) ?r.game?.baseKey,
  };
  return [
    for (final g in ref.watch(libraryGroupsProvider))
      if (g.versions.isNotEmpty &&
          !ud.hidden.contains(g.baseKey) &&
          !shown.contains(g.baseKey) &&
          matchesWords(query, [g.effectiveTitle, g.effectiveDeveloper]) &&
          _feedTagsPass(groupTags(g, ud), filter))
        g,
  ]..sort((a, b) => a.effectiveTitle.toLowerCase().compareTo(b.effectiveTitle.toLowerCase()));
});

/// Older releases a Feed search finds in the release history, newest first,
/// on the sites and shelf the filter shows. The history keeps no tags, so
/// including one leaves them out.
final feedEarlierMatchesProvider = Provider<List<ReleaseEntry>>((ref) {
  final filter = ref.watch(feedFilterProvider);
  final query = filter.query.trim();
  if (query.isEmpty || !_feedTagsPass(const [], filter)) return const [];
  // A search online also adds what it finds to the history: shown once.
  final shown = {
    for (final r in ref.watch(currentSiteSearchRowsProvider)) (feedTitleKey(r.item.title), feedVersionKey(r.item)),
  };
  return [
    for (final e in ref.watch(earlierReleasesProvider))
      if (!shown.contains((feedTitleKey(e.title), e.version.toLowerCase().replaceFirst(RegExp(r'^v\.?'), '').trim())) &&
          matchesWords(query, [e.title, e.developer]))
        e,
  ];
});

/// The online results for what's in the search box now; empty until asked.
final currentSiteSearchRowsProvider = Provider<List<FeedRow>>((ref) {
  final query = ref.watch(feedFilterProvider.select((f) => f.query)).trim();
  final search = ref.watch(siteSearchProvider);
  if (query.isEmpty || !search.done || !search.isFor(query, ref.watch(siteSearchSitesProvider))) return const [];
  return ref.watch(siteSearchRowsProvider);
});

/// [entry] as a Feed item, so its game page and Get work from its thread.
RawFeedItem earlierItem(ReleaseEntry entry) {
  final first = entry.earliest;
  final site = first?.key ?? '', url = first?.value.url ?? '';
  return RawFeedItem(
    id: '$site::$url',
    source: site,
    sourceLabel: siteName(site),
    title: entry.title,
    rawBody: [
      if (entry.version.isNotEmpty) 'Version: ${entry.version}',
      if (entry.kind == FeedKind.complete) 'Kind: complete',
    ].join('\n'),
    url: url,
    publishedAt: entry.releasedAt,
    author: entry.developer,
  );
}

/// The Feed's online search as its button shows it, on the PC and on the
/// phone (#82): what it says, whether it can be pressed, and how it's going.
typedef SiteSearchPrompt = ({String label, bool can, bool busy, String note, String? warning});

final siteSearchPromptProvider = Provider<SiteSearchPrompt>((ref) {
  final query = ref.watch(feedFilterProvider.select((f) => f.query)).trim();
  final sites = ref.watch(siteSearchSitesProvider);
  final locked = ref.watch(settingsProvider.select((s) => s.lockdown));
  final search = ref.watch(siteSearchProvider);
  final current = search.isFor(query, sites);
  final busy = current && search.busy;
  final done = current && search.done;
  final found = ref.watch(currentSiteSearchRowsProvider).length;
  final filtered = ref.watch(feedFilterProvider
      .select((f) => f.shelf != FeedShelf.all || f.wanted.isNotEmpty || f.unwanted.isNotEmpty));
  final names = [for (final s in sites) siteName(s)];
  final where = names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  return (
    label: busy ? 'Searching online' : done ? 'Search online again' : 'Search online sources',
    can: query.isNotEmpty && !locked && sites.isNotEmpty && !busy,
    busy: busy,
    note: locked
        ? "You're offline. Go online to search the sites."
        : names.isEmpty
            ? 'No site is ticked in the filters.'
            : busy
                ? 'Asking $where for "$query".'
                : done && found == 0 && search.items.isNotEmpty && filtered
                    ? 'The sites answered, but nothing more passes your filters.'
                    : done && found == 0
                        ? "Nothing more on $where beyond what's here."
                        : done
                            ? 'Releases from the last ten days join the Feed, and every one is kept in the release history.'
                            : 'Looks for "$query" on $where.',
    warning: done && search.failed.isNotEmpty
        ? "${[for (final s in search.failed) siteName(s)].join(' and ')} didn't answer."
        : null,
  );
});

/// Asks the sites for what's in the search box, unless they can't be asked or
/// already have been.
void searchFeedOnline(T Function<T>(ProviderListenable<T>) read) {
  final query = read(feedFilterProvider).query.trim();
  final sites = read(siteSearchSitesProvider);
  if (query.isEmpty || sites.isEmpty || read(settingsProvider).lockdown) return;
  final search = read(siteSearchProvider);
  if (search.isFor(query, sites) && (search.busy || search.done)) return;
  read(siteSearchProvider.notifier).search(query, sites);
}
