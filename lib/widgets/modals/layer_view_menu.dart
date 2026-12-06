import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/layer_view_provider.dart';
import '../../services/game_layers.dart';
import '../../theme.dart';

/// What each layer is called in the View menu.
const layerLabels = {
  layerManual: 'Manual edits',
  layerOnline: 'Online data',
  layerLocal: 'Game files',
};

OverlayEntry? _open;
Completer<String?>? _result;
DateTime _closedAt = DateTime(0);

void _close([String? value]) {
  _open?.remove();
  _open = null;
  _result?.complete(value);
  _result = null;
  _closedAt = DateTime.now();
}

/// The Library's More menu, under the button at [anchor]: the View (which
/// layers of game data show, dragged into the order that wins), then
/// [actions]. Returns the action picked, or null.
///
/// It doesn't block the library: the cards behind it still scroll, so a
/// change of View can be looked over with the menu open. A click anywhere
/// else, or Escape, closes it.
Future<String?> showLibraryMoreMenu(BuildContext anchor, {List<(String, String, IconData)> actions = const []}) {
  // The click that closed it on its own button doesn't open it again.
  if (_open != null || DateTime.now().difference(_closedAt) < const Duration(milliseconds: 300)) {
    _close();
    return Future.value(null);
  }
  final box = anchor.findRenderObject() as RenderBox;
  final overlay = Overlay.of(anchor);
  final origin = (overlay.context.findRenderObject() as RenderBox).globalToLocal(box.localToGlobal(Offset(box.size.width, box.size.height + 4)));
  _result = Completer<String?>();
  _open = OverlayEntry(
    builder: (context) {
      final width = (overlay.context.findRenderObject() as RenderBox).size.width;
      return Positioned(
        top: origin.dy,
        right: width - origin.dx,
        child: TapRegion(
          onTapOutside: (_) => _close(),
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
            child: Focus(autofocus: true, child: _MorePanel(actions: actions)),
          ),
        ),
      );
    },
  );
  overlay.insert(_open!);
  return _result!.future;
}

class _MorePanel extends ConsumerWidget {
  final List<(String, String, IconData)> actions;
  const _MorePanel({required this.actions});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(layerViewProvider);
    final notifier = ref.read(layerViewProvider.notifier);
    final view = s.view;
    return Material(
      color: AppColors.bgSecondary,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.borderLg, side: BorderSide(color: AppColors.border)),
      child: SizedBox(
        width: 290,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: Text('View', style: AppText.ui(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary))),
                if (s.busy)
                  SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.textMuted)),
              ]),
              const SizedBox(height: 2),
              Text('What games show, top wins. Drag to reorder.', style: AppText.ui(fontSize: 11, color: AppColors.textMuted)),
              const SizedBox(height: 4),
              ReorderableListView(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                physics: const NeverScrollableScrollPhysics(),
                onReorder: (from, to) {
                  final order = List.of(view.order);
                  final l = order.removeAt(from);
                  order.insert(to > from ? to - 1 : to, l);
                  notifier.reorder(order);
                },
                children: [
                  for (final (i, l) in view.order.indexed)
                    _LayerRow(
                      key: ValueKey(l),
                      index: i,
                      label: layerLabels[l] ?? l,
                      on: !view.off.contains(l),
                      onChanged: (on) => notifier.toggle(l, on),
                    ),
                ],
              ),
              // Always under everything: what the app reads from the folder.
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 0, 4),
                child: Row(children: [
                  Icon(Icons.lock_outline, size: 14, color: AppColors.textMuted),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Folder name and version', style: AppText.ui(fontSize: 12, color: AppColors.textMuted))),
                ]),
              ),
              if (!view.isNormal)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: notifier.reset,
                    icon: const Icon(Icons.restart_alt, size: 15),
                    label: const Text('Back to normal'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.accent,
                      textStyle: AppText.ui(fontSize: 12),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              if (actions.isNotEmpty) ...[
                Divider(height: 12, color: AppColors.border),
                for (final (value, label, icon) in actions)
                  InkWell(
                    borderRadius: AppRadius.borderMd,
                    onTap: () => _close(value),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                      child: Row(children: [
                        Icon(icon, size: 15, color: AppColors.textSecondary),
                        const SizedBox(width: 9),
                        Text(label, style: AppText.body(color: AppColors.textPrimary)),
                      ]),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LayerRow extends StatelessWidget {
  final int index;
  final String label;
  final bool on;
  final ValueChanged<bool> onChanged;
  const _LayerRow({super.key, required this.index, required this.label, required this.on, required this.onChanged});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: Row(children: [
          ReorderableDragStartListener(
            index: index,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.drag_indicator, size: 16, color: AppColors.textMuted),
              ),
            ),
          ),
          Checkbox(value: on, onChanged: (b) => onChanged(b ?? false), visualDensity: VisualDensity.compact),
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(!on),
              child: Text(label, style: AppText.ui(fontSize: 12, color: on ? AppColors.textPrimary : AppColors.textMuted)),
            ),
          ),
        ]),
      );
}

/// In the Library's toolbar while the View isn't the normal one, so a
/// changed view is never forgotten. Opens the More menu.
class LayerViewChip extends ConsumerWidget {
  final VoidCallback onTap;
  const LayerViewChip({super.key, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(layerViewProvider);
    if (s.view.isNormal && !s.busy) return const SizedBox.shrink();
    final v = s.view;
    final what = v.off.length == allLayers.length
        ? 'folder names only'
        : v.off.isNotEmpty
            ? '${[for (final l in v.off) layerLabels[l]].join(', ')} hidden'
            : '${layerLabels[v.order.first]} first';
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Tooltip(
        message: 'The library is showing a changed View. Open ⋯ to change it back.',
        child: InkWell(
          borderRadius: AppRadius.borderMd,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.12),
              border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
              borderRadius: AppRadius.borderMd,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              s.busy
                  ? SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.warning))
                  : Icon(Icons.layers_outlined, size: 13, color: AppColors.warning),
              const SizedBox(width: 6),
              Text('View: $what', style: AppText.ui(fontSize: 11, color: AppColors.warning)),
            ]),
          ),
        ),
      ),
    );
  }
}
