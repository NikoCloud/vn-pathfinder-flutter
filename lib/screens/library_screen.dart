import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/game_group.dart';
import '../models/game_status.dart';
import '../models/user_data.dart';
import '../providers/filter_provider.dart';
import '../providers/library_provider.dart';
import '../providers/notification_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/shell_provider.dart';
import '../providers/update_provider.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import '../widgets/common/art.dart';
import '../widgets/common/art_card.dart';
import '../widgets/common/drag_handle.dart';
import '../widgets/common/kit.dart';
import '../widgets/loading_screen.dart' show backgroundLines;
import '../widgets/modals/duplicates_dialog.dart';
import '../widgets/common/shell_focus.dart';
import '../widgets/common/status_menu.dart';
import '../widgets/game/game_actions.dart';
import '../widgets/game/game_page.dart';
import '../widgets/library/game_context_menu.dart';
import '../widgets/library/library_card.dart';
import '../providers/library_local_fetch_provider.dart';
import '../services/library_local_fetch.dart' show libraryLocalFetchReady;
import '../widgets/modals/layer_view_menu.dart';
import '../utils/app_paths.dart' show isDevBuild;
import '../widgets/modals/add_game_modal.dart';
import '../widgets/modals/local_fill_dialog.dart';
import '../widgets/modals/metadata_fetch_modal.dart';
import '../widgets/modals/settings_modal.dart';
import '../widgets/sidebar/filter_panel.dart';

/// The Library's quick views, each one filter away.
enum LibraryView {
  all('All', null),
  playing('Playing', GameStatus.playing),
  newVersion('New version', null),
  updated('Updated', GameStatus.updated),
  unplayed('Unplayed', GameStatus.unplayed),
  onHold('On Hold', GameStatus.onHold),
  completed('Completed', GameStatus.completed);

  const LibraryView(this.label, this.status);
  final String label;
  final GameStatus? status;
}

LibraryView? activeView(FilterState f) {
  if (f.list != null) return null;
  if (f.updatesOnly) return f.statuses.containsAll(allStatusIds) ? LibraryView.newVersion : null;
  if (f.statuses.containsAll(allStatusIds)) return LibraryView.all;
  if (f.statuses.length == 1) {
    for (final view in LibraryView.values) {
      if (view.status?.id == f.statuses.single) return view;
    }
  }
  return null;
}

const _sortLabels = {
  SortMode.recentlyPlayed: 'Recently played',
  SortMode.alpha: 'Title',
  SortMode.developer: 'Developer',
  SortMode.rating: 'Rating',
  SortMode.playTime: 'Play time',
  SortMode.dateAdded: 'Date added',
};

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _panelOpen = false;
  bool _selecting = false;
  final _picked = <String>{};

  void _togglePick(String baseKey) => setState(() => _picked.contains(baseKey) ? _picked.remove(baseKey) : _picked.add(baseKey));

  /// Set while bulk adding: the list the selected games go into.
  String? _addTo;

  /// Right-click a view → Add games: the wall shows every game with a tick
  /// box, and the bar's Add puts the ticked ones in [list].
  void _startBulkAdd(String list) {
    ref.read(filterProvider.notifier).setView();
    setState(() {
      _selecting = true;
      _picked.clear();
      _addTo = list;
    });
  }

  void _finishBulkAdd() {
    final list = _addTo;
    if (list == null) return;
    final n = _picked.length;
    ref.read(userDataProvider.notifier).addToList(list, _picked);
    ref.read(notificationProvider.notifier).success('Added $n game${n == 1 ? '' : 's'} to ${listLabel(list)}');
    _stopSelecting();
    ref.read(filterProvider.notifier).showList(list);
  }

  /// Puts the selected games in a list chosen from a menu.
  Future<void> _bulkAddTo(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final list = await showListMenu(
      context,
      box.localToGlobal(const Offset(0, -8)),
      views: ref.read(settingsProvider).savedViews.keys.toList(),
    );
    if (list == null || !mounted) return;
    final n = _picked.length;
    ref.read(userDataProvider.notifier).addToList(list, _picked);
    ref.read(notificationProvider.notifier).success('Added $n game${n == 1 ? '' : 's'} to ${listLabel(list)}');
  }

  void _stopSelecting() => setState(() {
        _selecting = false;
        _addTo = null;
        _picked.clear();
      });

  List<GameGroup> _pickedGroups() =>
      ref.read(libraryProvider).groups.where((g) => _picked.contains(g.baseKey)).toList();

  Future<void> _bulkStatus(BuildContext anchor) async {
    final choice = await showVpMenuBelow<String>(anchor, [
      const VpMenuItem('', 'Auto', icon: Icons.auto_awesome_outlined),
      const VpMenuItem.divider(),
      for (final s in GameStatus.manual) VpMenuItem(s.id, s.label, icon: statusIcon(s), iconColor: statusColor(s)),
    ]);
    if (choice == null) return;
    final notifier = ref.read(userDataProvider.notifier);
    for (final key in _picked) {
      notifier.setStatus(key, choice);
    }
    ref.read(notificationProvider.notifier).success('Status set for ${_picked.length} game${_picked.length == 1 ? '' : 's'}');
  }

  void _bulkHide() {
    final notifier = ref.read(userDataProvider.notifier);
    for (final key in _picked) {
      notifier.setHidden(key, true);
    }
    ref.read(notificationProvider.notifier).info('${_picked.length} game${_picked.length == 1 ? '' : 's'} hidden');
    _stopSelecting();
  }

  /// Fill in from game files for the picked games, read again even if a run
  /// read them before.
  void _bulkFill() {
    final fill = ref.read(localFillProvider);
    if (fill.running) {
      ref.read(notificationProvider.notifier).warning('A fill-in from game files is already running.');
      return;
    }
    final picked = _pickedGroups();
    ref.read(localFillProvider.notifier).start(only: picked);
    ref.read(notificationProvider.notifier).info("Reading ${picked.length} game${picked.length == 1 ? "'s" : "s'"} files…");
    _stopSelecting();
  }

  /// One Fetch Metadata window for each game, in turn.
  Future<void> _bulkFetch() async {
    for (final group in _pickedGroups()) {
      if (!mounted) return;
      await showMetadataFetchModal(context, group);
    }
  }

  @override
  Widget build(BuildContext context) {
    final details = ref.watch(libraryDetailsProvider);
    final loading = ref.watch(libraryProvider.select((s) => s.loading));
    final error = ref.watch(libraryProvider.select((s) => s.error));
    final groups = ref.watch(filteredGroupsProvider);

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Toolbar(
              panelOpen: _panelOpen,
              selecting: _selecting,
              onPanel: () => setState(() => _panelOpen = !_panelOpen),
              onSelect: () => _selecting ? _stopSelecting() : setState(() => _selecting = true),
              onBulkAdd: _startBulkAdd,
            ),
            const DuplicatesBanner(),
            Expanded(
              child: error != null && groups.isEmpty
                  ? _Message(error)
                  : details
                      ? _Details(groups: groups)
                      : _Wall(
                          groups: groups,
                          loading: loading,
                          picking: _selecting,
                          picked: _picked,
                          rightPad: _panelOpen && MediaQuery.sizeOf(context).width > 900 ? 348 : AppLayout.gutter,
                          onPick: _togglePick,
                        ),
            ),
          ],
        ),
        if (_panelOpen)
          Positioned(
            right: 0,
            top: 52,
            bottom: 0,
            width: 320,
            child: _FilterDrawer(onClose: () => setState(() => _panelOpen = false)),
          ),
        if (_selecting)
          Positioned(
            left: 0,
            right: 0,
            bottom: 18,
            child: Center(
              child: _addTo != null
                  ? _AddBar(
                      count: _picked.length,
                      list: _addTo!,
                      onAdd: _finishBulkAdd,
                      onCancel: _stopSelecting,
                    )
                  : _BulkBar(
                      count: _picked.length,
                      onFetch: _bulkFetch,
                      onStatus: _bulkStatus,
                      onAddTo: _bulkAddTo,
                      onHide: _bulkHide,
                      onFill: isDevBuild || libraryLocalFetchReady ? _bulkFill : null,
                      onDone: _stopSelecting,
                    ),
            ),
          ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  const _Message(this.text);

  @override
  Widget build(BuildContext context) {
    return Center(child: Text(text, style: AppText.body(color: AppColors.textMuted)));
  }
}

// ── Toolbar ───────────────────────────────────────────────────────────────────

class _Toolbar extends ConsumerWidget {
  final bool panelOpen;
  final bool selecting;
  final VoidCallback onPanel;
  final VoidCallback onSelect;
  final ValueChanged<String> onBulkAdd;

  const _Toolbar({
    required this.panelOpen,
    required this.selecting,
    required this.onPanel,
    required this.onSelect,
    required this.onBulkAdd,
  });

  /// Right-click on Favorites or a saved view: add games to it, and for a
  /// saved view, delete it (after asking).
  Future<void> _viewMenu(BuildContext context, WidgetRef ref, Offset at, String list) async {
    final saved = list != kFavoritesList;
    final choice = await showVpMenu<String>(
      context: context,
      position: at,
      items: [
        const VpMenuItem('add', 'Add games…', icon: Icons.playlist_add),
        if (saved) const VpMenuItem('delete', 'Delete view…', icon: Icons.delete_outline, danger: true),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'add') onBulkAdd(list);
    if (choice == 'delete') {
      final n = (ref.read(userDataProvider).viewGames[list] ?? const []).length;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Delete "$list"?', style: AppText.heading()),
          content: Text(
            n == 0
                ? 'The view is removed. Your games are not touched.'
                : 'The view and its list of $n game${n == 1 ? '' : 's'} are removed. The games themselves are not touched.',
            style: AppText.body(color: AppColors.textSecondary),
          ),
          actions: [
            VpButton(label: 'Cancel', tone: VpTone.quiet, small: true, onTap: () => Navigator.of(ctx).pop(false)),
            VpButton(label: 'Delete', tone: VpTone.primary, small: true, onTap: () => Navigator.of(ctx).pop(true)),
          ],
        ),
      );
      if (ok != true) return;
      if (ref.read(filterProvider).list == list) ref.read(filterProvider.notifier).setView();
      ref.read(settingsProvider.notifier).deleteView(list);
      ref.read(userDataProvider.notifier).forgetView(list);
    }
  }

  int _count(LibraryView view, List<GameGroup> games, UserData ud, Map updates) => switch (view) {
        LibraryView.all => games.length,
        LibraryView.newVersion => games.where((g) => updates.containsKey(g.baseKey)).length,
        _ => games.where((g) => effectiveGameStatus(g, ud) == view.status).length,
      };

  Future<void> _saveView(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    void done(BuildContext ctx) {
      final name = controller.text.trim();
      Navigator.of(ctx).pop();
      if (name.isEmpty) return;
      ref.read(settingsProvider.notifier).saveView(name, ref.read(filterProvider).toJson());
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Save this view', style: AppText.heading()),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: controller,
            autofocus: true,
            style: AppText.body(),
            decoration: const InputDecoration(hintText: 'Name'),
            onSubmitted: (_) => done(ctx),
          ),
        ),
        actions: [
          VpButton(label: 'Cancel', tone: VpTone.quiet, small: true, onTap: () => Navigator.of(ctx).pop()),
          VpButton(label: 'Save', tone: VpTone.primary, small: true, onTap: () => done(ctx)),
        ],
      ),
    );
    controller.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(filterProvider);
    final notifier = ref.read(filterProvider.notifier);
    final ud = ref.watch(userDataProvider);
    final updates = ref.watch(availableUpdatesProvider);
    final games = ref
        .watch(libraryGroupsProvider)
        .where((g) => g.versions.isNotEmpty && (filter.showHidden || !ud.hidden.contains(g.baseKey)))
        .toList();
    final saved = ref.watch(settingsProvider.select((s) => s.savedViews));
    final current = activeView(filter);
    int present(Iterable<String> keys) {
      final wanted = keys.toSet();
      return games.where((g) => wanted.contains(g.baseKey)).length;
    }

    final filterJson = jsonEncode(filter.toJson());
    final details = ref.watch(libraryDetailsProvider);

    return Container(
      height: 52,
      padding: const EdgeInsets.fromLTRB(AppLayout.gutter, 9, AppLayout.gutter, 9),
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
                  for (final view in LibraryView.values) ...[
                    VpShelf(
                      label: view.label,
                      count: _count(view, games, ud, updates),
                      selected: current == view,
                      onTap: () => view == LibraryView.newVersion
                          ? notifier.setView(updatesOnly: true)
                          : notifier.setView(statuses: view.status == null ? allStatusIds : {view.status!.id}),
                    ),
                    const SizedBox(width: 2),
                  ],
                  TapTarget(
                    onSecondaryTapDown: (d) => _viewMenu(context, ref, d.globalPosition, kFavoritesList),
                    child: VpShelf(
                      label: 'Favorites',
                      count: present(ud.favorites),
                      selected: filter.list == kFavoritesList,
                      onTap: () => notifier.showList(kFavoritesList),
                    ),
                  ),
                  const SizedBox(width: 2),
                  for (final name in saved.keys) ...[
                    Builder(builder: (context) {
                      final picked = ud.viewGames[name] ?? const <String>[];
                      final preset = FilterState.fromJson(saved[name]!);
                      return Tooltip(
                        message: picked.isEmpty
                            ? 'Saved filters. Right-click to add games or delete it'
                            : 'Right-click to add games or delete it',
                        child: TapTarget(
                          onSecondaryTapDown: (d) => _viewMenu(context, ref, d.globalPosition, name),
                          child: VpShelf(
                            label: name,
                            count: picked.isEmpty ? null : present(picked),
                            selected: filter.list == name ||
                                (filter.list == null && picked.isEmpty && jsonEncode(preset.toJson()) == filterJson),
                            // A view with games added shows exactly those
                            // games; one without keeps working as filters.
                            onTap: () => picked.isEmpty
                                ? notifier.load(preset)
                                : notifier.showList(name, sort: preset.sort),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(width: 2),
                  ],
                  VpButton(label: '+ Save view', tone: VpTone.quiet, small: true, onTap: () => _saveView(context, ref)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          VpField(
            hint: 'Search your library',
            icon: Icons.search,
            width: MediaQuery.sizeOf(context).width < 1200 ? 150 : 190,
            onChanged: notifier.setQuery,
          ),
          const SizedBox(width: 6),
          VpTool(label: 'Filters', icon: Icons.tune, on: panelOpen, count: filter.activeFilters, onTap: onPanel),
          const SizedBox(width: 6),
          Builder(
            builder: (context) => VpTool(
              label: _sortLabels[filter.sort]!,
              icon: Icons.swap_vert,
              onTap: () async {
                final choice = await showVpMenuBelow<SortMode>(context, [
                  for (final e in _sortLabels.entries) VpMenuItem(e.key, e.value, checked: e.key == filter.sort),
                ]);
                if (choice != null) notifier.setSort(choice);
              },
            ),
          ),
          const SizedBox(width: 6),
          if (!details) ...[
            VpTool(label: 'Select', on: selecting, onTap: onSelect),
            const SizedBox(width: 6),
          ],
          const _BackgroundSearchNote(),
          const _LocalFillChip(),
          Builder(builder: (context) => LayerViewChip(onTap: () => _openMore(context))),
          const _SizeSlider(),
          const SizedBox(width: 6),
          VpIconButton(icon: Icons.add, tooltip: 'Add a game', size: 32, onTap: () => showAddGameModal(context)),
          VpIconButton(
            icon: Icons.refresh,
            tooltip: 'Rescan the library',
            size: 32,
            onTap: () => ref.read(libraryProvider.notifier).scan(),
          ),
          // Things done now and then, not every day: the View (which layers
          // of game data show) and Fill in from game files.
          Builder(
            builder: (context) => VpIconButton(
              icon: Icons.more_horiz,
              tooltip: 'More',
              size: 32,
              onTap: () => _openMore(context),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _openMore(BuildContext context) async {
  final choice = await showLibraryMoreMenu(context, actions: [
    if (isDevBuild || libraryLocalFetchReady) ('fill', 'Fill in from game files…', Icons.auto_fix_high_outlined),
  ]);
  if (choice == 'fill' && context.mounted) showLocalFillDialog(context);
}

/// While new or moved games are looked for behind a library that's already
/// showing (#13). Plain words in Discreet mode.
class _BackgroundSearchNote extends ConsumerWidget {
  const _BackgroundSearchNote();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final searching = ref.watch(libraryProvider.select((l) => l.loading && l.groups.isNotEmpty));
    if (!searching) return const SizedBox.shrink();
    final discreet = ref.watch(settingsProvider.select((s) => s.discreet));
    final line = discreet ? 'Looking for new games…' : backgroundLines[DateTime.now().minute % backgroundLines.length];
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Tooltip(
        message: '$line\nLooking for new or moved games. The library is ready to use.',
        child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.textMuted),
          ),
          // A narrow window shows just the spinner; the line is in its tooltip.
          if (MediaQuery.sizeOf(context).width >= 1500) ...[
            const SizedBox(width: 6),
            Text(line, style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
          ],
        ],
      ),
      ),
    );
  }
}

/// A Fill in from game files run going on, or waiting for the next game.
/// Opens the run's dialog.
class _LocalFillChip extends ConsumerWidget {
  const _LocalFillChip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = ref.watch(localFillProvider);
    if (!run.running && !run.scheduled) return const SizedBox.shrink();
    final label = run.running ? 'Filling in from files ${run.done}/${run.total}' : 'Fill-in waits for your next game';
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: VpTool(
        label: label,
        icon: run.running ? Icons.auto_fix_high_outlined : Icons.schedule,
        onTap: () => showLocalFillDialog(context),
      ),
    );
  }
}

/// The Library's card size, with the Details list at its small end.
class _SizeSlider extends ConsumerWidget {
  const _SizeSlider();

  @override
  Widget build(BuildContext context, WidgetRef ref) => VpSizeSlider(
        details: ref.watch(libraryDetailsProvider),
        width: ref.watch(settingsProvider.select((s) => s.cardWidth)),
        onDetails: (v) => ref.read(libraryDetailsProvider.notifier).state = v,
        onWidth: ref.read(settingsProvider.notifier).setCardWidth,
        onEnd: ref.read(settingsProvider.notifier).save,
      );
}

// ── Cards ─────────────────────────────────────────────────────────────────────

class _Wall extends ConsumerWidget {
  static const _maxFrame = 1680.0;

  /// Room inside the frame, enough for a card to grow on hover.
  static const _inset = 22.0;

  final List<GameGroup> groups;
  final bool loading;
  final bool picking;
  final Set<String> picked;
  final double rightPad;
  final ValueChanged<String> onPick;

  const _Wall({
    required this.groups,
    required this.loading,
    required this.picking,
    required this.picked,
    required this.rightPad,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasFolder = ref.watch(libraryDirProvider).isNotEmpty;
    final minWidth = ref.watch(settingsProvider.select((s) => s.cardWidth));
    if (groups.isEmpty) {
      if (loading) return const _Message('Reading your library');
      if (hasFolder) return const _Message('No games match these filters.');
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Choose the folder that holds your games.', style: AppText.body(color: AppColors.textSecondary)),
            const SizedBox(height: 12),
            VpButton(label: 'Open Settings', tone: VpTone.primary, onTap: () => showSettingsModal(context)),
          ],
        ),
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      // The wall sits in a frame, inset from the window and no wider than
      // _maxFrame, so the cards don't run out to the window's edges.
      final frame = (constraints.maxWidth - AppLayout.gutter - rightPad).clamp(0.0, _maxFrame);
      final wall = wallColumns(frame - _inset * 2, minWidth);
      return Padding(
        padding: EdgeInsets.fromLTRB(AppLayout.gutter, 14, rightPad, 14),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            width: frame,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.bgCard.withValues(alpha: 0.35),
              border: Border.all(color: AppColors.border.withValues(alpha: 0.6)),
              borderRadius: const BorderRadius.all(AppRadius.lg),
            ),
            child: GridView.builder(
              key: const PageStorageKey('library-wall'),
              padding: const EdgeInsets.fromLTRB(_inset, _inset, _inset, 96),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: wall.columns,
                crossAxisSpacing: 18,
                mainAxisSpacing: 20,
                mainAxisExtent: ArtCard.heightFor(wall.cardWidth),
              ),
              itemCount: groups.length,
              itemBuilder: (context, i) {
                final g = groups[i];
                return LibraryCard(
                  key: ValueKey(g.baseKey),
                  group: g,
                  picking: picking,
                  picked: picked.contains(g.baseKey),
                  onOpen: picking ? () => onPick(g.baseKey) : null,
                );
              },
            ),
          ),
        ),
      );
    });
  }
}

class _BulkBar extends StatelessWidget {
  final int count;
  final VoidCallback onFetch;
  final ValueChanged<BuildContext> onStatus;
  final ValueChanged<BuildContext> onAddTo;
  final VoidCallback onHide;

  /// Fill in from game files, when offered.
  final VoidCallback? onFill;
  final VoidCallback onDone;

  const _BulkBar({
    required this.count,
    required this.onFetch,
    required this.onStatus,
    required this.onAddTo,
    required this.onHide,
    this.onFill,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final none = count == 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 8, 9, 8),
      decoration: BoxDecoration(
        color: AppColors.bgCard.withValues(alpha: 0.96),
        border: Border.all(color: AppColors.border),
        borderRadius: const BorderRadius.all(Radius.circular(11)),
        boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 36, offset: Offset(0, 14))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$count selected', style: AppText.body(fontWeight: FontWeight.w500)),
          const SizedBox(width: 12),
          VpButton(label: 'Fetch metadata', small: true, onTap: none ? null : onFetch),
          const SizedBox(width: 8),
          Builder(
            builder: (context) => VpButton(label: 'Set status', small: true, onTap: none ? null : () => onStatus(context)),
          ),
          const SizedBox(width: 8),
          Builder(
            builder: (context) => VpButton(label: 'Add to view', small: true, onTap: none ? null : () => onAddTo(context)),
          ),
          const SizedBox(width: 8),
          if (onFill != null) ...[
            VpButton(label: 'Fill in from files', small: true, onTap: none ? null : onFill),
            const SizedBox(width: 8),
          ],
          VpButton(label: 'Hide', small: true, onTap: none ? null : onHide),
          const SizedBox(width: 8),
          VpButton(label: 'Done', small: true, tone: VpTone.quiet, onTap: onDone),
        ],
      ),
    );
  }
}

/// The bar while bulk adding to a list: how many are ticked, Add, Cancel.
class _AddBar extends StatelessWidget {
  final int count;
  final String list;
  final VoidCallback onAdd;
  final VoidCallback onCancel;

  const _AddBar({required this.count, required this.list, required this.onAdd, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 8, 9, 8),
      decoration: BoxDecoration(
        color: AppColors.bgCard.withValues(alpha: 0.96),
        border: Border.all(color: AppColors.border),
        borderRadius: const BorderRadius.all(Radius.circular(11)),
        boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 36, offset: Offset(0, 14))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            count == 0 ? 'Tick the games to add to ${listLabel(list)}' : '$count selected',
            style: AppText.body(fontWeight: FontWeight.w500),
          ),
          const SizedBox(width: 12),
          VpButton(
            label: 'Add to ${listLabel(list)}',
            small: true,
            tone: VpTone.primary,
            onTap: count == 0 ? null : onAdd,
          ),
          const SizedBox(width: 8),
          VpButton(label: 'Cancel', small: true, tone: VpTone.quiet, onTap: onCancel),
        ],
      ),
    );
  }
}

class _FilterDrawer extends ConsumerWidget {
  final VoidCallback onClose;
  const _FilterDrawer({required this.onClose});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(filteredGroupsProvider).length;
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
                const FilterPanel(),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
            child: Row(
              children: [
                VpButton(
                  label: 'Clear all',
                  tone: VpTone.quiet,
                  small: true,
                  onTap: () => ref.read(filterProvider.notifier).clearFilters(),
                ),
                const Spacer(),
                Text('$count game${count == 1 ? '' : 's'}', style: AppText.meta(color: AppColors.textMuted)),
                const SizedBox(width: 10),
                VpButton(label: 'Done', small: true, onTap: onClose),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Details ───────────────────────────────────────────────────────────────────

/// The list beside the game page. The separator can be dragged, and the width
/// is saved when the drag ends.
class _Details extends ConsumerStatefulWidget {
  final List<GameGroup> groups;
  const _Details({required this.groups});

  @override
  ConsumerState<_Details> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<_Details> {
  static const _minList = 220.0;
  static const _minPage = 460.0;
  static const _rowHeight = 56.0;

  /// The width during a drag; settings hold it otherwise.
  double? _dragging;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Keeps the selected game on screen when the keyboard moves the selection.
  void _reveal(String? baseKey) {
    if (!_scroll.hasClients) return;
    final index = widget.groups.indexWhere((g) => g.baseKey == baseKey);
    if (index < 0) return;
    final top = index * _rowHeight;
    final position = _scroll.position;
    if (top < position.pixels) {
      _scroll.jumpTo(top);
    } else if (top + _rowHeight > position.pixels + position.viewportDimension) {
      _scroll.jumpTo(top + _rowHeight - position.viewportDimension);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(libraryProvider.select((s) => s.selectedBaseKey), (_, key) => _reveal(key));
    final saved = ref.watch(settingsProvider.select((s) => s.sidebarWidth));
    final selectedKey = ref.watch(libraryProvider.select((s) => s.selectedBaseKey));
    final epoch = ref.watch(imageEpochProvider);
    final groups = widget.groups;
    final selected = groups.where((g) => g.baseKey == selectedKey).firstOrNull ?? groups.firstOrNull;

    return LayoutBuilder(builder: (context, constraints) {
      final max = (constraints.maxWidth - _minPage).clamp(_minList, double.infinity);
      final width = (_dragging ?? saved).clamp(_minList, max);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: width,
            child: ColoredBox(
              color: AppColors.bgSecondary.withValues(alpha: 0.62),
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(6),
                itemExtent: _rowHeight,
                itemCount: groups.length,
                itemBuilder: (context, i) => _DetailRow(
                  group: groups[i],
                  selected: groups[i].baseKey == selected?.baseKey,
                ),
              ),
            ),
          ),
          DragHandle(
            axis: Axis.horizontal,
            onDrag: (dx) => setState(() => _dragging = (width + dx).clamp(_minList, max)),
            onDragEnd: () {
              final end = _dragging;
              if (end != null) ref.read(settingsProvider.notifier).setSidebarWidth(end);
              setState(() => _dragging = null);
            },
            onReset: () => ref.read(settingsProvider.notifier).setSidebarWidth(AppLayout.sidebarWidth),
          ),
          Expanded(
            child: selected == null
                ? const _Message('No games match these filters.')
                // Keyed on the image epoch so freshly fetched art replaces the
                // cached images after Fetch Metadata.
                : GameView(key: ValueKey('${selected.baseKey}@$epoch'), group: selected),
          ),
        ],
      );
    });
  }
}

class _DetailRow extends ConsumerWidget {
  final GameGroup group;
  final bool selected;
  const _DetailRow({required this.group, required this.selected});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = group;
    final ud = ref.watch(userDataProvider);
    final status = effectiveGameStatus(g, ud);
    final update = ref.watch(availableUpdatesProvider).containsKey(g.baseKey);
    final version = g.latestVersion?.versionStr ?? '';
    return Pressable(
      onTap: () {
        ref.read(libraryProvider.notifier).select(g.baseKey);
        shellFocus.requestFocus();
      },
      label: g.effectiveTitle,
      selected: selected,
      onSecondaryTapDown: (d) => showGameContextMenu(
        context: context,
        ref: ref,
        globalPosition: d.globalPosition,
        group: g,
      ),
      builder: (context, states) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.bgActive
              : states.contains(WidgetState.hovered)
                  ? AppColors.bgHover
                  : Colors.transparent,
          borderRadius: AppRadius.borderMd,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              height: 40,
              child: ClipRRect(
                borderRadius: AppRadius.borderXs,
                child: GameArt(source: localArt(g, ref), decodeWidth: 96, epoch: ref.watch(imageEpochProvider)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(g.effectiveTitle,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(fontWeight: FontWeight.w500)),
                  Text(
                    [g.effectiveDeveloper, if (version.isNotEmpty) fmtVersion(version)].where((s) => s.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.meta(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (update) ...[
              Icon(Icons.arrow_circle_up_rounded, size: 15, color: AppColors.newVersion),
              const SizedBox(width: 5),
            ],
            Tooltip(message: status.label, child: Icon(statusIcon(status), size: 15, color: statusColor(status))),
          ],
        ),
      ),
    );
  }
}
