import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/feed_item.dart';
import '../models/game_group.dart';
import '../providers/downloads_provider.dart';
import '../providers/feed_provider.dart';
import '../providers/feed_view_provider.dart';
import '../providers/library_provider.dart';
import '../providers/notification_provider.dart';
import '../providers/settings_provider.dart';
import '../services/fetch_merge.dart' show tagKey;
import '../services/release_history.dart';
import '../providers/shell_provider.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import '../widgets/common/art.dart';
import '../widgets/common/art_card.dart';
import '../widgets/common/kit.dart';
import '../widgets/game/game_actions.dart';
import '../widgets/modals/settings_modal.dart';

/// Discovery, versions and getting games, in one place: a Spotlight, then every
/// release in time order. Every site gets the same card and the same place in
/// the order, so no site gets a better deal than another.
class FeedScreen extends ConsumerStatefulWidget {
  const FeedScreen({super.key});

  @override
  ConsumerState<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends ConsumerState<FeedScreen> {
  bool _panelOpen = false;
  final _scroll = ScrollController();
  final _earlierHead = GlobalKey();

  /// Months opened or closed by hand. The newest starts open.
  final _months = <String, bool>{};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showEarlier() {
    void go() {
      final head = _earlierHead.currentContext;
      if (head != null) Scrollable.ensureVisible(head);
    }

    go();
    // The list view above only estimates its length until it's been laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) => go());
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    if (!settings.feedEnabled) return const _FeedOff();

    final feed = ref.watch(feedProvider);
    final all = ref.watch(feedAllRowsProvider);
    final rows = ref.watch(feedRowsProvider);
    final filter = ref.watch(feedFilterProvider);
    final spotlight = pickSpotlight(all);
    final size = MediaQuery.sizeOf(context);
    final pad = _panelOpen && size.width > 900 ? 348.0 : AppLayout.gutter;
    final days = groupByDay(rows);
    // Filters don't reach the older releases, so they only follow the whole Feed.
    final plain = filter.shelf == FeedShelf.all && filter.query.trim().isEmpty && filter.active == 0;
    final earlier = plain ? groupByMonth(ref.watch(earlierReleasesProvider)) : const <(String, List<ReleaseEntry>)>[];

    final searching = filter.query.trim().isNotEmpty;
    final online = ref.watch(currentSiteSearchRowsProvider);
    final mine = ref.watch(feedLibraryMatchesProvider);
    final older = ref.watch(feedEarlierMatchesProvider);
    // New words, new results: start from the top of them.
    ref.listen(feedFilterProvider.select((f) => f.query.trim()), (_, _) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });

    return Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          slivers: [
            // Kept in place while searching, empty: the search box below keeps
            // its focus, and the results start at the top.
            SliverToBoxAdapter(
              child: spotlight.isEmpty || searching
                  ? const SizedBox.shrink()
                  : _FeedSpotlight(rows: spotlight, height: Spotlight.heightFor(size.height)),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _ShelvesHeader(
                child: _Shelves(
                  all: all,
                  filter: filter,
                  rightPad: pad,
                  panelOpen: _panelOpen,
                  onPanel: () => setState(() => _panelOpen = !_panelOpen),
                  earlier: earlier.fold(0, (n, m) => n + m.$2.length),
                  onEarlier: _showEarlier,
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(AppLayout.gutter, 6, pad, 0),
              sliver: SliverToBoxAdapter(child: _Notices(feed: feed, locked: settings.lockdown)),
            ),
            // Ask the sites themselves (#58), above the results so it's in
            // sight while typing. What they answer goes right under it.
            if (searching) ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppLayout.gutter, 14, pad, 0),
                sliver: const SliverToBoxAdapter(child: _SiteSearch()),
              ),
              if (online.isNotEmpty) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                  sliver: SliverToBoxAdapter(child: _DayHead(label: 'Found online', count: online.length, first: true)),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                  sliver: _FeedWall(rows: online, list: filter.list),
                ),
              ],
            ],
            if (days.isEmpty) ...[
              if (!searching || (online.isEmpty && mine.isEmpty && older.isEmpty))
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, searching ? 0 : 110),
                  sliver: SliverToBoxAdapter(child: _Empty(loading: feed.isLoading, filter: filter)),
                ),
            ] else
              for (final (index, day) in days.indexed) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                  sliver: SliverToBoxAdapter(child: _DayHead(label: day.$1, count: day.$2.length, first: index == 0 && online.isEmpty)),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, index == days.length - 1 && earlier.isEmpty && !searching ? 110 : 0),
                  sliver: _FeedWall(rows: day.$2, list: filter.list),
                ),
              ],
            if (earlier.isNotEmpty) ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppLayout.gutter, 24, pad, 0),
                sliver: SliverToBoxAdapter(
                  child: _EarlierHead(key: _earlierHead, onTop: () => _scroll.jumpTo(0)),
                ),
              ),
              for (final (index, month) in earlier.indexed) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                  sliver: SliverToBoxAdapter(
                    child: _MonthHead(
                      label: month.$1,
                      count: month.$2.length,
                      open: _months[month.$1] ?? index == 0,
                      onTap: () => setState(() => _months[month.$1] = !(_months[month.$1] ?? index == 0)),
                    ),
                  ),
                ),
                if (_months[month.$1] ?? index == 0)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 8),
                    sliver: SliverFixedExtentList.builder(
                      itemExtent: _EarlierRow.height,
                      itemCount: month.$2.length,
                      itemBuilder: (context, i) => _EarlierRow(entry: month.$2[i]),
                    ),
                  ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 110)),
            ],
            // The rest of what's already on this PC.
            if (mine.isNotEmpty) ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                sliver: SliverToBoxAdapter(
                    child: _DayHead(label: 'In your library', noun: 'game', count: mine.length, first: days.isEmpty && online.isEmpty)),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                sliver: SliverList.builder(itemCount: mine.length, itemBuilder: (context, i) => _LibraryRow(game: mine[i])),
              ),
            ],
            if (older.isNotEmpty) ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                sliver: SliverToBoxAdapter(
                    child: _DayHead(
                        label: 'Earlier releases', count: older.length, first: days.isEmpty && online.isEmpty && mine.isEmpty)),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppLayout.gutter, 0, pad, 0),
                sliver: SliverFixedExtentList.builder(
                  itemExtent: _EarlierRow.height,
                  itemCount: older.length,
                  itemBuilder: (context, i) => _EarlierRow(entry: older[i], year: true),
                ),
              ),
            ],
            if (searching) const SliverToBoxAdapter(child: SizedBox(height: 110)),
          ],
        ),
        if (_panelOpen)
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: 320,
            child: _FilterPanel(onClose: () => setState(() => _panelOpen = false)),
          ),
      ],
    );
  }
}

/// Releases as a wall of cards, or as lines.
class _FeedWall extends StatelessWidget {
  final List<FeedRow> rows;
  final bool list;
  const _FeedWall({required this.rows, required this.list});

  @override
  Widget build(BuildContext context) => list
      ? SliverList.builder(itemCount: rows.length, itemBuilder: (context, i) => _FeedListRow(row: rows[i]))
      : SliverLayoutBuilder(builder: (context, c) {
          final wall = wallColumns(c.crossAxisExtent, 272);
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: wall.columns,
              crossAxisSpacing: 18,
              mainAxisSpacing: 20,
              mainAxisExtent: ArtCard.heightFor(wall.cardWidth),
            ),
            itemCount: rows.length,
            itemBuilder: (context, i) => FeedCard(row: rows[i]),
          );
        });
}

/// Rows under Today, Yesterday, Earlier this week and Older.
List<(String, List<FeedRow>)> groupByDay(List<FeedRow> rows, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  final today = DateTime(clock.year, clock.month, clock.day);
  final groups = <String, List<FeedRow>>{};
  for (final row in rows) {
    final at = row.item.publishedAt?.toLocal();
    final days = at == null ? 99 : today.difference(DateTime(at.year, at.month, at.day)).inDays;
    final label = days <= 0
        ? 'Today'
        : days == 1
            ? 'Yesterday'
            : days < 7
                ? 'Earlier this week'
                : 'Older';
    groups.putIfAbsent(label, () => []).add(row);
  }
  return [
    for (final label in const ['Today', 'Yesterday', 'Earlier this week', 'Older'])
      if (groups[label] != null) (label, groups[label]!),
  ];
}

// ── Spotlight ─────────────────────────────────────────────────────────────────

class _FeedSpotlight extends ConsumerStatefulWidget {
  final List<FeedRow> rows;
  final double height;
  const _FeedSpotlight({required this.rows, required this.height});

  @override
  ConsumerState<_FeedSpotlight> createState() => _FeedSpotlightState();
}

class _FeedSpotlightState extends ConsumerState<_FeedSpotlight> {
  int _index = 0;
  bool _hold = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      final showing = ref.read(activeTabProvider) == AppTab.feed && ref.read(gamePageProvider) == null;
      if (_hold || still || !showing || widget.rows.length < 2) return;
      setState(() => _index = (_index + 1) % widget.rows.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final row = rows[_index % rows.length];
    final item = row.item;
    final art = feedArt(row, ref);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setAmbientRest(ref, AppTab.feed, art);
    });

    final age = ageText(item.publishedAt);
    final meta = [siteName(item.source), if (age.isNotEmpty) '$age ago'].join(' · ');
    return MouseRegion(
      onEnter: (_) => _hold = true,
      onExit: (_) => _hold = false,
      child: Spotlight(
        art: art,
        height: widget.height,
        eyebrow: row.newer
            ? 'New version for your game'
            : item.kind == FeedKind.newGame
                ? 'New game'
                : 'Just updated',
        eyebrowNew: row.newer,
        title: row.game?.effectiveTitle ?? item.title,
        blurb: row.game?.newestMeta((v) => v.metaSynopsis) ?? item.overview,
        versionLine: _VersionLine(row: row, meta: meta),
        actions: [
          FeedPrimaryButton(row: row, small: false),
          VpButton(
            label: 'View game',
            tone: VpTone.glass,
            onTap: () => openGame(ref, baseKey: row.game?.baseKey, item: item),
          ),
        ],
        trailing: rows.length < 2
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, r) in rows.indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    _RailThumb(
                      art: feedArt(r, ref),
                      title: r.item.title,
                      on: i == _index % rows.length,
                      onTap: () => setState(() => _index = i),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

class _VersionLine extends StatelessWidget {
  final FeedRow row;
  final String meta;
  const _VersionLine({required this.row, required this.meta});

  @override
  Widget build(BuildContext context) {
    final mono = AppText.mono(fontSize: 13, height: 1, fontWeight: FontWeight.w500, color: AppColors.onArtSoft);
    final version = row.version.isEmpty ? '' : fmtVersion(row.version);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        if (row.newer) ...[
          Text(fmtVersion(row.installed), style: mono),
          Text('→', style: mono),
        ],
        if (version.isNotEmpty) Text(version, style: mono.copyWith(color: AppColors.newVersion)),
        Text(meta, style: AppText.ui(fontSize: 13, height: 1, color: AppColors.onArtMuted)),
      ],
    );
  }
}

class _RailThumb extends StatelessWidget {
  final String art;
  final String title;
  final bool on;
  final VoidCallback onTap;
  const _RailThumb({required this.art, required this.title, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      label: title,
      selected: on,
      radius: const BorderRadius.all(Radius.circular(6)),
      builder: (context, states) => AnimatedOpacity(
        duration: AppMotion.of(context, AppMotion.select),
        opacity: on || states.contains(WidgetState.hovered) ? 1 : 0.72,
        child: Container(
          width: 118,
          height: 66,
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.all(Radius.circular(6)),
            boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 6))],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GameArt(source: art, decodeWidth: 160),
              if (on) Positioned(left: 0, right: 0, bottom: 0, child: Container(height: 3, color: AppColors.accent)),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Shelves ───────────────────────────────────────────────────────────────────

class _ShelvesHeader extends SliverPersistentHeaderDelegate {
  static const height = 52.0;

  final Widget child;
  _ShelvesHeader({required this.child});

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => child;

  @override
  bool shouldRebuild(_ShelvesHeader old) => true;
}

class _Shelves extends ConsumerWidget {
  final List<FeedRow> all;
  final FeedFilter filter;
  final double rightPad;
  final bool panelOpen;
  final VoidCallback onPanel;

  /// How many older releases are listed below the Feed's ten days.
  final int earlier;
  final VoidCallback onEarlier;

  const _Shelves({
    required this.all,
    required this.filter,
    required this.rightPad,
    required this.panelOpen,
    required this.onPanel,
    required this.earlier,
    required this.onEarlier,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = all.where((r) => matchesFeedFilter(r, filter)).toList();
    void set(FeedFilter Function(FeedFilter) change) => ref.read(feedFilterProvider.notifier).update(change);

    return Container(
      height: _ShelvesHeader.height,
      padding: EdgeInsets.fromLTRB(AppLayout.gutter, 9, rightPad, 9),
      decoration: BoxDecoration(
        color: AppColors.bgPrimary.withValues(alpha: 0.92),
        border: Border(bottom: BorderSide(color: AppColors.border.withValues(alpha: 0.6))),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final shelf in FeedShelf.values) ...[
                    if (shelf == FeedShelf.myGames)
                      Container(
                        width: 1,
                        height: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        color: AppColors.border,
                      ),
                    VpShelf(
                      label: shelf.label,
                      count: shelfRows(base, shelf).length,
                      selected: filter.shelf == shelf,
                      onTap: () => set((f) => f.copyWith(shelf: shelf)),
                    ),
                    const SizedBox(width: 2),
                  ],
                  // Not a shelf: jumps down to the older releases.
                  if (earlier > 0) VpShelf(label: 'Earlier', count: earlier, selected: false, onTap: onEarlier),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          VpField(
            hint: 'Search the Feed',
            icon: Icons.search,
            value: filter.query,
            width: MediaQuery.sizeOf(context).width < 1100 ? 150 : 220,
            onChanged: (v) => set((f) => f.copyWith(query: v)),
            onSubmitted: (_) => _searchOnline(ref),
          ),
          const SizedBox(width: 6),
          VpTool(label: 'Filters', icon: Icons.tune, on: panelOpen, count: filter.active, onTap: onPanel),
          const SizedBox(width: 6),
          VpSegmented<bool>(
            value: filter.list,
            options: const [
              (false, Icons.grid_view_rounded, 'Cards'),
              (true, Icons.view_list_rounded, 'List'),
            ],
            onChanged: (v) => set((f) => f.copyWith(list: v)),
          ),
        ],
      ),
    );
  }
}

// ── Wall ──────────────────────────────────────────────────────────────────────

/// What the Feed couldn't do, said plainly above the list.
class _Notices extends StatelessWidget {
  final FeedState feed;
  final bool locked;
  const _Notices({required this.feed, required this.locked});

  @override
  Widget build(BuildContext context) {
    final saved = feed.lastRefreshed == null ? 'the saved list' : 'the list saved ${_ago(feed.lastRefreshed!)}';
    final lines = <(IconData, String)>[
      if (locked) (Icons.lock_outline, 'Lockdown is on, so this is $saved. Downloads and Refresh need you to go online.'),
      if (feed.error != null) (Icons.error_outline, "The Feed couldn't refresh, so this is $saved."),
      for (final e in feed.problems.entries)
        (
          Icons.info_outline,
          switch (e.value) {
            'public' => "${siteName(e.key)}'s full list didn't answer. Refresh in a while, or check your login under Settings, Network.",
            'behind' => "${siteName(e.key)} stopped answering partway back. The next refresh picks up from there.",
            'threads' => "Some of ${siteName(e.key)}'s threads wouldn't open, so their cards wait for the next refresh.",
            _ => "${siteName(e.key)} couldn't be reached. Its earlier releases are still here.",
          },
        ),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (icon, text) in lines)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: AppColors.bgCard.withValues(alpha: 0.85),
                border: Border.all(color: AppColors.border),
                borderRadius: AppRadius.borderMd,
              ),
              child: Row(
                children: [
                  Icon(icon, size: 15, color: AppColors.textMuted),
                  const SizedBox(width: 9),
                  Expanded(child: Text(text, style: AppText.body(color: AppColors.textSecondary))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _ago(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} hr ago';
  return '${d.inDays} d ago';
}

class _DayHead extends ConsumerWidget {
  final String label;
  final int count;
  final bool first;

  /// What is counted.
  final String noun;
  const _DayHead({required this.label, required this.count, required this.first, this.noun = 'release'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(feedProvider);
    final locked = ref.watch(lockdownProvider);
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 12),
      child: Row(
        children: [
          Text(label, style: AppText.display(fontSize: 23, height: 1.1, color: AppColors.textPrimary)),
          const SizedBox(width: 10),
          Text('$count $noun${count == 1 ? '' : 's'}', style: AppText.body(color: AppColors.textMuted)),
          const Spacer(),
          if (first) ...[
            VpButton(
              label: 'Mark all seen',
              tone: VpTone.quiet,
              small: true,
              onTap: () {
                ref.read(settingsProvider.notifier).markFeedSeen();
                ref.read(notificationProvider.notifier).info('Everything is marked as seen');
              },
            ),
            Container(width: 1, height: 18, margin: const EdgeInsets.symmetric(horizontal: 6), color: AppColors.border),
            const _RefreshClock(),
            const SizedBox(width: 4),
            VpButton(
              label: feed.isLoading ? 'Refreshing' : 'Refresh',
              tone: VpTone.quiet,
              small: true,
              busy: feed.isLoading,
              tooltip: locked ? 'Refresh needs you to go online' : null,
              onTap: locked ? null : () => ref.read(feedProvider.notifier).refresh(),
            ),
          ],
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final bool loading;
  final FeedFilter filter;
  const _Empty({required this.loading, required this.filter});

  @override
  Widget build(BuildContext context) {
    final watching = filter.shelf == FeedShelf.watching;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(loading ? 'Getting the latest releases' : 'Nothing here yet',
              style: AppText.display(fontSize: 23, height: 1.1, color: AppColors.textPrimary)),
          const SizedBox(height: 8),
          Text(
            loading
                ? 'This takes a few seconds the first time.'
                : watching
                    ? 'Point at a game and press the eye to watch it. New versions will show up here.'
                    : filter.query.trim().isNotEmpty
                        ? 'Nothing on this PC matches "${filter.query.trim()}". Search the online sources to look further.'
                        : 'No releases match these filters.',
            style: AppText.body(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _FeedOff extends ConsumerWidget {
  const _FeedOff();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('The Feed is off', style: AppText.title()),
          const SizedBox(height: 8),
          Text('It shows new releases and updates for your games from the sites you choose.',
              style: AppText.body(color: AppColors.textSecondary)),
          const SizedBox(height: 16),
          VpButton(
            label: 'Turn on the Feed',
            tone: VpTone.primary,
            onTap: () => ref.read(settingsProvider.notifier).setFeedEnabled(true),
          ),
          const SizedBox(height: 8),
          VpButton(label: 'Open Settings', tone: VpTone.quiet, onTap: () => showSettingsModal(context)),
        ],
      ),
    );
  }
}

const _kindLabels = {
  FeedKind.newGame: 'New game',
  FeedKind.update: 'Update',
  FeedKind.complete: 'Complete',
};

/// A release as a card.
class FeedCard extends ConsumerWidget {
  final FeedRow row;

  /// A line under the subtitle (Home says why it picked the game, #69).
  final String? note;
  const FeedCard({super.key, required this.row, this.note});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = row.item;
    final titleKey = feedTitleKey(item.title);
    final job = ref.watch(downloadsProvider.select((jobs) => jobFor(jobs, item.title)));
    final art = feedArt(row, ref);
    final at = item.publishedAt;

    final kind = item.kind == FeedKind.newGame
        ? VpBadge(label: 'New game', fill: AppColors.accent, color: AppColors.onAccent)
        : item.kind == FeedKind.complete
            ? const VpBadge(label: 'Complete', fill: Color(0xEBE6EBF2), color: Color(0xFF141821))
            : const VpBadge(label: 'Update');

    return ArtCard(
      art: art,
      title: row.game?.effectiveTitle ?? item.title,
      subtitle: [item.developer, siteName(item.source)].where((s) => s.isNotEmpty).join(' · '),
      time: at == null ? null : '${ageText(at)} ago',
      timeTooltip: at == null ? null : releaseTime(at),
      dot: row.fresh,
      topLeft: kind,
      topRight: feedRelationChip(row, job),
      version: row.version.isEmpty ? null : fmtVersion(row.version),
      peekText: item.tags.isEmpty ? 'Open for details' : item.tags.take(4).join(', '),
      note: note,
      semanticLabel: '${item.title}${row.version.isEmpty ? '' : ', ${fmtVersion(row.version)}'}',
      onOpen: () => openGame(ref, baseKey: row.game?.baseKey, item: item),
      onHover: (on) => setAmbientHover(ref, on ? art : null),
      actions: [
        if (job == null) FeedPrimaryButton(row: row) else const SizedBox.shrink(),
        if (!row.inLibrary)
          VpIconButton(
            icon: Icons.visibility_outlined,
            tooltip: row.watching ? 'Stop watching' : 'Watch this game',
            onArt: true,
            selected: row.watching,
            onTap: () => toggleWatch(ref, item),
          ),
        VpIconButton(
          icon: Icons.notifications_off_outlined,
          tooltip: 'Mute this game',
          onArt: true,
          onTap: () {
            ref.read(userDataProvider.notifier).setMuted(titleKey, true);
            ref.read(notificationProvider.notifier).info('${item.title} is muted');
          },
        ),
      ],
    );
  }
}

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

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// Older releases under the month they came out, in the order given.
List<(String, List<ReleaseEntry>)> groupByMonth(List<ReleaseEntry> releases) {
  final months = <String, List<ReleaseEntry>>{};
  for (final r in releases) {
    final at = r.releasedAt.toLocal();
    months.putIfAbsent('${_monthNames[at.month - 1]} ${at.year}', () => []).add(r);
  }
  return [for (final m in months.entries) (m.key, m.value)];
}

class _EarlierHead extends StatelessWidget {
  final VoidCallback onTop;
  const _EarlierHead({super.key, required this.onTop});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Earlier releases', style: AppText.display(fontSize: 23, height: 1.1, color: AppColors.textPrimary)),
                  const SizedBox(height: 4),
                  Text('Older than ten days, without their art.', style: AppText.meta(color: AppColors.textMuted)),
                ],
              ),
            ),
            VpButton(label: 'Back to top', icon: Icons.arrow_upward, tone: VpTone.quiet, small: true, onTap: onTop),
          ],
        ),
      );
}

class _MonthHead extends StatelessWidget {
  final String label;
  final int count;
  final bool open;
  final VoidCallback onTap;
  const _MonthHead({required this.label, required this.count, required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        label: '$label, $count release${count == 1 ? '' : 's'}, ${open ? 'open' : 'closed'}',
        radius: const BorderRadius.all(Radius.circular(8)),
        builder: (context, states) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          decoration: BoxDecoration(
            color: states.contains(WidgetState.hovered) ? AppColors.bgHover : Colors.transparent,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
          ),
          child: Row(
            children: [
              Icon(open ? Icons.expand_more : Icons.chevron_right, size: 18, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Text(label, style: AppText.display(fontSize: 17, height: 1.2, color: AppColors.textPrimary)),
              const SizedBox(width: 10),
              Text('$count', style: AppText.body(color: AppColors.textMuted)),
            ],
          ),
        ),
      );
}

/// An older release: one line, no art. Opens its game page.
class _EarlierRow extends ConsumerWidget {
  static const height = 34.0;

  final ReleaseEntry entry;

  /// Says the year too, where no month heading does.
  final bool year;
  const _EarlierRow({required this.entry, this.year = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = earlierItem(entry);
    final game = ref.watch(feedMatcherProvider).match(item).$1;
    final at = entry.releasedAt.toLocal();
    Widget cell(String text, TextStyle style) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Pressable(
      onTap: () => openGame(ref, baseKey: game?.baseKey, item: item),
      label: entry.title,
      radius: const BorderRadius.all(Radius.circular(6)),
      builder: (context, states) => Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: states.contains(WidgetState.hovered) ? AppColors.bgHover : Colors.transparent,
          borderRadius: const BorderRadius.all(Radius.circular(6)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: year ? 92 : 56,
              child: cell('${_monthNames[at.month - 1].substring(0, 3)} ${at.day}${year ? ', ${at.year}' : ''}', AppText.meta(color: AppColors.textMuted)),
            ),
            Expanded(
              flex: 3,
              child: Row(
                children: [
                  Flexible(child: cell(game?.effectiveTitle ?? entry.title, AppText.body(fontWeight: FontWeight.w500))),
                  if (game != null) ...[
                    const SizedBox(width: 8),
                    Text('in library', style: AppText.meta(color: AppColors.textMuted)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 14),
            SizedBox(width: 110, child: cell(entry.version.isEmpty ? '' : fmtVersion(entry.version), AppText.data())),
            const SizedBox(width: 14),
            Expanded(flex: 2, child: cell(item.developer, AppText.body(color: AppColors.textSecondary))),
            const SizedBox(width: 14),
            SizedBox(
              width: 200,
              child: cell(entry.sites.keys.map(siteName).join(', '), AppText.meta(color: AppColors.textSecondary)),
            ),
          ],
        ),
      ),
    );
  }
}

/// A library game a search found that has no release on the Feed.
class _LibraryRow extends ConsumerWidget {
  final GameGroup game;
  const _LibraryRow({required this.game});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = game.latestVersion?.versionStr ?? '';
    Widget cell(String text, TextStyle style) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Pressable(
      onTap: () => openGame(ref, baseKey: game.baseKey),
      label: game.effectiveTitle,
      radius: const BorderRadius.all(Radius.circular(8)),
      builder: (context, states) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: states.contains(WidgetState.hovered) ? AppColors.bgHover : Colors.transparent,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 112,
              height: 63,
              child: ClipRRect(
                borderRadius: const BorderRadius.all(Radius.circular(5)),
                child: GameArt(source: localArt(game, ref), decodeWidth: 160),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              flex: 3,
              child: cell(game.effectiveTitle, AppText.display(fontSize: 16, height: 1.2, color: AppColors.textPrimary)),
            ),
            const SizedBox(width: 14),
            SizedBox(width: 92, child: cell(version.isEmpty ? '' : fmtVersion(version), AppText.data(fontWeight: FontWeight.w500))),
            const SizedBox(width: 14),
            Expanded(flex: 2, child: cell(game.effectiveDeveloper, AppText.body(color: AppColors.textSecondary))),
            const SizedBox(width: 14),
            VpButton(
              label: 'Play',
              icon: Icons.play_arrow_rounded,
              small: true,
              onTap: () => playGame(context, ref, game),
            ),
          ],
        ),
      ),
    );
  }
}

/// A release as a line.
class _FeedListRow extends ConsumerWidget {
  final FeedRow row;
  const _FeedListRow({required this.row});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = row.item;
    final art = feedArt(row, ref);
    final note = [
      _kindLabels[item.kind]!,
      if (row.newer) 'you have ${fmtVersion(row.installed)}' else if (row.inLibrary) 'in library',
    ].join(' · ');
    return MouseRegion(
      onEnter: (_) => setAmbientHover(ref, art),
      onExit: (_) => setAmbientHover(ref, null),
      child: Pressable(
        onTap: () => openGame(ref, baseKey: row.game?.baseKey, item: item),
        label: item.title,
        radius: const BorderRadius.all(Radius.circular(8)),
        builder: (context, states) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: states.contains(WidgetState.hovered) ? AppColors.bgHover : Colors.transparent,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 112,
                height: 63,
                child: ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(5)),
                  child: GameArt(source: art, decodeWidth: 160),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row.game?.effectiveTitle ?? item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.display(fontSize: 16, height: 1.2, color: AppColors.textPrimary)),
                    Text(note, style: AppText.meta(color: AppColors.textMuted)),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              SizedBox(
                width: 92,
                child: Text(row.version.isEmpty ? '' : fmtVersion(row.version),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.data(fontWeight: FontWeight.w500)),
              ),
              const SizedBox(width: 14),
              Expanded(
                flex: 2,
                child: Text(item.developer,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(color: AppColors.textSecondary)),
              ),
              const SizedBox(width: 14),
              SizedBox(
                width: 130,
                child: Text(siteName(item.source),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(color: AppColors.textSecondary)),
              ),
              SizedBox(
                width: 54,
                child: Tooltip(
                  message: item.publishedAt == null ? '' : releaseTime(item.publishedAt!),
                  child: Text(ageText(item.publishedAt),
                      textAlign: TextAlign.right, style: AppText.body(color: AppColors.textSecondary)),
                ),
              ),
              const SizedBox(width: 14),
              SizedBox(width: 130, child: Align(alignment: Alignment.centerRight, child: FeedPrimaryButton(row: row))),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Filters ───────────────────────────────────────────────────────────────────

class _FilterPanel extends ConsumerStatefulWidget {
  final VoidCallback onClose;
  const _FilterPanel({required this.onClose});

  @override
  ConsumerState<_FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends ConsumerState<_FilterPanel> {
  final _tagSearch = TextEditingController();
  String _tagQuery = '';

  @override
  void dispose() {
    _tagSearch.dispose();
    super.dispose();
  }

  VoidCallback get onClose => widget.onClose;

  /// Keeps the typed tag in the list for good (#61), and clears the box.
  void _addTag() {
    final tag = _tagQuery.trim();
    if (tagKey(tag).isEmpty) return;
    ref.read(settingsProvider.notifier).addFeedTag(tag);
    _tagSearch.clear();
    setState(() => _tagQuery = '');
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(feedFilterProvider);
    final settings = ref.watch(settingsProvider);
    final muted = ref.watch(userDataProvider.select((u) => u.muted));
    void set(FeedFilter Function(FeedFilter) change) => ref.read(feedFilterProvider.notifier).update(change);

    // Every tag, merged by spelling, A to Z with counts (#61).
    final starred = {for (final t in settings.favoriteTags) tagKey(t)};
    final allTags = feedTagList(ref.watch(feedAllRowsProvider).map((r) => r.item), added: settings.feedAddedTags, picked: {...filter.wanted, ...filter.unwanted});
    final queryKey = tagKey(_tagQuery);
    final tags = queryKey.isEmpty ? allTags : [for (final t in allTags) if (t.key.contains(queryKey)) t];
    final canAdd = queryKey.isNotEmpty && !allTags.any((t) => t.key == queryKey);
    final sites = [
      if (settings.feedSourceF95) 'f95zone',
      if (settings.feedSourceLC) 'lewdcorner',
      if (settings.feedSourceAzc) 'azc',
    ];

    return Container(
      decoration: BoxDecoration(
        color: AppColors.bgCard.withValues(alpha: 0.96),
        border: Border(left: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                Text('Sites', style: AppText.body(fontWeight: FontWeight.w600)),
                const SizedBox(height: 9),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final site in sites)
                    VpChip(
                      label: siteName(site),
                      selected: !filter.hiddenSites.contains(site),
                      onTap: () => set((f) => f.copyWith(
                            hiddenSites: f.hiddenSites.contains(site)
                                ? f.hiddenSites.difference({site})
                                : {...f.hiddenSites, site},
                          )),
                    ),
                ]),
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(child: Text('Tags: click to include, again to exclude', style: AppText.body(fontWeight: FontWeight.w600))),
                  const SizedBox(width: 8),
                  // As the Library's: every included tag, or any of them.
                  VpButton(
                    label: filter.anyWanted ? 'OR' : 'AND',
                    small: true,
                    tooltip: filter.anyWanted ? 'Shows releases with any of the included tags' : 'Shows releases with every included tag',
                    onTap: () => set((f) => f.copyWith(anyWanted: !f.anyWanted)),
                  ),
                ]),
                const SizedBox(height: 4),
                Text('Every tag on the Feed, with how many releases have it. Add your own to keep watching for one.',
                    style: AppText.meta(color: AppColors.textMuted)),
                const SizedBox(height: 9),
                Row(children: [
                  Expanded(
                    child: VpField(
                      hint: 'Find or add a tag',
                      icon: Icons.search,
                      controller: _tagSearch,
                      onChanged: (v) => setState(() => _tagQuery = v),
                      onSubmitted: (_) => canAdd ? _addTag() : null,
                    ),
                  ),
                  if (canAdd) ...[
                    const SizedBox(width: 8),
                    VpButton(label: 'Add', icon: Icons.add, small: true, onTap: _addTag),
                  ],
                ]),
                const SizedBox(height: 10),
                if (tags.isEmpty)
                  Text(canAdd ? 'No release has "${_tagQuery.trim()}" right now. Add it to keep it listed.' : 'No tags yet.',
                      style: AppText.meta(color: AppColors.textMuted)),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final t in tags)
                    Tooltip(
                      message: t.added ? 'Your tag, kept even when no release has it. Right-click to remove.' : '',
                      child: TapTarget(
                        onSecondaryTap: t.added ? () => ref.read(settingsProvider.notifier).removeFeedTag(t.label) : null,
                        child: VpChip(
                          label: t.added ? '+ ${t.label}' : t.label,
                          favourite: starred.contains(t.key),
                          onFavourite: () => ref.read(settingsProvider.notifier).toggleFavoriteTag(t.label),
                          count: '${t.count}',
                          selected: filter.wanted.contains(t.key),
                          excluded: filter.unwanted.contains(t.key),
                          onTap: () => set((f) {
                            final tag = t.key;
                            if (f.wanted.contains(tag)) {
                              return f.copyWith(wanted: f.wanted.difference({tag}), unwanted: {...f.unwanted, tag});
                            }
                            if (f.unwanted.contains(tag)) return f.copyWith(unwanted: f.unwanted.difference({tag}));
                            return f.copyWith(wanted: {...f.wanted, tag});
                          }),
                        ),
                      ),
                    ),
                ]),
                const SizedBox(height: 18),
                Text("Including a tag hides games without tags. Not every site lists tags in its feed.",
                    style: AppText.meta(color: AppColors.textMuted)),
                if (muted.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: VpButton(
                      label: 'Show ${muted.length} muted game${muted.length == 1 ? '' : 's'}',
                      small: true,
                      onTap: () => ref.read(userDataProvider.notifier).update((u) => u.copyWith(muted: const {})),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
            child: Row(
              children: [
                VpButton(
                  label: filter.active > 0 ? 'Clear all (${filter.active})' : 'Clear all',
                  tone: VpTone.quiet,
                  small: true,
                  onTap: () => set((f) => FeedFilter(shelf: f.shelf, query: f.query, list: f.list)),
                ),
                const Spacer(),
                VpButton(label: 'Done', small: true, onTap: onClose),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Updated 12 min ago · next in 5 hr 48 min", redrawn every few seconds so
/// it's always true. Offline it says when the list was saved; with automatic
/// refresh off, only when it was updated.
class _RefreshClock extends ConsumerStatefulWidget {
  const _RefreshClock();

  @override
  ConsumerState<_RefreshClock> createState() => _RefreshClockState();
}

class _RefreshClockState extends ConsumerState<_RefreshClock> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(feedProvider);
    final locked = ref.watch(lockdownProvider);
    final hours = ref.watch(settingsProvider.select((s) => s.feedRefreshHours));
    final last = feed.lastRefreshed;
    final now = DateTime.now();
    final parts = [last == null ? 'Never updated' : '${locked ? 'Saved' : 'Updated'} ${_ago(last)}'];
    if (!locked && !feed.isLoading) {
      final next = nextFeedRefresh(lastRefreshed: last, hours: hours, now: now);
      if (next != null) parts.add(next.difference(now).inMinutes < 1 ? 'refreshing soon' : 'next in ${_span(next.difference(now))}');
    }
    return Tooltip(
      message: hours <= 0
          ? 'Automatic refresh is off in Settings'
          : 'Refreshes on its own every $hours hours, counted from the last refresh',
      child: Text(parts.join(' · '), style: AppText.body(color: AppColors.textMuted)),
    );
  }
}

/// "5 hr 48 min", "12 min".
String _span(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  if (h == 0) return '${d.inMinutes.clamp(1, 59)} min';
  return m == 0 ? '$h hr' : '$h hr $m min';
}

/// Asks the sites for what's in the search box, unless they can't be asked or
/// already answered. Enter in the box does this too.
void _searchOnline(WidgetRef ref) {
  final query = ref.read(feedFilterProvider).query.trim();
  final sites = ref.read(siteSearchSitesProvider);
  if (query.isEmpty || sites.isEmpty || ref.read(lockdownProvider)) return;
  final search = ref.read(siteSearchProvider);
  if (search.isFor(query, sites) && (search.busy || search.done)) return;
  ref.read(siteSearchProvider.notifier).search(query, sites);
}

/// "Search online sources", over the results while something is typed in the
/// Feed's search box (#58). Nothing is asked until it's pressed; then the
/// sites the filter has ticked are, and what they find that the Feed doesn't
/// already show goes under it.
class _SiteSearch extends ConsumerWidget {
  const _SiteSearch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(feedFilterProvider.select((f) => f.query)).trim();
    final sites = ref.watch(siteSearchSitesProvider);
    final locked = ref.watch(lockdownProvider);
    final search = ref.watch(siteSearchProvider);
    final notifier = ref.read(siteSearchProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => notifier.recall(query, sites));
    final current = search.isFor(query, sites);
    final busy = current && search.busy;
    final done = current && search.done;
    final found = ref.watch(currentSiteSearchRowsProvider).length;
    final filtered = ref.watch(feedFilterProvider
        .select((f) => f.shelf != FeedShelf.all || f.wanted.isNotEmpty || f.unwanted.isNotEmpty));
    final names = [for (final s in sites) siteName(s)];
    final where = names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
    final note = locked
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
                        : 'Looks for "$query" on $where.';

    return Column(
      children: [
        VpButton(
          label: busy ? 'Searching online' : done ? 'Search online again' : 'Search online sources',
          icon: Icons.travel_explore,
          tone: VpTone.primary,
          large: true,
          busy: busy,
          onTap: locked || sites.isEmpty || busy ? null : () => notifier.search(query, sites),
        ),
        const SizedBox(height: 8),
        Text(note, textAlign: TextAlign.center, style: AppText.meta(color: AppColors.textMuted)),
        if (done && search.failed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text("${[for (final s in search.failed) siteName(s)].join(' and ')} didn't answer.",
                textAlign: TextAlign.center, style: AppText.meta(color: AppColors.warning)),
          ),
        const SizedBox(height: 6),
      ],
    );
  }
}
