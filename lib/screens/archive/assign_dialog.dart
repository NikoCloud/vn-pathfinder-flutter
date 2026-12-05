part of '../archive_screen.dart';

// ═══════════════════════════════════════════════════════════════════
// ASSIGN PATCH DIALOG
// ═══════════════════════════════════════════════════════════════════

/// Game data a file can be linked to: a saved download that lost its file, or
/// a copy of a game's own.
class _DataTarget {
  final ArchiveCard? card;
  final GameGroup? game;
  final String label;
  const _DataTarget(this.label, {this.card, this.game});
}

class _AssignPatchDialog extends ConsumerStatefulWidget {
  final ArchiveItem item;
  final List<GameGroup> groups;

  /// Every archive's name, to tell which saved data has lost its file.
  final Set<String> files;
  const _AssignPatchDialog({required this.item, required this.groups, required this.files});
  @override
  ConsumerState<_AssignPatchDialog> createState() => _AssignPatchDialogState();
}

class _AssignPatchDialogState extends ConsumerState<_AssignPatchDialog> {
  GameGroup? _selectedGroup;
  String?    _selectedVersion;
  bool       _working = false;
  String?    _error;

  /// Copy the file into the game and leave the original, so it can go to
  /// other games too. Off moves it, as before.
  bool _keepOriginal = false;

  /// Linking to game data rather than installing as a patch.
  bool _asData = false;
  late final List<_DataTarget> _targets;
  _DataTarget? _target;
  ArchiveCard? _linked;

  bool get _canHoldGame =>
      widget.item.type.canExtract;

  @override
  void initState() {
    super.initState();
    _selectedGroup = guessPatchGame(p.basenameWithoutExtension(widget.item.name), widget.groups);
    _selectedVersion = _selectedGroup?.latestVersion?.versionStr;

    final cards = ref.read(archiveCardsProvider);
    _linked = cards.where((c) => c.fileName == widget.item.name).firstOrNull;
    final waiting = cards.where((c) => !widget.files.contains(c.fileName));
    _targets = [
      for (final c in waiting)
        _DataTarget('${c.title}${c.version.isEmpty ? '' : ' ${fmtVersion(c.version)}'} (saved download)', card: c),
      for (final g in widget.groups.where((g) => g.versions.any((v) => v.hasVnpf)))
        _DataTarget(g.effectiveTitle, game: g),
    ];
    _target = _targets.where((t) => identical(t.game, _selectedGroup)).firstOrNull;
    _asData = _canHoldGame && (_linked != null || waiting.isNotEmpty);
  }

  /// Links this file to the chosen data.
  Future<void> _assignData() async {
    final target = _target!;
    setState(() { _working = true; _error = null; });
    try {
      _linked?.linkTo('');
      final game = target.game;
      if (target.card != null) {
        target.card!.linkTo(widget.item.name);
      } else if (game != null) {
        await ArchiveCards.fromGame(
          libraryRootFor(ref.read(libraryDirsProvider), widget.item.archivePath.path),
          widget.item.name,
          game.versions.lastWhere((v) => v.hasVnpf),
          version: widget.item.versionStr,
          nameHint: game.displayName,
        );
      }
      ref.read(archiveCardsEpochProvider.notifier).update((n) => n + 1);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() { _working = false; _error = e.toString(); });
    }
  }

  void _removeLink() {
    _linked?.linkTo('');
    ref.read(archiveCardsEpochProvider.notifier).update((n) => n + 1);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.borderMd,
        side: BorderSide(color: AppColors.border),
      ),
      title: Text('Assign',
          style: AppText.ui(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary)),
      // Scrolls when the window is too short for the whole dialog.
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
         child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('File: ${widget.item.name}',
                style: AppText.mono(
                    fontSize: 11, color: AppColors.textSecondary)),
            if (_canHoldGame) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  VpChip(
                    label: 'Game data',
                    selected: _asData,
                    onTap: () => setState(() => _asData = true),
                  ),
                  const SizedBox(width: 6),
                  VpChip(
                    label: 'Patch for a game',
                    selected: !_asData,
                    onTap: () => setState(() => _asData = false),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            if (_asData) ...[
              if (_linked != null) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text('Linked to ${_linked!.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(color: AppColors.textSecondary)),
                    ),
                    VpButton(label: 'Remove link', tone: VpTone.quiet, small: true, onTap: _removeLink),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              Text('Use the data from',
                  style: AppText.ui(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMuted,
                      letterSpacing: 0.8)),
              const SizedBox(height: 6),
              _PickList<_DataTarget>(
                items: _targets,
                selected: _target,
                labelOf: (t) => t.label,
                onSelect: (t) => setState(() => _target = t),
                onConfirm: _working ? null : _assignData,
              ),
              const SizedBox(height: 8),
              Text('It shows as a card here, and the game gets this data when you extract it.',
                  style: AppText.meta(color: AppColors.textMuted)),
            ] else ...[
            Text('Target game',
                style: AppText.ui(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                    letterSpacing: 0.8)),
            const SizedBox(height: 6),
            _PickList<GameGroup>(
              items: widget.groups,
              selected: _selectedGroup,
              labelOf: (g) => g.effectiveTitle,
              onSelect: (g) => setState(() {
                _selectedGroup = g;
                _selectedVersion = g.latestVersion?.versionStr;
              }),
              onConfirm: _working ? null : _assign,
            ),
            if (_selectedGroup != null && _selectedGroup!.versions.length > 1) ...[
              const SizedBox(height: 12),
              Text('Target version',
                  style: AppText.ui(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMuted,
                      letterSpacing: 0.8)),
              const SizedBox(height: 6),
              _Dropdown<String>(
                value: _selectedVersion,
                hint: 'Select version…',
                items: _selectedGroup!.versions.map((v) => v.versionStr).toList(),
                labelOf: fmtVersion,
                onChanged: (v) => setState(() => _selectedVersion = v),
              ),
            ],
            const SizedBox(height: 10),
            InkWell(
              onTap: _working ? null : () => setState(() => _keepOriginal = !_keepOriginal),
              borderRadius: AppRadius.borderSm,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 28,
                    height: 24,
                    child: Checkbox(
                      value: _keepOriginal,
                      activeColor: AppColors.accent,
                      onChanged: _working ? null : (v) => setState(() => _keepOriginal = v ?? false),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Keep the original',
                              style: AppText.ui(fontSize: 12, color: AppColors.textPrimary)),
                          const SizedBox(height: 2),
                          Text('Copies it instead of moving it, so the same file can go to other games too.',
                              style: AppText.meta(color: AppColors.textMuted)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: AppText.ui(
                      fontSize: 11, color: AppColors.danger)),
            ],
          ],
         ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.of(context).pop(),
          child: Text('Cancel',
              style: AppText.ui(
                  fontSize: 12, color: AppColors.textSecondary)),
        ),
        TextButton(
          onPressed: _working || (_asData ? _target == null : _selectedGroup == null)
              ? null
              : (_asData ? _assignData : _assign),
          child: _working
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.accent))
              : Text('Assign',
                  style: AppText.ui(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.accent)),
        ),
      ],
    );
  }

  Future<void> _assign() async {
    final group      = _selectedGroup!;
    final versionStr = _selectedVersion ?? '';
    final version    = group.versions.firstWhere(
      (v) => v.versionStr == versionStr,
      orElse: () => group.latestVersion!,
    );
    setState(() { _working = true; _error = null; });
    try {
      // .patches/ lives at the ROOT of the game directory, NOT inside game/.
      // Patches are moved INTO game/ to activate them (RenPy loads from there).
      final patchesDir = Directory(
          p.join(version.folderPath.path, '.patches'));
      patchesDir.createSync(recursive: true);
      final metaKey = '${group.baseKey}::${versionStr.isEmpty ? '_' : versionStr}';
      final suffix = p.extension(widget.item.name).toLowerCase();

      if (patchExtensions.contains(suffix)) {
        await _assignLoose(patchesDir, metaKey);
      } else if (ArchiveTypeExt.fromExtension(suffix).canExtract) {
        await _assignArchive(patchesDir, metaKey);
      } else {
        throw 'Unsupported patch format: $suffix';
      }

      ref.read(notificationProvider.notifier).success(_keepOriginal
          ? 'Copied to ${group.effectiveTitle}. The original stays here. Turn it on in Properties, Patches.'
          : 'Stored with ${group.effectiveTitle}. Turn it on in Properties, Patches.');
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() { _working = false; _error = e.toString(); });
    }
  }

  /// Move or copy a loose file (.rpa, .rpy, .rpyc, .py) directly into .patches/.
  Future<void> _assignLoose(Directory patchesDir, String metaKey) async {
    var patchName = widget.item.name;
    if (_nameTaken(patchName, patchesDir)) {
      final chosen = await _askPatchName(patchName, patchesDir);
      if (chosen == null) throw 'Not assigned: a patch named $patchName already exists.';
      patchName = chosen;
    }
    final dest = File(p.join(patchesDir.path, patchName));
    final source = widget.item.archivePath;
    if (_keepOriginal) {
      await source.copy(dest.path);
    } else {
      try {
        await source.rename(dest.path);
      } on FileSystemException {
        // The game is on another drive (a second library folder): rename
        // can't cross drives, so copy and then delete.
        await source.copy(dest.path);
        await source.delete();
      }
    }
    ref.read(userDataProvider.notifier).setPatchState(metaKey, patchName, false);
  }

  bool _nameTaken(String name, Directory dir) =>
      File(p.join(dir.path, name)).existsSync() || Directory(p.join(dir.path, name)).existsSync();

  /// Asks for a new name when a patch with this one already exists, suggesting
  /// the old name with today's date. Null if the user cancels.
  Future<String?> _askPatchName(String name, Directory dir) {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final ctrl = TextEditingController(
        text: '${p.basenameWithoutExtension(name)}_$today${p.extension(name)}');
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) {
        final value = ctrl.text.trim();
        final valid = value.isNotEmpty && !_nameTaken(value, dir);
        return AlertDialog(
          backgroundColor: AppColors.bgCard,
          title: Text('Rename Patch',
              style: AppText.ui(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('A patch named "$name" is already assigned to this version.',
                    style: AppText.ui(fontSize: 12, color: AppColors.textSecondary)),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  onChanged: (_) => setDialog(() {}),
                  style: AppText.mono(fontSize: 12, color: AppColors.textPrimary),
                ),
                if (value.isNotEmpty && !valid) ...[
                  const SizedBox(height: 6),
                  Text('That name is taken too.',
                      style: AppText.ui(fontSize: 11, color: AppColors.danger)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel', style: TextStyle(color: AppColors.textMuted)),
            ),
            TextButton(
              onPressed: valid ? () => Navigator.pop(ctx, value) : null,
              child: Text('Rename',
                  style: TextStyle(color: valid ? AppColors.accent : AppColors.textMuted)),
            ),
          ],
        );
      }),
    ).whenComplete(ctrl.dispose);
  }

  /// A patch that comes in an archive. Loose patch files go straight into
  /// .patches/. Anything else stays together as one folder named after the
  /// archive, so a mod with its own images or folders keeps them, as in 1.0.
  Future<void> _assignArchive(Directory patchesDir, String metaKey) async {
    final archive = widget.item.archivePath.path;
    // Inside patchesDir so rename() never crosses drive boundaries.
    final tmp = Directory(p.join(patchesDir.path, '.tmp_${DateTime.now().millisecondsSinceEpoch}'));
    tmp.createSync(recursive: true);
    try {
      if (widget.item.type.needs7Zip) {
        final sevenZip = findSevenZip();
        if (sevenZip == null) throw '7-Zip not found. Install 7-Zip to assign RAR and 7z patches.';
        // Through extractWith7Zip, which never lets 7-Zip wait for a
        // password on its input (#67).
        try {
          await ExtractionJob().extractWith7Zip(sevenZip, archive, tmp.path, (_) {});
        } on ExtractionNeedsPassword {
          throw 'This patch has a password. Extract it in the Archive first (it asks for the password there).';
        }
      } else {
        await ExtractionJob().extractZip(archive, tmp.path, (_) {});
      }

      final names = await storeUnpackedPatch(
        tmp,
        patchesDir,
        folderName: p.basenameWithoutExtension(widget.item.name),
        chooseName: (taken) => _askPatchName(taken, patchesDir),
      );
      for (final name in names) {
        ref.read(userDataProvider.notifier).setPatchState(metaKey, name, false);
      }
      if (!_keepOriginal) await widget.item.archivePath.delete();
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }
}

/// A list you can search, for picking one game out of hundreds. A second click
/// on the same row confirms, as a double-click did in 1.0.
class _PickList<T> extends StatefulWidget {
  final List<T> items;
  final T? selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onSelect;
  final VoidCallback? onConfirm;

  const _PickList({
    required this.items,
    required this.selected,
    required this.labelOf,
    required this.onSelect,
    required this.onConfirm,
  });

  @override
  State<_PickList<T>> createState() => _PickListState<T>();
}

class _PickListState<T> extends State<_PickList<T>> {
  static const _rowHeight = 32.0;
  String _query = '';
  DateTime? _lastTap;
  late final _scroll = ScrollController(
    initialScrollOffset: () {
      final index = widget.selected == null ? -1 : widget.items.indexOf(widget.selected as T);
      return index < 3 ? 0.0 : (index - 2) * _rowHeight;
    }(),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _tap(T item) {
    final now = DateTime.now();
    final again = item == widget.selected &&
        _lastTap != null &&
        now.difference(_lastTap!) < const Duration(milliseconds: 400);
    _lastTap = now;
    widget.onSelect(item);
    if (again) widget.onConfirm?.call();
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final items = query.isEmpty
        ? widget.items
        : widget.items.where((i) => widget.labelOf(i).toLowerCase().contains(query)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        VpField(hint: 'Search', icon: Icons.search, onChanged: (v) => setState(() => _query = v)),
        const SizedBox(height: 6),
        Container(
          height: 200,
          decoration: BoxDecoration(
            color: AppColors.bgInput,
            border: Border.all(color: AppColors.border),
            borderRadius: AppRadius.borderMd,
          ),
          child: items.isEmpty
              ? Center(child: Text('Nothing matches.', style: AppText.body(color: AppColors.textMuted)))
              : ListView.builder(
                  controller: _scroll,
                  itemExtent: _rowHeight,
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final on = item == widget.selected;
                    return Pressable(
                      onTap: () => _tap(item),
                      selected: on,
                      label: widget.labelOf(item),
                      radius: BorderRadius.zero,
                      builder: (context, states) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.centerLeft,
                        color: on
                            ? AppColors.bgActive
                            : states.contains(WidgetState.hovered)
                                ? AppColors.bgHover
                                : Colors.transparent,
                        child: Text(widget.labelOf(item),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body()),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  final T? value;
  final String hint;
  final List<T> items;
  final String Function(T) labelOf;
  final ValueChanged<T?> onChanged;

  const _Dropdown({
    required this.value,
    required this.hint,
    required this.items,
    required this.labelOf,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.bgInput,
        border: Border.all(color: AppColors.border),
        borderRadius: AppRadius.borderSm,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          hint: Text(hint,
              style: AppText.ui(fontSize: 12, color: AppColors.textMuted)),
          isDense: true,
          isExpanded: true,
          style: AppText.ui(fontSize: 12, color: AppColors.textPrimary),
          dropdownColor: AppColors.bgCard,
          icon: Icon(Icons.expand_more, size: 14, color: AppColors.textMuted),
          items: items
              .map((item) => DropdownMenuItem<T>(
                    value: item,
                    child: Text(labelOf(item), overflow: TextOverflow.ellipsis),
                  ))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}
