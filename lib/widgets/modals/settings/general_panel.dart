part of '../settings_modal.dart';

// ══════════════════════════════════════════════════════════════════════════════
// GENERAL PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _GeneralPanel extends ConsumerWidget {
  const _GeneralPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return _PanelScroll(children: [
      _SettingGroup(title: 'Library', children: [
        const _LibraryFolders(),
        _SettingRow(
          label: 'Slideshow Interval',
          subtitle: 'Auto-advance time for screenshot carousel',
          trailing: _SliderRow(
            value: settings.slideshowInterval,
            min: 0.5,
            max: 30.0,
            divisions: 59,
            label: '${settings.slideshowInterval.toStringAsFixed(1)}s',
            onChanged: notifier.setSlideshowInterval,
          ),
        ),
        _SettingRow(
          label: 'Auto-Backup',
          subtitle: 'Backup library data on startup',
          trailing: _ToggleSwitch(
            value: settings.autoBackup,
            onChanged: notifier.setAutoBackup,
          ),
        ),
        _SettingRow(
          label: 'Minimize to Tray',
          subtitle: 'Minimizing hides the window to the system tray',
          trailing: _ToggleSwitch(
            value: settings.minimizeToTray,
            onChanged: notifier.setMinimizeToTray,
          ),
        ),
      ]),
      _SettingGroup(title: 'Maintenance', children: [
        _SettingRow(
          label: 'Orphaned File Scanner',
          subtitle: 'Find unrecognised files in your library folders',
          trailing: _SmallButton(
            'Scan Now',
            onTap: () {
              showOrphanScannerModal(context);
            },
          ),
        ),
        if (isDevBuild || libraryLocalFetchReady)
          _SettingRow(
            label: 'Fill in from game files (not ready)',
            subtitle: "Local fetch on every Ren'Py game, with undo. Development builds only for now",
            trailing: _SmallButton('Open', onTap: () => showLocalFillDialog(context)),
          ),
      ]),
    ]);
  }
}


// ── Library folders ───────────────────────────────────────────────────────────

/// Free space for one folder's drive. Settings reads it again each time it
/// opens.
final _diskSpaceProvider =
    FutureProvider.autoDispose.family<DiskSpace?, String>((ref, dir) => diskSpaceFor(dir));

/// Every library folder, in order, with its drive's free space. Downloads go
/// to the first one; drag the handles to choose which that is.
class _LibraryFolders extends ConsumerWidget {
  const _LibraryFolders();

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final result = await pickFolder('Add a library folder');
    if (result == null) return;
    final problem = ref.read(settingsProvider.notifier).addLibraryDir(result);
    if (problem != null && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dirs = ref.watch(libraryDirsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Library folders', style: AppText.ui(fontSize: 13, color: AppColors.textPrimary)),
          const SizedBox(height: 2),
          Text(
            dirs.length > 1
                ? 'Games are found in every folder. Downloads go to the first one, so drag the handles to choose it.'
                : 'Folders with your games in them. Downloads go to the first one.',
            style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          if (dirs.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('No folder yet.', style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
            )
          else
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorder: notifier.moveLibraryDir,
              children: [
                for (var i = 0; i < dirs.length; i++)
                  _LibraryFolderRow(
                    key: ValueKey(dirs[i]),
                    index: i,
                    dir: dirs[i],
                    canDrag: dirs.length > 1,
                    onRemove: () => notifier.removeLibraryDir(dirs[i]),
                    // Up and Down on the focused handle (#32), in
                    // ReorderableListView's terms.
                    onMove: (step) {
                      final to = i + step;
                      if (to < 0 || to >= dirs.length) return;
                      notifier.moveLibraryDir(i, step > 0 ? to + 1 : to);
                    },
                  ),
              ],
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: _SmallButton(dirs.isEmpty ? 'Choose a folder' : '+ Add folder',
                primary: dirs.isEmpty, onTap: () => _add(context, ref)),
          ),
        ],
      ),
    );
  }
}

/// A folder's drag handle, which the keyboard can reach: Up and Down move
/// the folder (#32).
class _MoveHandle extends StatefulWidget {
  final ValueChanged<int> onMove;
  const _MoveHandle({required this.onMove});

  @override
  State<_MoveHandle> createState() => _MoveHandleState();
}

class _MoveHandleState extends State<_MoveHandle> {
  bool _focused = false;
  final _node = FocusNode(debugLabel: 'folder handle');

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void move(int step) {
      widget.onMove(step);
      // The row is rebuilt in its new place; keep the handle focused.
      WidgetsBinding.instance.addPostFrameCallback((_) => _node.requestFocus());
    }

    return FocusableActionDetector(
      focusNode: _node,
      mouseCursor: SystemMouseCursors.grab,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowUp): _MoveIntent(-1),
        SingleActivator(LogicalKeyboardKey.arrowDown): _MoveIntent(1),
      },
      actions: {
        _MoveIntent: CallbackAction<_MoveIntent>(onInvoke: (i) {
          move(i.step);
          return null;
        }),
      },
      child: Tooltip(
        message: 'Drag to reorder, or Up and Down while it has focus',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: AppRadius.borderSm,
            border: _focused ? Border.all(color: AppColors.accent, width: 2) : null,
          ),
          child: Icon(Icons.drag_indicator, size: 18, color: AppColors.textMuted),
        ),
      ),
    );
  }
}

class _MoveIntent extends Intent {
  final int step;
  const _MoveIntent(this.step);
}

class _LibraryFolderRow extends ConsumerWidget {
  final int index;
  final String dir;
  final bool canDrag;
  final VoidCallback onRemove;
  final ValueChanged<int> onMove;

  const _LibraryFolderRow({
    super.key,
    required this.index,
    required this.dir,
    required this.canDrag,
    required this.onRemove,
    required this.onMove,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final space = ref.watch(_diskSpaceProvider(dir));
    final s = space.valueOrNull;
    final offline = space.hasValue && s == null;
    final first = index == 0;

    final status = space.isLoading
        ? 'Checking space…'
        : offline
            ? "Not connected. Its games come back when it is."
            : '${formatBytes(s!.free)} free of ${formatBytes(s.total)}';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
      decoration: BoxDecoration(
        color: AppColors.bgInput,
        borderRadius: AppRadius.borderSm,
        border: Border.all(color: first ? AppColors.accent.withValues(alpha: 0.5) : AppColors.border),
      ),
      child: Row(
        children: [
          if (canDrag)
            ReorderableDragStartListener(
              index: index,
              child: _MoveHandle(onMove: onMove),
            )
          else
            const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Tooltip(
                        message: dir,
                        child: Text(
                          dir,
                          style: AppText.mono(fontSize: 11, color: AppColors.textSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (first) ...[
                      const SizedBox(width: 8),
                      VpBadge(label: 'Downloads', fill: AppColors.accent.withValues(alpha: 0.15), color: AppColors.accentLight),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                if (s != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: s.usedFraction,
                      minHeight: 3,
                      backgroundColor: AppColors.border,
                      color: s.usedFraction > 0.92 ? AppColors.warning : AppColors.accent,
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                Text(status,
                    style: AppText.ui(
                        fontSize: 11, color: offline ? AppColors.warning : AppColors.textMuted)),
                const SizedBox(height: 6),
                Tooltip(
                  message: r'Also find games inside folders in this folder, such as Played\Developer\Game.'
                      '\nTurn off to look only at the top level.',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ToggleSwitch(
                        value: !ref.watch(settingsProvider.select((s) => s.noSubfolderDirs.contains(dir))),
                        onChanged: (on) => ref.read(settingsProvider.notifier).setSearchSubfolders(dir, on),
                      ),
                      const SizedBox(width: 8),
                      Text('Search subfolders', style: AppText.ui(fontSize: 11, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _SmallButton('Remove', onTap: onRemove),
        ],
      ),
    );
  }
}
