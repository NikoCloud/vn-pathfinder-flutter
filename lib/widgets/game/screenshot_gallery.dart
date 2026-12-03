import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../models/game_group.dart';
import '../../providers/library_provider.dart';
import '../../providers/notification_provider.dart';
import '../../services/drive_info.dart' show moveToTrash;
import '../../services/folder_picker.dart';
import '../../services/gallery_service.dart';
import '../../services/screenshots.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../common/art.dart';
import '../common/kit.dart';
import '../detail/screenshot_lightbox.dart';

/// Bumped when screenshots change (deleted, kept), so the lists read again.
final screenshotsEpochProvider = StateProvider<int>((ref) => 0);

/// A game's screenshots, newest first (#54).
final gameScreenshotsProvider = FutureProvider.family<List<Shot>, GameGroup>((ref, g) {
  ref.watch(screenshotsEpochProvider);
  return Isolate.run(() => shotsFor(g));
});

/// Every game's screenshots, by game, the game with the newest one first.
final allScreenshotsProvider = FutureProvider<List<(GameGroup, List<Shot>)>>((ref) {
  ref.watch(screenshotsEpochProvider);
  final groups = ref.watch(libraryGroupsProvider).where((g) => g.versions.isNotEmpty).toList();
  return Isolate.run(() {
    final out = [
      for (final g in groups)
        if (shotsFor(g) case final shots when shots.isNotEmpty) (g, shots),
    ];
    out.sort((a, b) => b.$2.first.taken.compareTo(a.$2.first.taken));
    return out;
  });
});

/// The game page's screenshots section: the newest ones, and the rest in the
/// manager.
class GameScreenshots extends ConsumerWidget {
  final GameGroup group;
  const GameScreenshots({super.key, required this.group});

  static const _shown = 6;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shots = ref.watch(gameScreenshotsProvider(group)).valueOrNull ?? const <Shot>[];
    if (shots.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Your screenshots', style: AppText.display(fontSize: 21, height: 1.15, color: AppColors.textPrimary)),
            ),
            VpButton(
              label: shots.length > _shown ? 'All ${shots.length}' : 'Manage',
              tone: VpTone.quiet,
              small: true,
              onTap: () => showScreenshotManager(context, only: group),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text("Taken while playing (S in Ren'Py games). Kept when a version is removed.", style: AppText.meta(color: AppColors.textMuted)),
        const SizedBox(height: 9),
        ShotGrid(group: group, shots: shots.take(_shown).toList(), all: shots),
      ],
    );
  }
}

/// Thumbnails of [shots]; clicking one opens [all] at it, right-click for the
/// rest.
class ShotGrid extends ConsumerWidget {
  final GameGroup group;
  final List<Shot> shots;
  final List<Shot> all;
  final int columns;
  const ShotGrid({super.key, required this.group, required this.shots, required this.all, this.columns = 3});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final shot in shots)
              Tooltip(
                message:
                    '${shot.version.isEmpty ? '' : '${fmtVersion(shot.version)} · '}'
                    '${DateFormat.yMMMd().add_jm().format(shot.taken)}${shot.kept ? ' · kept from a removed version' : ''}',
                waitDuration: const Duration(milliseconds: 600),
                child: Pressable(
                  onTap: () => _openLightbox(context, all, all.indexOf(shot)),
                  onSecondaryTapDown: (d) => _shotMenu(context, ref, group, shot, d.globalPosition),
                  label: 'Screenshot ${shot.name}',
                  radius: const BorderRadius.all(Radius.circular(6)),
                  builder: (context, states) => SizedBox(
                    width: width,
                    height: width * 9 / 16,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.all(Radius.circular(6)),
                      child: GameArt(source: shot.path, decodeWidth: 400),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

void _openLightbox(BuildContext context, List<Shot> shots, int index) {
  Navigator.push(
    context,
    PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.transparent,
      pageBuilder: (context, _, _) =>
          ScreenshotLightbox(paths: [for (final s in shots) s.path], initialIndex: index.clamp(0, shots.length - 1)),
    ),
  );
}

Future<void> _shotMenu(BuildContext context, WidgetRef ref, GameGroup g, Shot shot, Offset at) async {
  final choice = await showVpMenu<String>(
    context: context,
    position: at,
    items: const [
      VpMenuItem('open', 'Open full size', icon: Icons.open_in_full),
      VpMenuItem('copy', 'Copy image', icon: Icons.copy),
      VpMenuItem('folder', 'Show in folder', icon: Icons.folder_open),
      VpMenuItem('export', 'Export to a folder…', icon: Icons.drive_file_move_outline),
      VpMenuItem.divider(),
      VpMenuItem('card', "Use as the game's card image", icon: Icons.image_outlined, hint: 'Also the page background'),
      VpMenuItem('gallery', "Add to the game's images", icon: Icons.add_photo_alternate_outlined),
      VpMenuItem.divider(),
      VpMenuItem('delete', 'Delete', icon: Icons.delete_outline, danger: true, hint: 'To the Recycle Bin'),
    ],
  );
  if (choice == null || !context.mounted) return;
  await shotAction(context, ref, g, [shot], choice);
}

/// Does [action] to [shots]. Shared by the menu and the manager's buttons.
Future<void> shotAction(BuildContext context, WidgetRef ref, GameGroup g, List<Shot> shots, String action) async {
  final notify = ref.read(notificationProvider.notifier);
  if (shots.isEmpty) return;
  final shot = shots.first;
  try {
    switch (action) {
      case 'open':
        _openLightbox(context, shots, 0);
      case 'copy':
        final ok = await copyImageToClipboard(shot.path);
        if (!ok) await Clipboard.setData(ClipboardData(text: shot.path));
        ok ? notify.info('Image copied') : notify.info('Copied its path instead');
      case 'folder':
        Process.run('explorer', ['/select,', shot.path]);
      case 'export':
        final folder = await pickFolder('Export screenshots');
        if (folder == null) return;
        final n = exportShots([for (final s in shots) s.file], folder);
        notify.success('Exported $n screenshot${n == 1 ? '' : 's'}');
      case 'card':
        final copy = copyAsCardImage(shot.file, g.baseKey);
        ref.read(userDataProvider.notifier).setCustomArt(g.baseKey, copy);
        ref.read(imageEpochProvider.notifier).update((n) => n + 1);
        notify.success("Set as ${g.effectiveTitle}'s card image");
      case 'gallery':
        GalleryService.add(GalleryService.folderFor(g), [for (final s in shots) s.file]);
        ref.read(imageEpochProvider.notifier).update((n) => n + 1);
        notify.success("Added to ${g.effectiveTitle}'s images");
      case 'delete':
        final sure = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Delete ${shots.length == 1 ? 'this screenshot' : '${shots.length} screenshots'}?', style: AppText.heading()),
            content: Text('They go to the Recycle Bin.', style: AppText.body(color: AppColors.textSecondary)),
            actions: [
              VpButton(label: 'Cancel', tone: VpTone.quiet, small: true, onTap: () => Navigator.pop(ctx, false)),
              VpButton(label: 'Delete', tone: VpTone.danger, small: true, onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        );
        if (sure != true) return;
        for (final s in shots) {
          await moveToTrash(s.path);
        }
        notify.info('Moved ${shots.length == 1 ? 'it' : '${shots.length} screenshots'} to the Recycle Bin');
    }
  } catch (e) {
    notify.error(e is FileSystemException ? e.message : '$e');
  }
  ref.read(screenshotsEpochProvider.notifier).update((n) => n + 1);
}

/// The screenshot manager: one game's, or every game's grouped by game.
Future<void> showScreenshotManager(BuildContext context, {GameGroup? only}) => showDialog<void>(
  context: context,
  builder: (_) => _ScreenshotManager(only: only),
);

class _ScreenshotManager extends ConsumerStatefulWidget {
  final GameGroup? only;
  const _ScreenshotManager({this.only});

  @override
  ConsumerState<_ScreenshotManager> createState() => _ScreenshotManagerState();
}

class _ScreenshotManagerState extends ConsumerState<_ScreenshotManager> {
  @override
  Widget build(BuildContext context) {
    final only = widget.only;
    final AsyncValue<List<(GameGroup, List<Shot>)>> data = only == null
        ? ref.watch(allScreenshotsProvider)
        : ref.watch(gameScreenshotsProvider(only)).whenData((s) => [if (s.isNotEmpty) (only, s)]);
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(32),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: Row(
                children: [
                  Expanded(child: Text(only == null ? 'Screenshots' : '${only.effectiveTitle}: screenshots', style: AppText.heading())),
                  VpIconButton(icon: Icons.close, tooltip: 'Close', onTap: () => Navigator.pop(context)),
                ],
              ),
            ),
            Divider(height: 1, color: AppColors.border),
            Expanded(
              child: data.when(
                loading: () => Center(child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent)),
                error: (e, _) => Center(
                  child: Text('$e', style: AppText.body(color: AppColors.textMuted)),
                ),
                data: (games) => games.isEmpty
                    ? Center(
                        child: Text(
                          "No screenshots yet. Press S in a Ren'Py game to take one.",
                          style: AppText.body(color: AppColors.textMuted),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.all(20),
                        children: [
                          for (final (g, shots) in games) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: Text('${g.effectiveTitle}  ·  ${shots.length}', style: AppText.body(fontWeight: FontWeight.w600)),
                                ),
                                VpButton(
                                  label: 'Export all',
                                  tone: VpTone.quiet,
                                  small: true,
                                  onTap: () => shotAction(context, ref, g, shots, 'export'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ShotGrid(group: g, shots: shots, all: shots, columns: 5),
                            const SizedBox(height: 22),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
