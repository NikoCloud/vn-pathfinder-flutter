import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/game_layers.dart';
import '../utils/app_paths.dart';
import 'library_provider.dart';

/// The Library's View: which layers of game data show, in what order (see
/// game_layers.dart). Kept in its own file beside the settings.
class LayerViewState {
  final LayerView view;

  /// Rebuilding what every game shows after a change.
  final bool busy;
  const LayerViewState(this.view, {this.busy = false});
}

String get _file => appDataPath('layer_view.json');

/// Reads the saved View into [LayerView.current]. Called at startup, before
/// anything saves a game's data.
LayerView loadLayerView() {
  try {
    LayerView.current = LayerView.fromJson(jsonDecode(File(_file).readAsStringSync()));
  } catch (_) {
    LayerView.current = LayerView.normal;
  }
  return LayerView.current;
}

// Made at the top level so the isolate gets only these values (see
// library_local_fetch_provider.dart).
int Function() _showJob(List<String> folders, LayerView view) => () => showAll(folders, view);

class LayerViewNotifier extends StateNotifier<LayerViewState> {
  final Ref ref;
  LayerViewNotifier(this.ref) : super(LayerViewState(loadLayerView()));

  LayerView? _queued;

  /// Shows the library with [view]: every game's shown data is rebuilt from
  /// its layers, off the UI thread. A change made while one is running is
  /// applied when it ends.
  Future<void> set(LayerView view) async {
    if (view == state.view && !state.busy) return;
    LayerView.current = view;
    try {
      File(_file)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(view.toJson()));
    } catch (_) {}
    if (state.busy) {
      _queued = view;
      state = LayerViewState(view, busy: true);
      return;
    }
    state = LayerViewState(view, busy: true);
    var next = view;
    while (true) {
      final folders = [
        for (final g in ref.read(libraryGroupsProvider))
          for (final v in g.versions) v.folderPath.path,
      ];
      final clock = Stopwatch()..start();
      final shown = await Isolate.run(_showJob(folders, next));
      debugPrint('View: ${next.shown.join(' > ')}${next.off.isEmpty ? '' : ' (off: ${next.off.join(', ')})'}, '
          '$shown games with data rebuilt in ${clock.elapsedMilliseconds} ms');
      final queued = _queued;
      _queued = null;
      if (queued == null || queued == next) break;
      next = queued;
    }
    if (!mounted) return;
    await ref.read(libraryProvider.notifier).scan();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    ref.read(imageEpochProvider.notifier).state++;
    if (mounted) state = LayerViewState(next);
  }

  void toggle(String layer, bool on) {
    final v = state.view;
    set(LayerView(order: v.order, off: on ? (Set.of(v.off)..remove(layer)) : {...v.off, layer}));
  }

  void reorder(List<String> order) => set(LayerView(order: order, off: state.view.off));

  void reset() => set(LayerView.normal);
}

final layerViewProvider = StateNotifierProvider<LayerViewNotifier, LayerViewState>((ref) => LayerViewNotifier(ref));
