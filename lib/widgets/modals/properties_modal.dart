import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../models/game_group.dart';
import '../../models/game_version.dart';
import '../../models/user_data.dart';
import '../../providers/library_provider.dart';
import '../../services/gallery_service.dart';
import '../../services/scanner_service.dart';
import '../common/kit.dart' show TapTarget;

// ── Entry point ───────────────────────────────────────────────────────────────

void showPropertiesModal(BuildContext context, GameGroup group, {bool openArt = false}) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => PropertiesModal(group: group, openArt: openArt),
  );
}

// ── Tab enum ──────────────────────────────────────────────────────────────────

enum _Tab { general, launch, versions, patches, art }

// ── Root modal ────────────────────────────────────────────────────────────────

class PropertiesModal extends ConsumerStatefulWidget {
  final GameGroup group;
  final bool openArt;
  const PropertiesModal({super.key, required this.group, this.openArt = false});

  @override
  ConsumerState<PropertiesModal> createState() => _PropertiesModalState();
}

class _PropertiesModalState extends ConsumerState<PropertiesModal> {
  late _Tab _tab = widget.openArt ? _Tab.art : _Tab.general;

  @override
  Widget build(BuildContext context) {
    // Always read freshest group from provider
    final libState = ref.watch(libraryProvider);
    final group = libState.groups.firstWhere(
      (g) => g.baseKey == widget.group.baseKey,
      orElse: () => widget.group,
    );
    final ud = ref.watch(userDataProvider);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 580),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.bgSecondary,
            borderRadius: AppRadius.borderLg,
            border: Border.all(color: AppColors.borderLight),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.6),
                blurRadius: 40,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: AppRadius.borderLg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ModalHeader(
                  title: group.effectiveTitle,
                  onClose: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TabSidebar(
                        selected: _tab,
                        onSelect: (t) => setState(() => _tab = t),
                      ),
                      VerticalDivider(
                          width: 1, thickness: 1, color: AppColors.border),
                      Expanded(child: _buildPanel(group, ud)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel(GameGroup group, UserData ud) {
    return switch (_tab) {
      _Tab.general  => _GeneralPanel(group: group, userData: ud),
      _Tab.launch   => _LaunchPanel(group: group),
      _Tab.versions => _VersionsPanel(group: group),
      _Tab.patches  => _PatchesPanel(group: group, userData: ud),
      _Tab.art      => _ArtPanel(group: group, userData: ud),
    };
  }
}

// ── Header ────────────────────────────────────────────────────────────────────

class _ModalHeader extends StatelessWidget {
  final String title;
  final VoidCallback onClose;
  const _ModalHeader({required this.title, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.bgCard,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.tune_outlined, size: 15, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Text(
            'Properties',
            style: AppText.ui(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary),
          ),
          const SizedBox(width: 8),
          Container(
            width: 1,
            height: 14,
            color: AppColors.border,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: AppText.ui(
                  fontSize: 12, color: AppColors.textSecondary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _CloseBtn(onTap: onClose),
        ],
      ),
    );
  }
}

class _CloseBtn extends StatefulWidget {
  final VoidCallback onTap;
  const _CloseBtn({required this.onTap});
  @override
  State<_CloseBtn> createState() => _CloseBtnState();
}

class _CloseBtnState extends State<_CloseBtn> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: _hovered ? AppColors.danger.withValues(alpha: 0.2) : Colors.transparent,
            borderRadius: AppRadius.borderXs,
          ),
          child: Icon(Icons.close,
              size: 14,
              color: _hovered ? AppColors.danger : AppColors.textMuted),
        ),
      ),
    );
  }
}

// ── Tab sidebar ───────────────────────────────────────────────────────────────

class _TabSidebar extends StatelessWidget {
  final _Tab selected;
  final ValueChanged<_Tab> onSelect;
  const _TabSidebar({required this.selected, required this.onSelect});

  static const _tabs = [
    (_Tab.general,  Icons.info_outline,         'General'),
    (_Tab.launch,   Icons.rocket_launch_outlined, 'Launch Options'),
    (_Tab.versions, Icons.layers_outlined,       'Versions'),
    (_Tab.patches,  Icons.extension_outlined,    'Patches'),
    (_Tab.art,      Icons.image_outlined,        'Art'),
  ];

  @override
  Widget build(BuildContext context) {
    // Mockup's tab rail is 160px with text-only tabs; the icon + selection
    // marker need the extra room for "Launch Options" (bold when selected).
    return SizedBox(
      width: 168,
      child: ColoredBox(
        color: AppColors.bgCard,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: _tabs.map((t) => _SidebarTab(
            icon: t.$2,
            label: t.$3,
            selected: selected == t.$1,
            onTap: () => onSelect(t.$1),
          )).toList(),
        ),
      ),
    );
  }
}

class _SidebarTab extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _SidebarTab({
    required this.icon, required this.label,
    required this.selected, required this.onTap,
  });
  @override
  State<_SidebarTab> createState() => _SidebarTabState();
}

class _SidebarTabState extends State<_SidebarTab> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final fg = widget.selected ? AppColors.accentLight : AppColors.textSecondary;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: Container(
          color: widget.selected
              ? AppColors.bgActive
              : _hovered ? AppColors.bgHover : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            children: [
              if (widget.selected)
                Container(
                  width: 2, height: 14,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                )
              else
                const SizedBox(width: 12),
              Icon(widget.icon, size: 14, color: fg),
              const SizedBox(width: 8),
              Flexible(
                child: Text(widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.ui(
                      fontSize: 12,
                      fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
                      color: fg,
                    )),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Shared panel helpers ──────────────────────────────────────────────────────

class _PanelScroll extends StatelessWidget {
  final List<Widget> children;
  const _PanelScroll({required this.children});
  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.bgSecondary,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: children,
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(text,
          style: AppText.ui(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
              color: AppColors.textMuted)),
    );
  }
}

class _StyledField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final VoidCallback? onEditingComplete;
  const _StyledField({
    required this.controller,
    required this.hint,
    this.onEditingComplete,
  });
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.bgInput,
        border: Border.all(color: AppColors.border),
        borderRadius: AppRadius.borderSm,
      ),
      child: TextField(
        controller: controller,
        maxLines: 1,
        onEditingComplete: onEditingComplete,
        style: AppText.ui(fontSize: 12, color: AppColors.textPrimary),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppText.ui(fontSize: 12, color: AppColors.textMuted),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          border: InputBorder.none,
          isDense: true,
        ),
      ),
    );
  }
}

Widget _sectionGap() => const SizedBox(height: 20);

// ══════════════════════════════════════════════════════════════════════════════
// GENERAL PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _GeneralPanel extends ConsumerStatefulWidget {
  final GameGroup group;
  final UserData userData;
  const _GeneralPanel({required this.group, required this.userData});

  @override
  ConsumerState<_GeneralPanel> createState() => _GeneralPanelState();
}

class _GeneralPanelState extends ConsumerState<_GeneralPanel> {
  late TextEditingController _nameCtrl;

  @override
  void initState() {
    super.initState();
    // Prefer metadata.json title (written by Save Name / Fetch Metadata),
    // fall back to customDisplayNames (legacy), then the parsed folder name.
    _nameCtrl = TextEditingController(
        text: widget.group.latestVersion?.metaTitle.isNotEmpty == true
            ? widget.group.latestVersion!.metaTitle
            : widget.userData.customDisplayNames[widget.group.baseKey] ??
                widget.group.displayName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final ud = widget.userData;
    final isHidden = ud.hidden.contains(g.baseKey);
    final v = g.latestVersion;

    return _PanelScroll(children: [
      // Display Name
      const _FieldLabel('Display name'),
      _StyledField(
        controller: _nameCtrl,
        hint: g.displayName,
        onEditingComplete: _saveName,
      ),
      const SizedBox(height: 6),
      Align(
        alignment: Alignment.centerRight,
        child: _SmBtn('Save Name', primary: true, onTap: _saveName),
      ),

      _sectionGap(),

      // Folder info
      const _FieldLabel('Folder'),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.bgCard,
          border: Border.all(color: AppColors.border),
          borderRadius: AppRadius.borderSm,
        ),
        child: Text(
          v?.folderPath.path ?? '—',
          style: AppText.mono(
              fontSize: 11, color: AppColors.textSecondary),
        ),
      ),

      _sectionGap(),

      // Hide toggle
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Hide from Library',
                    style: AppText.ui(
                        fontSize: 13, color: AppColors.textPrimary)),
                const SizedBox(height: 2),
                Text('Hidden games are excluded from all views',
                    style: AppText.ui(
                        fontSize: 11, color: AppColors.textMuted)),
              ],
            ),
          ),
          _ToggleSwitch(
            value: isHidden,
            onChanged: (v) {
              ref.read(userDataProvider.notifier).setHidden(g.baseKey, v);
            },
          ),
        ],
      ),
    ]);
  }

  Future<void> _saveName() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;

    // 1) Persist to UserData (userdata.json) for legacy compat
    ref.read(userDataProvider.notifier).setCustomDisplayName(
          widget.group.baseKey, name);

    // 2) Write into .vnpf/metadata.json so effectiveTitle (metaTitle) picks
    //    it up immediately — this is what every widget reads for display.
    final v = widget.group.latestVersion;
    if (v != null) {
      final meta = Map<String, dynamic>.from(loadGameMetadata(v.folderPath));
      meta['title'] = name;
      await saveGameMetadata(v.folderPath, meta);
      // Re-scan so the library list and detail panel update in real time.
      ref.read(libraryProvider.notifier).scan();
    }
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// LAUNCH PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _LaunchPanel extends ConsumerStatefulWidget {
  final GameGroup group;
  const _LaunchPanel({required this.group});

  @override
  ConsumerState<_LaunchPanel> createState() => _LaunchPanelState();
}

class _LaunchPanelState extends ConsumerState<_LaunchPanel> {
  late TextEditingController _argsCtrl;

  @override
  void initState() {
    super.initState();
    _argsCtrl = TextEditingController(
        text: widget.group.latestVersion?.metaLaunchArgs ?? '');
  }

  @override
  void dispose() {
    _argsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final v = g.latestVersion;

    return _PanelScroll(children: [
      // Executable Path
      const _FieldLabel('Executable path'),
      Row(
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.bgCard,
                border: Border.all(color: AppColors.border),
                borderRadius: AppRadius.borderSm,
              ),
              child: Text(
                v?.exePath?.path ?? 'Auto-detected',
                style: AppText.mono(
                  fontSize: 11,
                  color: v?.exePath != null
                      ? AppColors.textSecondary
                      : AppColors.textMuted,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _SmBtn('Browse', onTap: () => _pickExe(v)),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        'The main executable used to launch this game. If not specified, we will attempt to auto-detect it.',
        style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
      ),

      _sectionGap(),

      // Launch Arguments
      const _FieldLabel('Launch arguments'),
      _StyledField(
        controller: _argsCtrl,
        hint: 'e.g. -v --windowed',
        onEditingComplete: _saveArgs,
      ),
      const SizedBox(height: 6),
      Row(
        children: [
          Expanded(
            child: Text(
              'Advanced users only. Arguments will be passed to the game executable on launch.',
              style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 8),
          _SmBtn('Save Arguments', primary: true, onTap: _saveArgs),
        ],
      ),
    ]);
  }

  void _saveArgs() async {
    final v = widget.group.latestVersion;
    if (v == null) return;

    final args = _argsCtrl.text.trim();
    final meta = Map<String, dynamic>.from(v.metadata)
      ..['launch_arguments'] = args;
    
    await saveGameMetadata(v.folderPath, meta);
    ref.read(libraryProvider.notifier).scan();
  }

  Future<void> _pickExe(GameVersion? v) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Select executable',
      type: FileType.custom,
      allowedExtensions: ['exe'],
      lockParentWindow: true,
      initialDirectory: v?.folderPath.path,
    );
    if (result != null && result.files.single.path != null) {
      final path = result.files.single.path!;
      if (v != null) {
        final meta = Map<String, dynamic>.from(v.metadata)
          ..['exe_override'] = path;
        await saveGameMetadata(v.folderPath, meta);
        ref.read(libraryProvider.notifier).scan();
      }
    }
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// VERSIONS PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _VersionsPanel extends ConsumerWidget {
  final GameGroup group;
  const _VersionsPanel({required this.group});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final versions = group.versions;

    if (versions.isEmpty) {
      return Center(
        child: Text('No versions installed.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
      );
    }

    return _PanelScroll(
      children: versions.reversed.map((v) {
        final isLatest = v == group.latestVersion;
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: AppRadius.borderMd,
            border: Border.all(
              color: isLatest ? AppColors.accentDim : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          v.versionStr.isNotEmpty ? fmtVersion(v.versionStr) : 'Unknown version',
                          style: AppText.ui(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        if (isLatest) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.accentGlow,
                              borderRadius: AppRadius.borderXs,
                            ),
                            child: Text('Latest',
                                style: AppText.ui(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.accentLight,
                                    letterSpacing: 0.5)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      v.folderPath.path,
                      style: AppText.mono(
                          fontSize: 11, color: AppColors.textMuted),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (v.exePath != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '▶ ${p.basename(v.exePath!.path)}',
                        style: AppText.ui(
                            fontSize: 11, color: AppColors.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // A version merged in from another game can be split back out.
              if (v.baseKey != group.baseKey) ...[
                _SmBtn(
                  'Separate',
                  onTap: () {
                    ref.read(userDataProvider.notifier).unmergeGame(v.baseKey);
                    Navigator.of(context).pop();
                  },
                ),
                const SizedBox(width: 6),
              ],
              _SmBtn(
                'Open Folder',
                onTap: () async {
                  await Process.run('explorer', [v.folderPath.path]);
                },
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// PATCHES PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _PatchesPanel extends ConsumerWidget {
  final GameGroup group;
  final UserData userData;
  const _PatchesPanel({required this.group, required this.userData});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final versions = group.versions;

    if (versions.isEmpty) {
      return Center(
        child: Text('No versions installed.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
      );
    }

    final items = <Widget>[];

    for (final v in versions.reversed) {
      final metaKey   = '${group.baseKey}::${v.versionStr.isEmpty ? '_' : v.versionStr}';
      // .patches/ lives at the ROOT of the game dir (sibling of game/), NOT inside game/.
      // Inactive patches sit here — outside RenPy's load path so they're not loaded.
      final patchDir  = Directory(p.join(v.folderPath.path, '.patches'));
      // game/ is where RenPy loads resources. Active patches are moved here.
      final gameDir   = Directory(p.join(v.folderPath.path, 'game'));

      // Build patch list purely from the filesystem — userdata is only used as a
      // fallback manifest for patches that are currently ACTIVE (in game/ so they
      // won't appear in the .patches/ scan).
      final Map<String, bool> patchStates = {};

      // Step 1 — everything in .patches/ is an INACTIVE patch.
      if (patchDir.existsSync()) {
        for (final entry in patchDir.listSync()) {
          final name = p.basename(entry.path);
          patchStates[name] = false;
        }
      }

      // Step 2 — check userdata for patches that are currently ACTIVE (in game/).
      // Only trust a patch as active if the file/dir actually exists in game/.
      final knownPatches = userData.appliedPatches[metaKey] ?? {};
      for (final patchName in knownPatches.keys) {
        final inGame = File(p.join(gameDir.path, patchName)).existsSync() ||
            Directory(p.join(gameDir.path, patchName)).existsSync();
        if (inGame) {
          patchStates[patchName] = true; // confirmed active on disk
        } else if (!patchStates.containsKey(patchName)) {
          // Known to userdata but not found anywhere — show as inactive
          // so the user can see it (it might be missing/corrupt).
          patchStates[patchName] = false;
        }
      }

      if (patchStates.isEmpty) continue;

      items.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 4),
          child: Text(
            v.versionStr.isNotEmpty ? fmtVersion(v.versionStr) : 'Unknown version',
            style: AppText.ui(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.textMuted,
                letterSpacing: 0.4),
          ),
        ),
      );

      for (final entry in patchStates.entries) {
        final patchName = entry.key;
        final isActive = entry.value;
        items.add(_PatchRow(
          patchName: patchName,
          isActive: isActive,
          onToggle: (active) async {
            final error = await _togglePatch(v, metaKey, patchName, active, ref);
            if (error != null && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(error), backgroundColor: AppColors.danger),
              );
            }
          },
        ));
      }
      items.add(const SizedBox(height: 8));
    }

    // Build the scan callback: one closure that covers all versions for this group.
    // We pass the per-version scan data as a list so the button can iterate.
    final scanTargets = [
      for (final v in versions)
        (
          version: v,
          metaKey: '${group.baseKey}::${v.versionStr.isEmpty ? '_' : v.versionStr}',
        ),
    ];

    if (items.isEmpty) {
      return Column(
        children: [
          _ScanBar(
            versions: scanTargets,
            onScan: (targets) => _runScan(targets, ref),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No patches found.\nUse the Archives tab → Assign Patch\nto add patches for this game.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: AppColors.textMuted, fontSize: 12, height: 1.7),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ScanBar(
          versions: scanTargets,
          onScan: (targets) => _runScan(targets, ref),
        ),
        Expanded(child: _PanelScroll(children: items)),
      ],
    );
  }

  /// Walks disk for every version in [targets], reconciles with userdata, returns summary.
  Future<String> _runScan(
    List<({GameVersion version, String metaKey})> targets,
    WidgetRef ref,
  ) async {
    int removed = 0;
    int fixed = 0;

    for (final t in targets) {
      final rootPath  = t.version.folderPath.path;
      final patchesDir = Directory(p.join(rootPath, '.patches'));
      final gameDir    = Directory(p.join(rootPath, 'game'));

      // Build ground-truth map from disk.
      final Map<String, bool> synced = {};

      // Everything physically in .patches/ is an inactive patch.
      if (patchesDir.existsSync()) {
        for (final entry in patchesDir.listSync()) {
          synced[p.basename(entry.path)] = false;
        }
      }

      // For every patch recorded in userdata, check where it actually lives.
      final recorded = ref.read(userDataProvider).appliedPatches[t.metaKey] ?? {};
      for (final entry in recorded.entries) {
        final name     = entry.key;
        final wasActive = entry.value;

        if (synced.containsKey(name)) {
          // It's in .patches/ (inactive). Fix state if userdata thought it was active.
          if (wasActive) fixed++;
          // synced already has it as false — no change needed.
        } else {
          // Not in .patches/ — check game/.
          final inGame = File(p.join(gameDir.path, name)).existsSync() ||
              Directory(p.join(gameDir.path, name)).existsSync();
          if (inGame) {
            synced[name] = true;
            if (!wasActive) fixed++; // userdata said inactive but it's in game/
          } else {
            // Not found anywhere — ghost entry, drop it.
            removed++;
          }
        }
      }

      ref.read(userDataProvider.notifier).syncPatchStates(t.metaKey, synced);
    }

    if (removed == 0 && fixed == 0) return 'All patches verified — no issues found.';
    final parts = <String>[];
    if (removed > 0) parts.add('$removed ghost${removed == 1 ? '' : 's'} removed');
    if (fixed > 0)   parts.add('$fixed state${fixed == 1 ? '' : 's'} corrected');
    return parts.join(' · ');
  }

  Future<String?> _togglePatch(
    GameVersion v,
    String metaKey,
    String patchName,
    bool activate,
    WidgetRef ref,
  ) async {
    // .patches/ is at ROOT level (sibling of game/) — invisible to RenPy.
    // game/     is where RenPy loads patches from.
    final rootDir    = v.folderPath.path;
    final patchesDir = p.join(rootDir, '.patches');
    final activePath   = p.join(rootDir, 'game', patchName);   // inside game/ → RenPy sees it
    final inactivePath = p.join(patchesDir, patchName);         // outside game/ → dormant

    try {
      Directory(patchesDir).createSync(recursive: true);
      if (activate) {
        // Dormant → active: move from root/.patches/ into root/game/
        await _movePatch(src: inactivePath, dest: activePath);
      } else {
        // Active → dormant: move from root/game/ into root/.patches/
        await _movePatch(src: activePath, dest: inactivePath);
      }
      ref.read(userDataProvider.notifier).setPatchState(metaKey, patchName, activate);
      return null;
    } catch (e) {
      return 'Failed to toggle patch "$patchName": $e';
    }
  }

  /// Moves a patch entry (file or directory) from [src] to [dest].
  /// Throws if the source doesn't exist — callers should surface this error.
  Future<void> _movePatch({required String src, required String dest}) async {
    final srcFile = File(src);
    final srcDir  = Directory(src);
    if (srcFile.existsSync()) {
      await srcFile.rename(dest);
    } else if (srcDir.existsSync()) {
      await srcDir.rename(dest);
    } else {
      throw 'Patch not found at expected path:\n$src\n\nIt may have been moved or deleted outside the app.';
    }
  }
}

// ── Scan bar ──────────────────────────────────────────────────────────────────

class _ScanBar extends StatefulWidget {
  final List<({GameVersion version, String metaKey})> versions;
  final Future<String> Function(
      List<({GameVersion version, String metaKey})>) onScan;

  const _ScanBar({required this.versions, required this.onScan});

  @override
  State<_ScanBar> createState() => _ScanBarState();
}

class _ScanBarState extends State<_ScanBar> {
  bool    _scanning = false;
  String? _result;
  bool    _isError  = false;

  Future<void> _run() async {
    setState(() { _scanning = true; _result = null; _isError = false; });
    try {
      final msg = await widget.onScan(widget.versions);
      if (mounted) setState(() { _scanning = false; _result = msg; _isError = false; });
    } catch (e) {
      if (mounted) {
        setState(() { _scanning = false; _result = 'Scan error: $e'; _isError = true; });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.radar_outlined, size: 13, color: AppColors.textMuted),
          const SizedBox(width: 6),
          if (_result != null)
            Expanded(
              child: Text(
                _result!,
                style: AppText.ui(
                  fontSize: 11,
                  color: _isError ? AppColors.danger : AppColors.textMuted,
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                'Reconcile on-disk state with app database',
                style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          const SizedBox(width: 12),
          TapTarget(
            onTap: _scanning ? null : _run,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.bgCard,
                borderRadius: AppRadius.borderSm,
                border: Border.all(color: AppColors.border),
              ),
              child: _scanning
                  ? SizedBox(
                      width: 10, height: 10,
                      child: CircularProgressIndicator(
                          strokeWidth: 1.5, color: AppColors.accent),
                    )
                  : Text(
                      'Scan',
                      style: AppText.ui(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Patch row ─────────────────────────────────────────────────────────────────

class _PatchRow extends StatelessWidget {
  final String patchName;
  final bool isActive;
  final ValueChanged<bool> onToggle;

  const _PatchRow({
    required this.patchName,
    required this.isActive,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isActive
            ? AppColors.accent.withValues(alpha: 0.04)
            : AppColors.bgCard,
        border: Border.all(
          color: isActive ? AppColors.accentDim : AppColors.border,
        ),
        borderRadius: AppRadius.borderSm,
      ),
      child: Row(
        children: [
          Icon(
            isActive ? Icons.extension : Icons.extension_off_outlined,
            size: 14,
            color: isActive ? AppColors.accent : AppColors.textMuted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              patchName,
              style: AppText.mono(
                fontSize: 11,
                color: isActive ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ),
          _ToggleSwitch(value: isActive, onChanged: onToggle),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// ART PANEL
// ══════════════════════════════════════════════════════════════════════════════

class _ArtPanel extends ConsumerWidget {
  final GameGroup group;
  final UserData userData;
  const _ArtPanel({required this.group, required this.userData});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customArtPath = userData.customArt[group.baseKey];
    final customArtFile = customArtPath != null ? File(customArtPath) : null;
    final hasCustom = customArtFile != null && customArtFile.existsSync();

    // Auto-detected art
    final autoImages = groupCarouselPaths(group, null);
    final autoCover = autoImages.isEmpty ? null : autoImages.first;

    return _PanelScroll(children: [
      const _FieldLabel('Custom cover art'),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Preview
          Container(
            width: 100,
            height: 140,
            decoration: BoxDecoration(
              color: AppColors.bgCard,
              borderRadius: AppRadius.borderMd,
              border: Border.all(color: AppColors.border),
            ),
            clipBehavior: Clip.hardEdge,
            child: hasCustom
                ? Image.file(customArtFile, fit: BoxFit.cover)
                : autoCover != null
                    ? Image.file(autoCover, fit: BoxFit.cover)
                    : Icon(Icons.image_not_supported_outlined,
                        color: AppColors.textMuted, size: 32),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasCustom ? 'Custom art set' : 'Using auto-detected art',
                  style: AppText.ui(
                      fontSize: 12, color: AppColors.textSecondary),
                ),
                if (hasCustom) ...[
                  const SizedBox(height: 4),
                  Text(
                    customArtPath!,
                    style: AppText.mono(
                        fontSize: 11, color: AppColors.textMuted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    _SmBtn(
                      'Browse…',
                      primary: true,
                      onTap: () => _pickArt(context, ref),
                    ),
                    if (hasCustom) ...[
                      const SizedBox(width: 8),
                      _SmBtn(
                        'Clear',
                        onTap: () {
                          ref.read(userDataProvider.notifier)
                              .setCustomArt(group.baseKey, '');
                        },
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Supported: JPG, PNG, WEBP',
                  style: AppText.ui(
                      fontSize: 11, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),

      _sectionGap(),
      const _FieldLabel('Gallery'),
      _GalleryEditor(group: group),

      _sectionGap(),
      const _FieldLabel('Auto-detected images'),
      if (autoImages.isEmpty)
        Text('No images found in game folder.',
            style: AppText.ui(
                fontSize: 11, color: AppColors.textMuted))
      else
        SizedBox(
          height: 80,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: autoImages.length,
            separatorBuilder: (context, index) => const SizedBox(width: 6),
            itemBuilder: (context, i) {
              return ClipRRect(
                borderRadius: AppRadius.borderSm,
                child: Image.file(
                  autoImages[i],
                  width: 120,
                  height: 80,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stack) => Container(
                    width: 120,
                    height: 80,
                    color: AppColors.bgCard,
                  ),
                ),
              );
            },
          ),
        ),
    ]);
  }

  Future<void> _pickArt(BuildContext context, WidgetRef ref) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Select cover art',
      type: FileType.image,
      lockParentWindow: true,
    );
    if (result != null && result.files.single.path != null) {
      ref.read(userDataProvider.notifier)
          .setCustomArt(group.baseKey, result.files.single.path!);
    }
  }
}

/// Reorder the saved images, pick the cover, remove some, or add your own.
class _GalleryEditor extends ConsumerStatefulWidget {
  final GameGroup group;
  const _GalleryEditor({required this.group});

  @override
  ConsumerState<_GalleryEditor> createState() => _GalleryEditorState();
}

class _GalleryEditorState extends ConsumerState<_GalleryEditor> {
  /// Files keep their names when reordered, so decoded images must be dropped.
  Future<void> _changed() async {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    await ref.read(libraryProvider.notifier).scan();
    ref.read(imageEpochProvider.notifier).state++;
    if (mounted) setState(() {});
  }

  Future<void> _add(Directory dir) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Add images',
      type: FileType.image,
      allowMultiple: true,
      lockParentWindow: true,
    );
    final files = result?.paths.whereType<String>().map(File.new).toList() ?? [];
    if (files.isEmpty) return;
    GalleryService.add(dir, files);
    await _changed();
  }

  @override
  Widget build(BuildContext context) {
    final dir = GalleryService.folderFor(widget.group);
    final shots = GalleryService.screenshots(dir);
    final epoch = ref.watch(imageEpochProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (shots.isNotEmpty)
          SizedBox(
            height: 92,
            child: ReorderableListView(
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: true,
              onReorder: (from, to) {
                final order = [...shots];
                final moved = order.removeAt(from);
                order.insert(to > from ? to - 1 : to, moved);
                GalleryService.reorder(dir, order);
                _changed();
              },
              children: [
                for (final f in shots)
                  Padding(
                    key: ValueKey(f.path),
                    padding: const EdgeInsets.only(right: 6),
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: AppRadius.borderSm,
                          child: Image.file(f,
                              key: ValueKey('${f.path}$epoch'),
                              width: 132,
                              height: 80,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stack) =>
                                  Container(width: 132, height: 80, color: AppColors.bgCard)),
                        ),
                        Positioned(
                          top: 3,
                          right: 3,
                          child: Row(
                            children: [
                              _GalleryAction(
                                icon: Icons.star_outline,
                                tooltip: 'Make this the cover',
                                onTap: () {
                                  GalleryService.setCover(dir, f);
                                  _changed();
                                },
                              ),
                              const SizedBox(width: 3),
                              _GalleryAction(
                                icon: Icons.close,
                                tooltip: 'Delete this image',
                                onTap: () {
                                  GalleryService.remove(dir, f);
                                  _changed();
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            _SmBtn('Add Images…', onTap: () => _add(dir)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                shots.isEmpty
                    ? 'With no cover yet, the first image you add becomes the cover.'
                    : 'Drag images to reorder them.',
                style: AppText.ui(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _GalleryAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _GalleryAction({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: TapTarget(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.65),
              borderRadius: AppRadius.borderSm,
            ),
            child: Icon(icon, size: 12, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

// ── Shared tiny widgets ───────────────────────────────────────────────────────

class _SmBtn extends StatefulWidget {
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  const _SmBtn(this.label, {this.onTap, this.primary = false});
  @override
  State<_SmBtn> createState() => _SmBtnState();
}

class _SmBtnState extends State<_SmBtn> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final bg = widget.primary
        ? (_hovered ? AppColors.accentLight : AppColors.accent)
        : (_hovered ? AppColors.bgActive : AppColors.bgHover);
    final fg = widget.primary ? Colors.white : AppColors.textSecondary;
    final border = widget.primary ? AppColors.accentDim : AppColors.borderLight;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: TapTarget(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: AppRadius.borderSm,
            border: Border.all(color: border),
          ),
          child: Text(widget.label,
              style: AppText.ui(
                  fontSize: 12, fontWeight: FontWeight.w500, color: fg)),
        ),
      ),
    );
  }
}

class _ToggleSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const _ToggleSwitch({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return TapTarget(
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 36,
        height: 20,
        decoration: BoxDecoration(
          color: value ? AppColors.accent : AppColors.bgInput,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: value ? AppColors.accentDim : AppColors.borderLight),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 180),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 14, height: 14,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: value ? Colors.white : AppColors.textMuted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}
