import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../theme.dart';
import '../models/archive_item.dart';
import '../models/game_group.dart';
import '../providers/downloads_provider.dart';
import '../providers/library_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/notification_provider.dart';
import '../services/archive_cards.dart';
import '../services/extraction_log.dart';
import '../services/extraction_placement.dart';
import '../services/extraction_service.dart';
import '../services/scanner_service.dart' show planExtractFolderName;
import '../utils/formatters.dart';
import '../widgets/common/art_card.dart';
import '../widgets/common/kit.dart';
import '../widgets/game/game_actions.dart';
import '../widgets/get/download_dock.dart';
import '../widgets/get/get_sheet.dart' show showAddLinkSheet;
import '../widgets/modals/orphan_scanner_modal.dart';

part 'archive/header.dart';
part 'archive/extraction_hero.dart';
part 'archive/queue.dart';
part 'archive/table.dart';
part 'archive/bars.dart';
part 'archive/assign_dialog.dart';

// ═══════════════════════════════════════════════════════════════════
// STATE
// ═══════════════════════════════════════════════════════════════════

enum _ExStatus { idle, queued, running, done, failed }

class _ExState {
  final _ExStatus status;
  final double progress;
  final String? error;
  final String? currentFile;
  final int filesCompleted;
  final int totalFiles;
  final ExtractionProgress? measured;
  final Duration elapsed;
  const _ExState({
    this.status = _ExStatus.idle,
    this.progress = 0,
    this.error,
    this.currentFile,
    this.filesCompleted = 0,
    this.totalFiles = 0,
    this.measured,
    this.elapsed = Duration.zero,
  });
  bool get isActive => status == _ExStatus.running;
  bool get isDone   => status == _ExStatus.done;
  bool get isFailed => status == _ExStatus.failed;
  bool get isQueued => status == _ExStatus.queued;
}

// Per-path extraction state
final _exProvider = StateProvider<Map<String, _ExState>>((ref) => {});
// Ordered extraction queue (paths to extract, not yet started)
final _queueProvider = StateProvider<List<String>>((ref) => []);

// ═══════════════════════════════════════════════════════════════════
// SCREEN
// ═══════════════════════════════════════════════════════════════════

/// What an archive shows as a card: its saved data, or the game it belongs to.
class ArchiveEntry {
  final ArchiveItem item;
  final ArchiveCard? card;
  final GameGroup? game;
  const ArchiveEntry(this.item, {this.card, this.game});

  String get title => card?.title.isNotEmpty == true ? card!.title : game?.effectiveTitle ?? item.name;
  String get developer => card?.developer.isNotEmpty == true ? card!.developer : game?.effectiveDeveloper ?? '';
  String get version => card?.version.isNotEmpty == true ? card!.version : item.versionStr;
  List<String> get tags => card?.tags.isNotEmpty == true ? card!.tags : game?.newestMetaTags ?? const [];
}

/// The game an archive belongs to: where it was extracted to, or the game with
/// its name. Null if neither is in the library.
GameGroup? gameForArchive(ArchiveItem item, List<GameGroup> groups, String? extractedTo) {
  if (extractedTo != null) {
    for (final g in groups) {
      if (g.versions.any((v) => p.equals(v.folderPath.path, extractedTo))) return g;
    }
  }
  return groups.where((g) => g.baseKey == item.baseKey && g.versions.isNotEmpty).firstOrNull;
}

/// This archive's version is already in the library, however it got there.
/// 1.0 called any archive with a matching game safe to delete. That would
/// include an update you haven't extracted yet, so the version has to match.
bool archiveIsInstalled(ArchiveItem item, GameGroup? game) =>
    game != null && item.versionStr.isNotEmpty && game.versions.any((v) => v.versionStr == item.versionStr);

class ArchiveScreen extends ConsumerStatefulWidget {
  const ArchiveScreen({super.key});
  @override
  ConsumerState<ArchiveScreen> createState() => _ArchiveScreenState();
}

enum _SortKey { name, size, type, modified, status }
enum _SortDir { asc, desc }

class _ArchiveScreenState extends ConsumerState<ArchiveScreen> {
  String _query        = '';
  ArchiveType? _typeFilter;
  bool _unmatchedOnly  = false;
  _SortKey _sortKey    = _SortKey.modified;
  _SortDir _sortDir    = _SortDir.desc;
  String?  _selectedPath;
  bool _queueCollapsed     = false;
  bool _downloadsCollapsed = false;
  bool _completedCollapsed = false;
  /// Showing the archives Clear took off the screen, so they can come back.
  bool _showHidden = false;

  // Running extractions, so they can be cancelled.
  final _jobs = <String, ExtractionJob>{};

  // ── Data helpers ──────────────────────────────────────────────────

  List<ArchiveItem> _allArchives(List<GameGroup> groups) {
    final all = <ArchiveItem>[];
    for (final g in groups) { all.addAll(g.archives); }
    return all;
  }

  List<ArchiveItem> _filtered(List<ArchiveItem> all) {
    return all.where((a) {
      if (_query.isNotEmpty &&
          !a.name.toLowerCase().contains(_query.toLowerCase())) { return false; }
      if (_typeFilter != null && a.type != _typeFilter) return false;
      if (_unmatchedOnly && a.matchedFolder != null) return false;
      return true;
    }).toList()
      ..sort(_comparator);
  }

  int Function(ArchiveItem, ArchiveItem) get _comparator {
    int cmp(ArchiveItem a, ArchiveItem b) {
      switch (_sortKey) {
        case _SortKey.name:
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case _SortKey.size:
          return (a.sizeBytes ?? 0).compareTo(b.sizeBytes ?? 0);
        case _SortKey.type:
          return a.type.label.compareTo(b.type.label);
        case _SortKey.modified:
          return a.modTime.compareTo(b.modTime);
        case _SortKey.status:
          final aEx = _isExtracted(a) ? 1 : 0;
          final bEx = _isExtracted(b) ? 1 : 0;
          return aEx.compareTo(bEx);
      }
    }
    return _sortDir == _SortDir.asc
        ? (a, b) => cmp(a, b)
        : (a, b) => cmp(b, a);
  }

  bool _isExtracted(ArchiveItem item) =>
      Directory(_extractedDirPath(item)).existsSync();

  GameGroup? _gameOf(ArchiveItem item, List<GameGroup> groups) =>
      gameForArchive(item, groups, ExtractionLog.folderFor(item.archivePath.path));

  bool _isBusy(ArchiveItem item) {
    final state = ref.read(_exProvider)[item.archivePath.path];
    return state?.isActive == true || state?.isQueued == true;
  }

  /// Files being extracted aren't deleted out from under the extraction.
  bool _refuseIfBusy(ArchiveItem item) {
    if (!_isBusy(item)) return false;
    ref.read(notificationProvider.notifier).warning('${item.name} is being extracted. Cancel it first.');
    return true;
  }

  void _toggleSort(_SortKey key) {
    setState(() {
      if (_sortKey == key) {
        _sortDir = _sortDir == _SortDir.asc ? _SortDir.desc : _SortDir.asc;
      } else {
        _sortKey = key;
        _sortDir = _SortDir.asc;
      }
    });
  }

  // ── Build ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    ref.listen(_exProvider, (_, next) {
      ref.read(extractionStatusProvider.notifier).state = {
        for (final e in next.entries)
          e.key: (
            running: e.value.isActive,
            queued: e.value.isQueued,
            done: e.value.isDone,
            failed: e.value.isFailed,
            progress: e.value.progress,
            error: e.value.error,
          ),
      };
    });
    ref.listen(libraryProvider, (_, next) {
      if (!next.loading) _startRequested(next);
    });

    final libState     = ref.watch(libraryProvider);
    final settings     = ref.watch(settingsProvider);
    final exStates     = ref.watch(_exProvider);
    ref.watch(_queueProvider);
    final downloading  = ref.watch(downloadingPathsProvider);
    final all          = _allArchives(libState.groups)
        .where((a) => !downloading.contains(p.canonicalize(a.archivePath.path)))
        .toList();
    // Clear takes archives off this screen; the files stay where they are.
    final hiddenPaths  = ref.watch(settingsProvider.select((s) => s.hiddenArchives)).toSet();
    bool isHidden(ArchiveItem a) => hiddenPaths.contains(a.archivePath.path);
    final hiddenCount  = all.where(isHidden).length;
    final showHidden   = _showHidden && hiddenCount > 0;
    final visible      = _filtered([for (final a in all) if (isHidden(a) == showHidden) a]);
    final totalBytes   = all.fold<int>(0, (s, a) => s + (a.sizeBytes ?? 0));
    final extractedAll = all.where(_isExtracted).toList();
    // Clean Up only ever deletes the archive, so it can include anything whose
    // version is in the library. Nothing being extracted is offered.
    final removable = all
        .where((a) => !isHidden(a) && !_isBusy(a) && (_isExtracted(a) || archiveIsInstalled(a, _gameOf(a, libState.groups))))
        .toList();
    // Completed = what this app extracted since it started, so Clear and the
    // ✕ remove rows for real. It used to be every archive with a folder of
    // the same name next to it, which in a library of unpacked games listed
    // nearly everything and couldn't be cleared.
    final completed    = all
        .where((a) => exStates[a.archivePath.path]?.isDone == true && _isExtracted(a) && !isHidden(a))
        .toList();
    final queued       = all.where((a) => exStates[a.archivePath.path]?.isQueued == true).toList();
    final activeEntries = exStates.entries.where((e) => e.value.isActive).toList();
    final failures = exStates.entries.where((e) => e.value.isFailed).toList();
    final failure = failures.where((e) => e.key == _selectedPath).firstOrNull ?? failures.lastOrNull;
    final selectedItem = visible.where((a) => a.archivePath.path == _selectedPath).firstOrNull;

    // Anything the app knows something about gets a card; the rest stay rows.
    final savedCards = ref.watch(archiveCardsProvider);
    final entries = <ArchiveEntry>[];
    final rows = <ArchiveItem>[];
    final listMode = ref.watch(settingsProvider.select((s) => s.archiveDetails));
    final cardWidth = ref.watch(settingsProvider.select((s) => s.archiveCardWidth))
        .clamp(VpSizeSlider.minCard, VpSizeSlider.maxCard);
    for (final item in visible) {
      if (listMode) {
        rows.add(item);
        continue;
      }
      final card = savedCards.where((c) => c.fileName == item.name).firstOrNull;
      final game = _gameOf(item, libState.groups);
      if (card != null || game != null) {
        entries.add(ArchiveEntry(item, card: card, game: game));
      } else {
        rows.add(item);
      }
    }

    return SizedBox.expand(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [

          // ── 1. Header bar ──────────────────────────────────────────
          _ArchiveHeader(
            query: _query,
            typeFilter: _typeFilter,
            unmatchedOnly: _unmatchedOnly,
            onQueryChanged: (q) => setState(() => _query = q),
            onTypeFilter: (t) => setState(() { _typeFilter = t; }),
            onUnmatchedOnly: (v) => setState(() => _unmatchedOnly = v),
            onRefresh: () => ref.read(libraryProvider.notifier).scan(),
            cleanUpLabel: removable.isEmpty
                ? 'Clean Up'
                : 'Clean Up (${removable.length}, ${fmtBytes(removable.fold<int>(0, (s, a) => s + (a.sizeBytes ?? 0)))})',
            onCleanUp: () => _showCleanUp(removable),
            onOrphans: () => showOrphanScannerModal(context),
            onAddLink: () => showAddLinkSheet(context, ref),
            hiddenCount: hiddenCount,
            showHidden: showHidden,
            onToggleHidden: () => setState(() => _showHidden = !showHidden),
          ),

          // ── 2. Extraction Hero ─────────────────────────────────────
          if (activeEntries.isEmpty) _ExtractionHero(activeEntry: null, failure: failure),
          for (final entry in activeEntries)
            _ExtractionHero(
              activeEntry: entry,
              onCancel: () => _jobs[entry.key]?.cancel(),
            ),

          // ── Downloads ──────────────────────────────────────────────
          // Its own watcher, so download progress doesn't rebuild the tab.
          Consumer(builder: (context, ref, _) {
            final jobs = ref.watch(downloadsProvider);
            if (jobs.isEmpty) return const SizedBox.shrink();
            return _QueueSection(
              title: 'Downloads',
              count: jobs.length,
              collapsed: _downloadsCollapsed,
              onToggle: () => setState(() => _downloadsCollapsed = !_downloadsCollapsed),
              trailing: jobs.any((j) => !j.active)
                  ? VpButton(
                      label: 'Clear finished',
                      tone: VpTone.quiet,
                      small: true,
                      onTap: () => ref.read(downloadsProvider.notifier).clearFinished(),
                    )
                  : null,
              children: [
                for (final job in jobs.reversed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 3),
                    child: DownloadJobRow(job: job, inList: true),
                  ),
              ],
            );
          }),

          // ── 3. Up Next Queue ───────────────────────────────────────
          if (queued.isNotEmpty)
            _QueueSection(
              title: 'Up Next',
              count: queued.length,
              collapsed: _queueCollapsed,
              onToggle: () => setState(() => _queueCollapsed = !_queueCollapsed),
              children: queued.map((item) => _QueueRow(
                name: item.name,
                onCancel: () => _dequeue(item),
              )).toList(),
            ),

          // ── 4. Completed Queue ─────────────────────────────────────
          if (completed.isNotEmpty)
            _QueueSection(
              title: 'Completed',
              count: completed.length,
              collapsed: _completedCollapsed,
              onToggle: () => setState(() => _completedCollapsed = !_completedCollapsed),
              trailing: Row(
                children: [
                  _QueueActionBtn(
                    label: 'Clear All',
                    onTap: () => _hide(completed),
                  ),
                  const SizedBox(width: 6),
                  _QueueActionBtn(
                    label: 'Clear & Delete All',
                    danger: true,
                    onTap: () => _clearAndDeleteCompleted(completed, exStates),
                  ),
                ],
              ),
              children: completed.map((item) => _QueueRow(
                name: item.name,
                isCompleted: true,
                onCancel: () => _hide([item]),
              )).toList(),
            ),

          // ── 5. Table ───────────────────────────────────────────────
          Expanded(
            child: visible.isEmpty
                ? _EmptyState(hasLibrary: settings.libraryDir.isNotEmpty)
                : CustomScrollView(
                    slivers: [
                      if (entries.isNotEmpty)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(AppLayout.gutter, 16, AppLayout.gutter, rows.isEmpty ? 24 : 12),
                          sliver: SliverLayoutBuilder(builder: (context, c) {
                            final wall = wallColumns(c.crossAxisExtent, cardWidth);
                            return SliverGrid.builder(
                              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: wall.columns,
                                crossAxisSpacing: 18,
                                mainAxisSpacing: 20,
                                mainAxisExtent: ArtCard.heightFor(wall.cardWidth),
                              ),
                              itemCount: entries.length,
                              itemBuilder: (context, i) => _entryCard(context, entries[i], exStates),
                            );
                          }),
                        ),
                      if (rows.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: _TableHeader(
                            sortKey: _sortKey,
                            sortDir: _sortDir,
                            onSort: _toggleSort,
                          ),
                        ),
                        SliverFixedExtentList(
                          itemExtent: 44,
                          delegate: SliverChildBuilderDelegate(
                            childCount: rows.length,
                            (ctx, i) {
                              final item = rows[i];
                              final exState = exStates[item.archivePath.path] ?? const _ExState();
                              final isSelected = item.archivePath.path == _selectedPath;
                              final isExtracted = _isExtracted(item);
                              return _ArchiveRow(
                                item: item,
                                gameName: _gameOf(item, libState.groups)?.displayName,
                                exState: exState,
                                isSelected: isSelected,
                                isExtracted: isExtracted,
                                onTap: () => setState(() =>
                                  _selectedPath = isSelected ? null : item.archivePath.path),
                                onRightClick: (pos) => _showContextMenu(ctx, pos, item, isExtracted, exState),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
          ),

          // ── 6. Summary bar ─────────────────────────────────────────
          _SummaryBar(
            total: all.length,
            totalBytes: totalBytes,
            extractedCount: extractedAll.length,
          ),

          // ── 7. Bottom action bar ───────────────────────────────────
          _ActionBar(
            selected: selectedItem,
            exState: selectedItem != null
                ? (exStates[selectedItem.archivePath.path] ?? const _ExState())
                : null,
            isExtracted: selectedItem != null ? _isExtracted(selectedItem) : false,
            onExtract: selectedItem != null ? () => _enqueue(selectedItem) : null,
            onDeleteArchive: selectedItem != null ? () => _deleteArchive(selectedItem) : null,
            onOpenFolder: selectedItem != null ? () => _openFolder(selectedItem) : null,
            onAssignPatch: selectedItem != null ? () => _showAssignDialog(selectedItem) : null,
          ),
        ],
      ),
    );
  }

  /// An archive with art: the same card as everywhere else in the app.
  Widget _entryCard(BuildContext context, ArchiveEntry entry, Map<String, _ExState> exStates) {
    final item = entry.item;
    final exState = exStates[item.archivePath.path] ?? const _ExState();
    final extracted = _isExtracted(item);
    final installed = extracted || archiveIsInstalled(item, entry.game);
    final selected = item.archivePath.path == _selectedPath;
    final canExtract = item.type.canExtract;
    final game = entry.game;
    final art = entry.card?.cover ?? (game == null ? null : localArt(game, ref));

    final chip = switch (exState.status) {
      _ExStatus.running => VpBadge(
          label: 'Extracting ${(exState.progress * 100).round()}%',
          fill: AppColors.accent,
          color: AppColors.onAccent,
        ),
      _ExStatus.queued => const VpBadge(label: 'Queued'),
      _ExStatus.failed => Tooltip(
          message: exState.error ?? '',
          child: VpBadge(label: 'Failed', fill: AppColors.danger, color: AppColors.bgPrimary),
        ),
      _ when extracted => const VpBadge(label: 'Extracted'),
      _ when installed => const VpBadge(label: 'Already installed'),
      _ => VpBadge(label: canExtract ? 'Ready to extract' : item.type.label),
    };

    void more(Offset position) => _showContextMenu(context, position, item, extracted, exState);

    return ArtCard(
      key: ValueKey(item.archivePath.path),
      art: art,
      epoch: ref.watch(archiveCardsEpochProvider),
      title: entry.title,
      subtitle: entry.developer,
      time: item.sizeBytes == null ? null : fmtBytes(item.sizeBytes!),
      timeTooltip: item.name,
      topLeft: chip,
      version: entry.version.isEmpty ? null : fmtVersion(entry.version),
      peekText: entry.tags.take(4).join(', '),
      semanticLabel: entry.title,
      picked: selected,
      onOpen: () => setState(() => _selectedPath = selected ? null : item.archivePath.path),
      onHover: (on) => setAmbientHover(ref, on ? art : null),
      onSecondaryTapDown: (d) => more(d.globalPosition),
      actions: [
        if (exState.isActive || exState.isQueued)
          const SizedBox.shrink()
        else if (installed && game != null)
          VpButton(
            label: 'Play',
            icon: Icons.play_arrow_rounded,
            tone: VpTone.primary,
            small: true,
            onTap: () => playGame(context, ref, game),
          )
        else if (canExtract)
          VpButton(
            label: 'Extract',
            icon: Icons.unarchive_outlined,
            tone: VpTone.primary,
            small: true,
            onTap: () => _enqueue(item),
          )
        else
          VpButton(label: 'Assign', small: true, tone: VpTone.glass, onTap: () => _showAssignDialog(item)),
        Builder(
          builder: (context) => VpIconButton(
            icon: Icons.more_horiz,
            tooltip: 'More actions',
            onArt: true,
            onTap: () {
              final box = context.findRenderObject() as RenderBox;
              more(box.localToGlobal(Offset(0, box.size.height + 4)));
            },
          ),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════════
  // CONTEXT MENU
  // ═══════════════════════════════════════════════════════════════════

  void _showContextMenu(BuildContext context, Offset pos, ArchiveItem item,
      bool isExtracted, _ExState exState) {
    final hidden = ref.read(settingsProvider).hiddenArchives.contains(item.archivePath.path);
    setState(() => _selectedPath = item.archivePath.path);
    final canExtract = item.type.canExtract;

    showMenu<String>(
      context: context,
      color: AppColors.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.borderSm,
        side: BorderSide(color: AppColors.borderLight),
      ),
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: [
        if (canExtract)
          _ctxItem('extract', Icons.unarchive_outlined, 'Extract',
              enabled: exState.status != _ExStatus.running && exState.status != _ExStatus.queued),
        _ctxItem('delete_archive', Icons.delete_outline, 'Delete Archive'),
        _ctxItem('open_folder', Icons.folder_open_outlined, 'Open Folder'),
        _ctxItem('assign_patch', Icons.extension_outlined, 'Assign…'),
        const PopupMenuDivider(height: 1),
        if (hidden)
          _ctxItem('unhide', Icons.visibility_outlined, 'Show in Archive')
        else
          _ctxItem('hide', Icons.visibility_off_outlined, 'Clear from Archive'),
        _ctxItem('copy_path', Icons.copy_outlined, 'Copy Path'),
      ],
    ).then((val) {
      switch (val) {
        case 'extract':          _enqueue(item);
        case 'delete_archive':   _deleteArchive(item);
        case 'open_folder':      _openFolder(item);
        case 'assign_patch':     _showAssignDialog(item);
        case 'hide':             _hide([item]);
        case 'unhide':           ref.read(settingsProvider.notifier).unhideArchives([item.archivePath.path]);
        case 'copy_path':
          // ignore: use_build_context_synchronously
          _copyPath(item);
      }
    });
  }

  PopupMenuItem<String> _ctxItem(String val, IconData icon, String label,
      {bool enabled = true, bool danger = false}) {
    return PopupMenuItem<String>(
      value: val,
      enabled: enabled,
      padding: EdgeInsets.zero,
      child: _CtxMenuRow(icon: icon, label: label, danger: danger, enabled: enabled),
    );
  }

  // ═══════════════════════════════════════════════════════════════════
  // QUEUE / EXTRACTION LOGIC
  // ═══════════════════════════════════════════════════════════════════

  /// Queues the downloads the Feed asked for, once a scan has listed them.
  void _startRequested(LibraryState library) {
    final requests = ref.read(extractRequestsProvider);
    if (requests.isEmpty) return;
    final archives = _allArchives(library.groups);
    final found = <String>[];
    for (final path in requests) {
      final item = archives.where((a) => p.equals(a.archivePath.path, path)).firstOrNull;
      if (item == null) continue;
      found.add(path);
      _enqueue(item);
    }
    final notifier = ref.read(extractRequestsProvider.notifier);
    notifier.state = notifier.state.where((r) => !found.contains(r)).toList();
  }

  void _enqueue(ArchiveItem item) {
    final key = item.archivePath.path;
    final exNotifier = ref.read(_exProvider.notifier);
    final qNotifier  = ref.read(_queueProvider.notifier);

    // Already running or queued — ignore
    final current = ref.read(_exProvider)[key];
    if (current?.isActive == true || current?.isQueued == true) return;

    final running = ref.read(_exProvider).values.where((e) => e.isActive).length;

    if (running >= ref.read(settingsProvider).concurrentExtractions) {
      // Add to queue
      exNotifier.state = {...exNotifier.state, key: const _ExState(status: _ExStatus.queued)};
      qNotifier.state  = [...qNotifier.state, key];
    } else {
      // Start immediately
      _startExtraction(item);
    }
  }

  void _dequeue(ArchiveItem item) {
    final key = item.archivePath.path;
    final exNotifier = ref.read(_exProvider.notifier);
    final qNotifier  = ref.read(_queueProvider.notifier);
    exNotifier.state = Map.of(exNotifier.state)..remove(key);
    qNotifier.state  = qNotifier.state.where((p) => p != key).toList();
  }

  void _startExtraction(ArchiveItem item) async {
    final key        = item.archivePath.path;
    final exNotifier = ref.read(_exProvider.notifier);
    final qNotifier  = ref.read(_queueProvider.notifier);

    exNotifier.state = {...exNotifier.state, key: const _ExState(status: _ExStatus.running)};

    final job = _jobs[key] = ExtractionJob();
    final clock = Stopwatch()..start();
    void onProgress(ExtractionProgress update) {
      if (!mounted) return;
      exNotifier.state = {
        ...exNotifier.state,
        key: _ExState(
          status: _ExStatus.running,
          progress: update.fraction,
          currentFile: update.currentFile,
          filesCompleted: update.filesDone,
          totalFiles: update.filesTotal,
          measured: update,
          elapsed: clock.elapsed,
        ),
      };
    }

    try {
      if (!item.type.canExtract) throw 'Extraction not supported for ${item.type.label} files.';
      final card = _cardFor(item);
      final passwords = <String>[];
      final target = await extractAndPlace(
        item.archivePath.path,
        unpack: (archive, dest) => _unpack(archive, dest, job, onProgress, passwords),
        nameFor: (inner) => card?.extractName ?? _planName(item, inner),
        previous: _extractedDirPath(item),
      );
      ExtractionLog.record(item.archivePath.path, target);
      card?.moveInto(Directory(target));
      // The game may call itself something else than the site did.
      ref.read(userDataProvider.notifier).setDownloadedAs(p.basename(target), card?.version ?? '');
      ref.read(archiveCardsEpochProvider.notifier).update((n) => n + 1);
      debugPrint('Extracted ${item.name} → ${p.basename(target)}');
      if (ref.read(settingsProvider).deleteAfterExtract) await item.archivePath.delete();
      exNotifier.state = {
        ...exNotifier.state,
        key: const _ExState(status: _ExStatus.done, progress: 1.0),
      };
      ref.read(libraryProvider.notifier).scan();
    } on ExtractionCancelled {
      exNotifier.state = Map.of(exNotifier.state)..remove(key);
    } catch (e) {
      exNotifier.state = {
        ...exNotifier.state,
        key: _ExState(status: _ExStatus.failed, error: e.toString()),
      };
    }
    _jobs.remove(key);

    // Process next in queue, up to the Simultaneous Extractions setting.
    while (mounted && qNotifier.state.isNotEmpty) {
      final running = exNotifier.state.values.where((e) => e.isActive).length;
      if (running >= ref.read(settingsProvider).concurrentExtractions) break;
      final nextPath = qNotifier.state.first;
      qNotifier.state = qNotifier.state.skip(1).toList();
      final allItems = _allArchives(ref.read(libraryProvider).groups);
      final nextItem = allItems.where((a) => a.archivePath.path == nextPath).firstOrNull;
      if (nextItem != null) _startExtraction(nextItem);
    }
  }

  /// Unpacks [archive] into the empty folder [dest]: ZIPs in the app, RAR and
  /// 7z with 7-Zip, and ZIPs with a password with 7-Zip too. An encrypted
  /// archive asks for its password, again after a wrong one, until it opens
  /// or the user gives up (#67). A password that opened an earlier level of
  /// the same download ([passwords]) is tried first: an archive inside an
  /// archive usually has the same one.
  Future<void> _unpack(String archive, String dest, ExtractionJob job,
      void Function(ExtractionProgress) onProgress, List<String> passwords) async {
    final type = ArchiveTypeExt.fromExtension(p.extension(archive));
    if (type == ArchiveType.zip) {
      try {
        await job.extractZip(archive, dest, onProgress);
        return;
      } on ExtractionNeedsPassword {
        await _emptyDir(dest);
      }
    } else if (!type.needs7Zip) {
      throw 'Extraction not supported for ${type.label} files.';
    }
    final sevenZip = findSevenZip();
    if (sevenZip == null) {
      throw type == ArchiveType.zip
          ? 'This ZIP has a password. Install 7-Zip to extract it.'
          : '7-Zip not found. Install 7-Zip to extract RAR and 7z archives.';
    }
    final known = [...passwords.reversed];
    var password = known.isEmpty ? '' : known.removeAt(0);
    var typed = false;
    while (true) {
      try {
        await job.extractWith7Zip(sevenZip, archive, dest, onProgress, password: password);
        if (password.isNotEmpty && !passwords.contains(password)) passwords.add(password);
        return;
      } on ExtractionNeedsPassword catch (e) {
        await _emptyDir(dest);
        if (known.isNotEmpty) {
          password = known.removeAt(0);
          continue;
        }
        final answer = mounted ? await _askPassword(p.basename(archive), wrong: e.wrong && typed) : null;
        if (answer == null) throw 'Needs a password. Extract it again to enter one.';
        password = answer;
        typed = true;
      }
    }
  }

  /// Clears a staging folder for another try.
  Future<void> _emptyDir(String path) async {
    await compute(_deleteDir, path);
    Directory(path).createSync(recursive: true);
  }

  /// Asks for an archive's password. Null if the user cancels.
  Future<String?> _askPassword(String name, {required bool wrong}) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) {
        void submit() {
          final text = controller.text;
          if (text.isNotEmpty) Navigator.of(ctx).pop(text);
        }

        return AlertDialog(
          title: Text(wrong ? 'Wrong password' : 'This archive has a password', style: AppText.heading()),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  wrong
                      ? "That password didn't open $name. Try again."
                      : '$name is locked. Uploaders usually give the password in the thread, next to the download link.',
                  style: AppText.body(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 12),
                VpField(hint: 'Password', icon: Icons.key_rounded, controller: controller, autofocus: true, onSubmitted: (_) => submit()),
              ],
            ),
          ),
          actions: [
            VpButton(label: 'Cancel', tone: VpTone.quiet, small: true, onTap: () => Navigator.of(ctx).pop()),
            VpButton(label: 'Extract', tone: VpTone.primary, small: true, onTap: submit),
          ],
        );
      },
    );
  }

  /// The archive card saved with [item], if any (it can name the folder).
  ArchiveCard? _cardFor(ArchiveItem item) {
    final library = libraryRootFor(ref.read(libraryDirsProvider), item.archivePath.path);
    return library.isEmpty
        ? null
        : ArchiveCards.all(library).where((c) => c.fileName == item.name).firstOrNull;
  }

  /// The game folder's name, from the archive's name and [inner]: the folder
  /// lifted out of it, or the archive inside it (#68).
  String _planName(ArchiveItem item, String? inner) {
    final libraryKeys = ref
        .read(libraryProvider)
        .groups
        .where((g) => g.versions.isNotEmpty)
        .map((g) => g.baseKey)
        .toSet();
    return planExtractFolderName(
      archiveStem: p.basenameWithoutExtension(item.archivePath.path),
      innerFolder: inner,
      libraryKeys: libraryKeys,
    );
  }


  // ═══════════════════════════════════════════════════════════════════
  // DELETION
  // ═══════════════════════════════════════════════════════════════════

  /// Pick archives whose game is already extracted, and delete them to get
  /// the disk space back. The extracted games aren't touched.
  void _deleteCardsFor(Iterable<ArchiveItem> items) {
    final names = items.map((i) => i.name).toSet();
    for (final card in ref.read(archiveCardsProvider)) {
      if (names.contains(card.fileName)) card.delete();
    }
    ref.read(archiveCardsEpochProvider.notifier).update((n) => n + 1);
  }

  Future<void> _showCleanUp(List<ArchiveItem> extracted) async {
    final chosen = await showDialog<List<ArchiveItem>>(
      context: context,
      builder: (_) => _CleanUpDialog(archives: extracted),
    );
    if (chosen == null || chosen.isEmpty) return;
    var freed = 0;
    for (final item in chosen) {
      try {
        freed += item.sizeBytes ?? 0;
        await item.archivePath.delete();
      } catch (e) {
        debugPrint('Clean up: $e');
      }
    }
    _deleteCardsFor(chosen);
    ref.read(libraryProvider.notifier).scan();
    ref.read(notificationProvider.notifier).success(
        'Deleted ${chosen.length} archive${chosen.length == 1 ? '' : 's'}, freed ${fmtBytes(freed)}');
  }

  Future<void> _deleteArchive(ArchiveItem item) async {
    if (_refuseIfBusy(item)) return;
    final ok = await _confirmDialog(
      title: 'Delete Archive?',
      body: 'Delete "${item.name}"? This cannot be undone.',
      confirmLabel: 'Delete',
    );
    if (!ok) return;
    try {
      await item.archivePath.delete();
      _deleteCardsFor([item]);
      ref.read(libraryProvider.notifier).scan();
    } catch (e) { debugPrint('deleteArchive: $e'); }
  }

  /// Takes [items] off the Archive screen. The files stay; Hidden in the
  /// header brings them back.
  void _hide(List<ArchiveItem> items) {
    ref.read(settingsProvider.notifier).hideArchives(items.map((i) => i.archivePath.path));
    final notifier = ref.read(_exProvider.notifier);
    notifier.state = Map.of(notifier.state)
      ..removeWhere((path, st) => !st.isActive && items.any((i) => i.archivePath.path == path));
    if (items.any((i) => i.archivePath.path == _selectedPath)) setState(() => _selectedPath = null);
  }

  void _clearCompleted(List<ArchiveItem> items, Map<String, _ExState> exStates) {
    final notifier = ref.read(_exProvider.notifier);
    final updated = Map<String, _ExState>.from(notifier.state);
    for (final item in items) {
      updated.remove(item.archivePath.path);
    }
    notifier.state = updated;
  }

  /// Deletes the archive files only. Archive never deletes folders: an
  /// extracted folder is usually an installed game.
  Future<void> _clearAndDeleteCompleted(
      List<ArchiveItem> all, Map<String, _ExState> exStates) async {
    final items = all.where((a) => !_isBusy(a)).toList();
    if (items.isEmpty) return;
    final ok = await _confirmDialog(
      title: 'Delete ${items.length} archive file${items.length == 1 ? '' : 's'}?',
      body: 'The archive files are deleted. The games they were extracted to stay as they are.\nThis cannot be undone.',
      confirmLabel: 'Clear & Delete All',
    );
    if (!ok) return;
    final files = items.map((i) => i.archivePath.path).toList();
    await compute(_deleteFiles, files);
    for (final path in files) {
      ExtractionLog.forget(path);
    }
    _deleteCardsFor(items);
    _clearCompleted(items, exStates);
    if (mounted) {
      ref.read(libraryProvider.notifier).scan();
      setState(() {});
    }
  }

  void _openFolder(ArchiveItem item) {
    final dir = _extractedDirPath(item);
    final target = Directory(dir).existsSync() ? dir : p.dirname(item.archivePath.path);
    Process.run('explorer', [target]);
  }

  void _copyPath(ArchiveItem item) {
    Clipboard.setData(ClipboardData(text: item.archivePath.path));
    ref.read(notificationProvider.notifier).info('Path copied');
  }

  // ═══════════════════════════════════════════════════════════════════
  // ASSIGN PATCH
  // ═══════════════════════════════════════════════════════════════════

  void _showAssignDialog(ArchiveItem item) {
    final groups = ref.read(libraryProvider).groups;
    final files = _allArchives(groups).map((a) => a.name).toSet();
    final games = groups.where((g) => g.versions.isNotEmpty).toList()
      ..sort((a, b) => a.effectiveTitle.toLowerCase().compareTo(b.effectiveTitle.toLowerCase()));
    showDialog<bool>(
      context: context,
      builder: (_) => _AssignPatchDialog(item: item, groups: games, files: files),
    ).then((changed) {
      if (changed == true && mounted) ref.read(libraryProvider.notifier).scan();
    });
  }

  // ═══════════════════════════════════════════════════════════════════
  // HELPERS
  // ═══════════════════════════════════════════════════════════════════

  /// Where [item] was extracted: the recorded folder, or the archive-named
  /// folder that extractions used before the naming planner.
  String _extractedDirPath(ArchiveItem item) =>
      ExtractionLog.folderFor(item.archivePath.path) ??
      p.join(
        p.dirname(item.archivePath.path),
        p.basenameWithoutExtension(item.archivePath.path),
      );

  Future<bool> _confirmDialog({
    required String title,
    required String body,
    required String confirmLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.borderMd,
          side: BorderSide(color: AppColors.border),
        ),
        title: Text(title,
            style: AppText.ui(
                fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
        content: Text(body,
            style: AppText.ui(fontSize: 12, color: AppColors.textSecondary,
                height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: AppText.ui(fontSize: 12, color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel,
                style: AppText.ui(fontSize: 12, color: AppColors.danger,
                    fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    return result == true;
  }

  // ── Background isolate helpers ──────────────────────────────────

  /// Only for the app's own staging folders (`.vnp-extract-…`), never for a
  /// game or an extracted folder.
  static Future<void> _deleteDir(String path) async {
    final dir = Directory(path);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  static Future<void> _deleteFiles(List<String> paths) async {
    for (final path in paths) {
      final file = File(path);
      if (file.existsSync()) try { file.deleteSync(); } catch (_) {}
    }
  }
}

// ═══════════════════════════════════════════════════════════════════
// SHARED SMALL WIDGETS
// ═══════════════════════════════════════════════════════════════════

class _Chip extends StatefulWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.active, required this.onTap});
  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit:  (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: widget.active
                ? AppColors.accentGlow
                : _hovered
                    ? AppColors.bgHover
                    : AppColors.bgSecondary,
            borderRadius: AppRadius.borderSm,
            border: Border.all(
              color: widget.active ? AppColors.accentDim : AppColors.border,
            ),
          ),
          child: Text(
            widget.label,
            style: AppText.ui(
              fontSize: 11,
              fontWeight: widget.active ? FontWeight.w600 : FontWeight.w400,
              color: widget.active ? AppColors.accentLight : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderBtn extends StatefulWidget {
  final String label;
  final VoidCallback onTap;
  const _HeaderBtn({required this.label, required this.onTap});
  @override
  State<_HeaderBtn> createState() => _HeaderBtnState();
}

class _HeaderBtnState extends State<_HeaderBtn> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.textSecondary;
    final hc = AppColors.textPrimary;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit:  (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: _hovered ? c.withValues(alpha: 0.1) : Colors.transparent,
            border: Border.all(
              color: _hovered ? c : AppColors.border,
            ),
            borderRadius: AppRadius.borderSm,
          ),
          child: Text(
            widget.label,
            style: AppText.ui(
              fontSize: 11,
              color: _hovered ? hc : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SmallIconBtn extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  const _SmallIconBtn({required this.icon, required this.onTap, this.tooltip});
  @override
  State<_SmallIconBtn> createState() => _SmallIconBtnState();
}

class _SmallIconBtnState extends State<_SmallIconBtn> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip ?? '',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit:  (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: TapTarget(
          onTap: widget.onTap,
          child: Icon(
            widget.icon,
            size: 12,
            color: _hovered ? AppColors.textPrimary : AppColors.textMuted,
          ),
        ),
      ),
    );
  }
}
