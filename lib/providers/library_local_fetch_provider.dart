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
import 'play_tracker_provider.dart';

/// A whole-library Local fetch (#48), running, waiting for a game, or
/// finished.
class LocalFillRun {
  final bool running;
  final bool stopping;

  /// Waiting to start until a game is played.
  final bool scheduled;
  final int done;
  final int total;

  /// Games skipped because they were fetched online.
  final int skipped;

  /// Games that took too long to read, left to look up by hand.
  final List<String> timedOut;
  final bool replace;
  final List<FillChange> changes;
  final String runDir;
  const LocalFillRun({
    this.running = false,
    this.stopping = false,
    this.scheduled = false,
    this.done = 0,
    this.total = 0,
    this.skipped = 0,
    this.timedOut = const [],
    this.replace = false,
    this.changes = const [],
    this.runDir = '',
  });

  LocalFillRun copyWith({
    bool? running,
    bool? stopping,
    bool? scheduled,
    int? done,
    int? skipped,
    List<String>? timedOut,
    List<FillChange>? changes,
  }) =>
      LocalFillRun(
        running: running ?? this.running,
        stopping: stopping ?? this.stopping,
        scheduled: scheduled ?? this.scheduled,
        done: done ?? this.done,
        total: total,
        skipped: skipped ?? this.skipped,
        timedOut: timedOut ?? this.timedOut,
        replace: replace,
        changes: changes ?? this.changes,
        runDir: runDir,
      );
}

/// Where runs keep their copies, and the list of games already read.
String get localFillRoot => appDataPath('local_fill');

/// How long one game may take to read before it's left to do by hand.
const localFillTimeLimit = Duration(seconds: 5);

/// How long after a game's window opens a scheduled run starts, so it stays
/// clear of the game's own loading.
const localFillAfterLaunch = Duration(seconds: 60);

class LocalFillNotifier extends StateNotifier<LocalFillRun> {
  final Ref ref;
  Timer? _wait;
  LocalFillNotifier(this.ref) : super(const LocalFillRun()) {
    // The last run, so its changes can still be undone after a restart.
    final last = lastRun(localFillRoot);
    if (last != null) state = LocalFillRun(changes: last.$2, runDir: last.$1, done: last.$2.length, total: last.$2.length);
    // A scheduled run starts a minute after the game's window is up, past its
    // loading. Ren'Py games are lighter than the app, so it runs at full pace.
    ref.listen(playTrackerProvider.select((s) => s.phase == GamePhase.running), (was, now) {
      if (now && was != true && state.scheduled) {
        _wait?.cancel();
        _wait = Timer(localFillAfterLaunch, () {
          if (mounted && state.scheduled) start(again: _againWhenScheduled);
        });
      }
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  /// The Ren'Py games a run reads: each game's newest version.
  static List<(GameGroup, GameVersion)> targets(List<GameGroup> groups) => [
    for (final g in groups)
      if (g.latestVersion case final v? when v.engine == GameEngine.renpy) (g, v),
  ];

  /// Of [targets], the ones no run has read yet.
  static List<(GameGroup, GameVersion)> unread(List<GameGroup> groups) {
    final read = loadReadGames(localFillRoot);
    return [for (final t in targets(groups)) if (!read.containsKey(t.$2.folderPath.path)) t];
  }

  /// Waits for the next game played, then runs on the unread games (with
  /// [again], every game).
  void schedule({bool replace = false, bool again = false}) {
    if (state.running) return;
    _replaceWhenScheduled = replace;
    _againWhenScheduled = again;
    state = state.copyWith(scheduled: true);
  }

  void cancelSchedule() {
    _wait?.cancel();
    if (state.scheduled) state = state.copyWith(scheduled: false);
  }

  bool _replaceWhenScheduled = false;
  bool _againWhenScheduled = false;

  /// Reads [only] (games picked in the library), or else every game no run
  /// has read yet, or with [again] every game. [atOnce] games at a time.
  Future<void> start({bool? replace, List<GameGroup>? only, bool again = false, int atOnce = 2}) async {
    if (state.running) return;
    _wait?.cancel();
    final repl = replace ?? _replaceWhenScheduled;
    final groups = ref.read(libraryGroupsProvider);
    final todo = only != null ? targets(only) : (again ? targets(groups) : unread(groups));
    final runDir = p.join(localFillRoot, DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-'));
    state = LocalFillRun(running: true, total: todo.length, replace: repl, runDir: runDir);
    final read = loadReadGames(localFillRoot);
    final changes = <FillChange>[];
    final slow = <String>[];
    var next = 0, done = 0, skipped = 0;
    Future<void> worker() async {
      while (next < todo.length && !state.stopping) {
        final i = next++;
        final (g, v) = todo[i];
        final folder = v.folderPath.path, name = g.effectiveTitle, version = v.versionStr;
        final backup = p.join(runDir, '$i');
        try {
          final (online, c, timedOut) = await Isolate.run(() {
            if (fetchedOnline(folder)) return (true, null, false);
            final r = readAndFill(folder, name: name, folderVersion: version, backupDir: backup, replace: repl, timeLimit: localFillTimeLimit);
            return (false, r.change, r.timedOut);
          });
          if (online) skipped++;
          if (c != null) changes.add(c);
          if (timedOut) slow.add(name);
          read[folder] = timedOut ? 'timed out' : 'read';
        } catch (_) {} // a game it can't read is left as it was
        done++;
        if (mounted) state = state.copyWith(done: done, skipped: skipped, changes: List.of(changes), timedOut: List.of(slow));
      }
    }

    await Future.wait([for (var w = 0; w < atOnce; w++) worker()]);
    saveReadGames(localFillRoot, read);
    if (changes.isNotEmpty) saveRunLog(runDir, changes, replace: repl);
    if (!mounted) return;
    final stopped = state.stopping;
    state = state.copyWith(running: false, stopping: false, changes: changes, timedOut: slow);
    if (changes.isNotEmpty) await _refresh();
    final n = changes.length;
    ref.read(notificationProvider.notifier).success(
          todo.isEmpty
              ? 'No new games to fill in from their files'
              : '${stopped ? 'Stopped. ' : ''}Filled in $n game${n == 1 ? '' : 's'} from their files'
                  '${skipped == 0 ? '' : ', skipped $skipped fetched online'}'
                  '${slow.isEmpty ? '' : ', ${slow.length} took too long (fill those in by hand)'}',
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
