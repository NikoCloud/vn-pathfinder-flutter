import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme.dart';
import '../../models/game_status.dart';
import '../../providers/filter_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/update_provider.dart';
import '../common/kit.dart' show TapTarget, VpField;

class FilterPanel extends ConsumerWidget {
  const FilterPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: const [
        _TagIncludeSection(),
        _TagExcludeSection(),
        _EngineSection(),
        _StatusSection(),
        _UpdatesSection(),
        _MetadataSection(),
      ],
    );
  }
}

// ── Tag Include ───────────────────────────────────────────────────────────────

class _TagIncludeSection extends ConsumerWidget {
  const _TagIncludeSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(filterProvider);
    final notifier = ref.read(filterProvider.notifier);
    final allTags = ref.watch(allTagsProvider);

    return _Section(
      label: 'Tags',
      labelSuffix: ' (MAX 10)',
      trailing: _PillToggleButton(
        label: filter.tagMatchMode == TagMatchMode.any ? 'OR' : 'AND',
        onTap: () => notifier.setTagMatchMode(
          filter.tagMatchMode == TagMatchMode.any
              ? TagMatchMode.all
              : TagMatchMode.any,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TagPicker(
            hint: 'Find a tag',
            options: allTags,
            selected: filter.includeTags,
            onSelect: notifier.addIncludeTag,
            maxReached: filter.includeTags.length >= 10,
          ),
          if (filter.includeTags.isNotEmpty) ...[
            const SizedBox(height: 3),
            _ChipRow(
              tags: filter.includeTags,
              exclude: false,
              onRemove: notifier.removeIncludeTag,
            ),
          ],
        ],
      ),
    );
  }
}

// ── Tag Exclude ───────────────────────────────────────────────────────────────

class _TagExcludeSection extends ConsumerWidget {
  const _TagExcludeSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(filterProvider);
    final notifier = ref.read(filterProvider.notifier);
    final allTags = ref.watch(allTagsProvider);

    return _Section(
      label: 'Exclude tags',
      labelSuffix: ' (MAX 10)',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TagPicker(
            hint: 'Find a tag to exclude',
            options: allTags,
            selected: filter.excludeTags,
            onSelect: notifier.addExcludeTag,
            maxReached: filter.excludeTags.length >= 10,
          ),
          if (filter.excludeTags.isNotEmpty) ...[
            const SizedBox(height: 3),
            _ChipRow(
              tags: filter.excludeTags,
              exclude: true,
              onRemove: notifier.removeExcludeTag,
            ),
          ],
        ],
      ),
    );
  }
}

// ── Engine ────────────────────────────────────────────────────────────────────

class _EngineSection extends ConsumerWidget {
  const _EngineSection();
  static const _engines = [
    ('renpy', "Ren'Py"),
    ('rpgm', 'RPGM'),
    ('unity', 'Unity'),
    ('html', 'HTML'),
    ('unreal', 'Unreal'),
    ('other', 'Others'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(filterProvider);
    final notifier = ref.read(filterProvider.notifier);

    return _Collapsible(
      label: 'Engine',
      children: _engines
          .map((e) => _FilterCheckbox(
                label: e.$2,
                value: filter.engines.contains(e.$1),
                onChanged: (v) => notifier.toggleEngine(e.$1, v),
              ))
          .toList(),
    );
  }
}

// ── Status ────────────────────────────────────────────────────────────────────

class _StatusSection extends ConsumerWidget {
  const _StatusSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(filterProvider);
    final notifier = ref.read(filterProvider.notifier);

    return _Collapsible(
      label: 'Status',
      children: GameStatus.values
          .map((s) => _FilterCheckbox(
                label: s.label,
                value: filter.statuses.contains(s.id),
                onChanged: (v) => notifier.toggleStatus(s.id, v),
              ))
          .toList(),
    );
  }
}

class _UpdatesSection extends ConsumerWidget {
  const _UpdatesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(availableUpdatesProvider).length;
    return _Collapsible(
      label: 'Updates',
      children: [
        _FilterCheckbox(
          label: 'Update available ($count)',
          value: ref.watch(filterProvider).updatesOnly,
          onChanged: (v) => ref.read(filterProvider.notifier).setUpdatesOnly(v),
        ),
      ],
    );
  }
}

class _MetadataSection extends ConsumerWidget {
  const _MetadataSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(unfetchedCountProvider);
    final filter = ref.watch(filterProvider);
    final notifier = ref.read(filterProvider.notifier);
    return _Collapsible(
      label: 'Metadata',
      children: [
        _FilterCheckbox(
          label: 'Unfetched ($count)',
          value: filter.unfetchedOnly,
          onChanged: notifier.setUnfetchedOnly,
        ),
        _FilterCheckbox(
          label: 'Rated 3 or higher',
          value: filter.minRating == 3,
          onChanged: (v) => notifier.setMinRating(v ? 3 : 0),
        ),
        _FilterCheckbox(
          label: 'Rated 4 or higher',
          value: filter.minRating == 4,
          onChanged: (v) => notifier.setMinRating(v ? 4 : 0),
        ),
        _FilterCheckbox(
          label: 'Released in the last year',
          value: filter.releasedWithinDays == 365,
          onChanged: (v) => notifier.setReleasedWithinDays(v ? 365 : 0),
        ),
        _FilterCheckbox(
          label: 'Hidden games (${ref.watch(userDataProvider).hidden.length})',
          value: filter.showHidden,
          onChanged: notifier.setShowHidden,
        ),
      ],
    );
  }
}

// ── Shared sub-widgets ────────────────────────────────────────────────────────

class _Section extends StatelessWidget {
  final String label;
  final String labelSuffix;
  final Widget? trailing;
  final Widget child;

  const _Section({
    required this.label,
    this.labelSuffix = '',
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: label,
                      style: AppText.ui(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: AppColors.textMuted,
                      ),
                    ),
                    if (labelSuffix.isNotEmpty)
                      TextSpan(
                        text: labelSuffix,
                        style: AppText.ui(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 3),
          child,
        ],
      ),
    );
  }
}

class _PillToggleButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _PillToggleButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TapTarget(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: AppColors.bgInput,
          border: Border.all(color: AppColors.border),
          borderRadius: AppRadius.borderXs,
        ),
        child: Text(
          label,
          style: AppText.ui(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            color: AppColors.accent,
          ),
        ),
      ),
    );
  }
}


/// Type to find a tag, then click it or press Enter. The list shows while the
/// box is in use and stays up after a pick, so several can be added in a row.
class _TagPicker extends StatefulWidget {
  final String hint;
  final List<LibraryTag> options;
  final List<String> selected;
  final ValueChanged<String> onSelect;
  final bool maxReached;

  const _TagPicker({
    required this.hint,
    required this.options,
    required this.selected,
    required this.onSelect,
    required this.maxReached,
  });

  @override
  State<_TagPicker> createState() => _TagPickerState();
}

class _TagPickerState extends State<_TagPicker> {
  static const _rowHeight = 28.0, _maxRows = 8;

  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  /// The row Enter picks.
  int _at = 0;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() => _at = 0);

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<LibraryTag> get _found => findLibraryTags(widget.options, _text.text, widget.selected);

  void _pick(LibraryTag tag) {
    widget.onSelect(tag.label);
    _text.clear();
    setState(() => _at = 0);
    _focus.requestFocus();
  }

  void _move(int step) {
    final count = _found.length;
    if (count == 0) return;
    setState(() => _at = (_at + step).clamp(0, count - 1));
    if (!_scroll.hasClients) return;
    // Only as far as it takes to keep the row in sight.
    final top = _at * _rowHeight, bottom = top + _rowHeight, view = _scroll.position.viewportDimension;
    if (top < _scroll.offset) _scroll.jumpTo(top);
    if (bottom > _scroll.offset + view) _scroll.jumpTo(bottom - view);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _move(1);
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _move(-1);
    } else if (event.logicalKey == LogicalKeyboardKey.escape) {
      _text.clear();
      _focus.unfocus();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.maxReached) {
      return Text('Ten tags picked. Remove one to add another.', style: AppText.meta(color: AppColors.textMuted));
    }
    final found = _found;
    final at = found.isEmpty ? 0 : _at.clamp(0, found.length - 1);
    // Clicks on the list count as inside the box, so it keeps its focus.
    return TextFieldTapRegion(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onKey,
            child: VpField(
              hint: widget.hint,
              icon: Icons.search,
              controller: _text,
              focusNode: _focus,
              onChanged: (_) {
                if (_scroll.hasClients) _scroll.jumpTo(0);
                setState(() => _at = 0);
              },
              onSubmitted: (_) {
                // Read again: a key pressed just before may not be drawn yet.
                final now = _found;
                if (now.isNotEmpty && _text.text.trim().isNotEmpty) _pick(now[_at.clamp(0, now.length - 1)]);
              },
            ),
          ),
          if (_focus.hasFocus)
            Container(
              margin: const EdgeInsets.only(top: 4),
              constraints: const BoxConstraints(maxHeight: _rowHeight * _maxRows + 2),
              decoration: BoxDecoration(
                color: AppColors.bgCard,
                border: Border.all(color: AppColors.borderLight),
                borderRadius: AppRadius.borderSm,
              ),
              child: found.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        _text.text.trim().isEmpty ? 'No tags yet' : 'No tag has "${_text.text.trim()}" in it',
                        style: AppText.meta(color: AppColors.textMuted),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemExtent: _rowHeight,
                      itemCount: found.length,
                      itemBuilder: (_, i) => _TagOption(tag: found[i], current: i == at, onTap: () => _pick(found[i])),
                    ),
            ),
        ],
      ),
    );
  }
}

class _TagOption extends StatefulWidget {
  final LibraryTag tag;

  /// The row Enter picks.
  final bool current;
  final VoidCallback onTap;

  const _TagOption({required this.tag, required this.current, required this.onTap});

  @override
  State<_TagOption> createState() => _TagOptionState();
}

class _TagOptionState extends State<_TagOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: TapTarget(
        onTap: widget.onTap,
        child: Container(
          color: _hovered || widget.current ? AppColors.bgHover : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.tag.label,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.ui(fontSize: 12, color: AppColors.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              Text('${widget.tag.count}', style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChipRow extends StatelessWidget {
  final List<String> tags;
  final bool exclude;
  final ValueChanged<String> onRemove;

  const _ChipRow({
    required this.tags,
    required this.exclude,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 3,
      runSpacing: 3,
      children: tags
          .map((t) => _FilterChip(
                tag: t,
                exclude: exclude,
                onRemove: () => onRemove(t),
              ))
          .toList(),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String tag;
  final bool exclude;
  final VoidCallback onRemove;

  const _FilterChip({
    required this.tag,
    required this.exclude,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final bg = exclude
        ? AppColors.danger.withValues(alpha: 0.12)
        : AppColors.accent.withValues(alpha: 0.15);
    final fg = exclude ? AppColors.danger : AppColors.accentLight;
    final border = exclude
        ? AppColors.danger.withValues(alpha: 0.25)
        : AppColors.accent.withValues(alpha: 0.25);

    return Container(
      padding: const EdgeInsets.fromLTRB(7, 1, 4, 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tag,
              style: AppText.ui(
                  fontSize: 11, fontWeight: FontWeight.w500, color: fg)),
          const SizedBox(width: 3),
          TapTarget(
            onTap: onRemove,
            child: Icon(Icons.close, size: 10, color: fg.withValues(alpha: 0.7)),
          ),
        ],
      ),
    );
  }
}

class _Collapsible extends StatefulWidget {
  final String label;
  final List<Widget> children;

  const _Collapsible({required this.label, required this.children});

  @override
  State<_Collapsible> createState() => _CollapsibleState();
}

class _CollapsibleState extends State<_Collapsible> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TapTarget(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Container(
              color: Colors.transparent,
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: _expanded ? 0 : -0.25,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.expand_more,
                        size: 12, color: AppColors.textMuted),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    widget.label,
                    style: AppText.ui(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: 4.5,
                mainAxisSpacing: 0,
                crossAxisSpacing: 0,
                children: widget.children,
              ),
            ),
        ],
      ),
    );
  }
}

class _FilterCheckbox extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _FilterCheckbox({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return TapTarget(
      onTap: () => onChanged(!value),
      child: Container(
        color: Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                activeColor: AppColors.accent,
                side: BorderSide(color: AppColors.textMuted, width: 1.5),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: AppText.ui(
                    fontSize: 11, color: AppColors.textSecondary),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SortButton extends StatefulWidget {
  final String tooltip;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _SortButton({
    required this.tooltip,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  State<_SortButton> createState() => _SortButtonState();
}

class _SortButtonState extends State<_SortButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.active || _hovered
        ? AppColors.accent
        : AppColors.textMuted;

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: TapTarget(
          onTap: widget.onTap,
          child: Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            child: Text(
              widget.label,
              style: TextStyle(fontSize: 11, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
