import 'dart:async';
import 'dart:isolate';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/game_group.dart';
import '../models/game_version.dart';
import '../services/game_detect.dart' show GameEngine;
import '../services/library_local_fetch.dart';
import '../utils/app_paths.dart';
import 'library_provider.dart';
import 'notification_provider.dart';

/// A whole-library Local fetch (#48), running or finished.
class LocalFillRun {
  final bool running;
  final bool stopping;
  final int done;
  final int total;

  /// Games skipped because they were fetched online.
  final int skipped;
  final bool replace;
  final List<FillChange> changes;
  final String runDir;
  const LocalFillRun({
    this.running = false,
    this.stopping = false,
    this.done = 0,
    this.total = 0,
    this.skipped = 0,
    this.replace = false,
    this.changes = const [],
    this.runDir = '',
  });

  LocalFillRun copyWith({bool? running, bool? stopping, int? done, int? skipped, List<FillChange>? changes}) => LocalFillRun(
    running: running ?? this.running,
    stopping: stopping ?? this.stopping,
    done: done ?? this.done,
    total: total,
    skipped: skipped ?? this.skipped,
    replace: replace,
    changes: changes ?? this.changes,
    runDir: runDir,
  );
}

/// Where runs keep their copies.
String get localFillRoot => appDataPath('local_fill');

/// How many games are read at once.
const _atOnce = 3;

class LocalFillNotifier extends StateNotifier<LocalFillRun> {
  final Ref ref;
  LocalFillNotifier(this.ref) : super(const LocalFillRun()) {
    // The last run, so its changes can still be undone after a restart.
    final last = lastRun(localFillRoot);
    if (last != null) state = LocalFillRun(changes: last.$2, runDir: last.$1, done: last.$2.length, total: last.$2.length);
  }

  /// The Ren'Py games a run reads: each game's newest version.
  static List<(GameGroup, GameVersion)> targets(List<GameGroup> groups) => [
    for (final g in groups)
      if (g.latestVersion case final v? when v.engine == GameEngine.renpy) (g, v),
  ];

  Future<void> start({bool replace = false}) async {
    if (state.running) return;
    final todo = targets(ref.read(libraryGroupsProvider));
    final runDir = p.join(localFillRoot, DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-'));
    state = LocalFillRun(running: true, total: todo.length, replace: replace, runDir: runDir);
    final changes = <FillChange>[];
    var next = 0, done = 0, skipped = 0;
    Future<void> worker() async {
      while (next < todo.length && !state.stopping) {
        final i = next++;
        final (g, v) = todo[i];
        final folder = v.folderPath.path, name = g.effectiveTitle, version = v.versionStr;
        final backup = p.join(runDir, '$i');
        try {
          final (online, c) = await Isolate.run(
            () => fetchedOnline(folder) ? (true, null) : (false, fillOne(folder, name: name, folderVersion: version, backupDir: backup, replace: replace)),
          );
          if (online) skipped++;
          if (c != null) changes.add(c);
        } catch (_) {} // a game it can't read is left as it was
        done++;
        if (mounted) state = state.copyWith(done: done, skipped: skipped, changes: List.of(changes));
      }
    }

    await Future.wait([for (var w = 0; w < _atOnce; w++) worker()]);
    if (changes.isNotEmpty) saveRunLog(runDir, changes, replace: replace);
    if (!mounted) return;
    final stopped = state.stopping;
    state = state.copyWith(running: false, stopping: false, changes: changes);
    if (changes.isNotEmpty) await _refresh();
    ref
        .read(notificationProvider.notifier)
        .success(
          '${stopped ? 'Stopped. ' : ''}Filled in ${changes.length} game${changes.length == 1 ? '' : 's'} from their files'
          '${skipped == 0 ? '' : ', skipped $skipped fetched online'}'
          '${changes.isEmpty ? '' : '; Settings → General shows what changed'}',
        );
  }

  void stop() {
    if (state.running) state = state.copyWith(stopping: true);
  }

  Future<void> undo(FillChange c) async {
    final copy = FillChange.fromJson(c.toJson());
    await Isolate.run(() => undoFill(copy));
    c.undone = true;
    saveRunLog(state.runDir, state.changes, replace: state.replace);
    state = state.copyWith(changes: List.of(state.changes));
    await _refresh();
  }

  Future<void> undoAll() async {
    for (final c in state.changes.where((c) => !c.undone).toList()) {
      final copy = FillChange.fromJson(c.toJson());
      try {
        await Isolate.run(() => undoFill(copy));
        c.undone = true;
      } catch (_) {}
    }
    saveRunLog(state.runDir, state.changes, replace: state.replace);
    state = state.copyWith(changes: List.of(state.changes));
    await _refresh();
  }

  Future<void> _refresh() async {
    await ref.read(libraryProvider.notifier).scan();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    ref.read(imageEpochProvider.notifier).state++;
  }
}

final localFillProvider = StateNotifierProvider<LocalFillNotifier, LocalFillRun>((ref) => LocalFillNotifier(ref));
