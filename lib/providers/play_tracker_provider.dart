import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/game_version.dart';
import '../services/folder_reach.dart';
import '../services/game_process.dart';
import 'library_provider.dart';

// ── State ─────────────────────────────────────────────────────────────────────

/// How a launched game is doing (#57).
enum GamePhase {
  /// Launched; no window from it yet.
  starting,

  /// A window from the game is up.
  running,

  /// Nothing has opened a window after a while: it may have failed quietly.
  noWindow,

  /// It's showing an error: a Windows dialog, Unreal's crash reporter, or a
  /// Ren'Py error report written since launch.
  error,
}

class PlayTrackerState {
  final String? runningBaseKey; // baseKey of the game currently running
  final int elapsedSeconds;
  final GamePhase phase;

  /// For [GamePhase.error]: what went wrong, for the note on the game page.
  final String? problem;

  /// An error report the game wrote (Ren'Py's traceback.txt), to open.
  final String? reportFile;

  const PlayTrackerState({
    this.runningBaseKey,
    this.elapsedSeconds = 0,
    this.phase = GamePhase.starting,
    this.problem,
    this.reportFile,
  });

  bool get isRunning => runningBaseKey != null;

  PlayTrackerState copyWith({int? elapsedSeconds, GamePhase? phase, String? problem, String? reportFile}) => PlayTrackerState(
        runningBaseKey: runningBaseKey,
        elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
        phase: phase ?? this.phase,
        problem: problem ?? this.problem,
        reportFile: reportFile ?? this.reportFile,
      );
}

/// What to tell someone whose game wouldn't start. Windows' own "Access is
/// denied" doesn't say where to look.
String launchFailureMessage(Object error) {
  if (error is ProcessException && error.errorCode == 5) {
    return "Windows wasn't allowed to run this game (access denied). If your library is "
        "on a network share, the server may have saved the game's files without "
        "permission to run them, so check the share's settings. Antivirus can also block "
        'a game it has quarantined.';
  }
  return 'Failed to launch: $error';
}

/// How long a game gets to open a window before the app says it hasn't.
const noWindowAfter = Duration(seconds: 30);

/// Checked twice a second for this long after launch, then every 2 seconds.
const settleTime = Duration(seconds: 20);

/// For this long after launch, a new process running a program from the
/// game's folder counts as the game, however it was started (#72).
const lookInFolderFor = Duration(seconds: 60);

/// The game is over once none of its processes has run for this long.
const goneAfter = Duration(seconds: 4);

/// Ren'Py's error reports, written in the game's folder when it hits an
/// exception, newest first. A report counts only if it's newer than [since].
String? renpyErrorReport(String gameFolder, DateTime since) {
  for (final name in const ['traceback.txt', 'errors.txt']) {
    final f = File(p.join(gameFolder, name));
    try {
      if (f.existsSync() && f.lastModifiedSync().isAfter(since)) return f.path;
    } catch (_) {}
  }
  return null;
}

// ── Notifier ──────────────────────────────────────────────────────────────────

/// Follows a launched game until all of it has closed (#57): the program
/// started and every process it starts, so a launcher that hands over and
/// exits doesn't end the session early, and a game stuck on an error doesn't
/// stay "Running" forever. Play time counts while the game has a window.
class PlayTrackerNotifier extends StateNotifier<PlayTrackerState> {
  final Ref _ref;
  Timer? _poll;
  Set<int> _pids = {};

  /// Every process the game has had, ended ones too (#72).
  final _seen = <int>{};

  /// When each of the game's processes started, to notice a number Windows
  /// gave to another program.
  final _born = <int, DateTime>{};
  DateTime? _emptySince;
  int _ticks = 0;
  DateTime _launchedAt = DateTime.now();
  String _versionStr = '';
  String _folder = '';
  bool _sawWindow = false;
  DateTime? _lastTick;

  PlayTrackerNotifier(this._ref) : super(const PlayTrackerState());

  /// Launch a game. Returns an error string on failure, null on success.
  Future<String?> launch(GameVersion version, String baseKey) async {
    if (state.isRunning) {
      return 'Another game is already running. Stop it first.';
    }
    if (version.exePath == null) {
      return 'No executable found for "${version.effectiveTitle}". '
          'Try setting one manually in Game Properties.';
    }
    // Asked in the background with a time limit: a game on a network share
    // that's off would otherwise freeze the window (#62).
    if (!await FolderReach.exists(version.exePath!.path)) {
      return FolderReach.known(version.exePath!.path) == false
          ? "The game's folder isn't reachable (${FolderReach.rootOf(version.exePath!.path)}). "
              "Connect that drive or turn on the computer it's on."
          : 'Executable not found at:\n${version.exePath!.path}';
    }

    try {
      final args = version.metaLaunchArgs.split(' ').where((s) => s.isNotEmpty).toList();
      // Detached: the game's output isn't read, so it must never wait on a
      // full pipe; and it's followed by its processes, not this handle.
      final proc = await Process.start(
        version.exePath!.path,
        args,
        workingDirectory: version.folderPath.path,
        mode: ProcessStartMode.detached,
      );
      _follow(version, baseKey, {proc.pid}, DateTime.now());
      debugPrint('Game launched: $baseKey');
      return null;
    } catch (e) {
      return launchFailureMessage(e);
    }
  }

  /// Picks up a library game that's already running though this run of the app
  /// didn't start it: one left open when the app closed, or started from
  /// Explorer. Without this the app offers Play on a game that's open, and a
  /// phone can't switch to it. Play time counts from now.
  void adoptRunning() {
    if (!mounted || state.isRunning) return;
    final versions = <String, (GameVersion, String)>{
      for (final g in _ref.read(libraryProvider).groups)
        for (final v in g.versions) v.folderPath.path: (v, g.baseKey),
    };
    if (versions.isEmpty) return;
    final found = runningGameIn(versions.keys);
    if (found == null) return;
    final (version, baseKey) = versions[found.folder]!;
    _follow(version, baseKey, found.pids, found.started);
    debugPrint('Game already running: $baseKey');
    _check();
  }

  void _follow(GameVersion version, String baseKey, Set<int> pids, DateTime startedAt) {
    _poll?.cancel();
    _pids = pids;
    _seen
      ..clear()
      ..addAll(pids);
    _born.clear();
    _emptySince = null;
    _ticks = 0;
    _launchedAt = startedAt;
    _lastTick = null;
    _versionStr = version.versionStr;
    _folder = version.folderPath.path;
    _sawWindow = false;
    state = PlayTrackerState(runningBaseKey: baseKey);
    // Often at first, to see a stub's game before the stub is gone (#72);
    // every 2 seconds once it's settled.
    _poll = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _ticks++;
      if (DateTime.now().difference(_launchedAt) < settleTime || _ticks % 4 == 0) _check();
    });
  }

  void _check() {
    if (!mounted || !state.isRunning) return;
    final now = DateTime.now();
    final early = now.difference(_launchedAt) < lookInFolderFor;
    _pids = gameProcesses(_pids,
        seen: _seen,
        since: _launchedAt,
        born: _born,
        folder: early || _pids.isEmpty || _emptySince != null ? _folder : null);
    _seen.addAll(_pids);
    if (_pids.isEmpty) {
      // A launcher can hand over with a moment between: only over once
      // nothing of the game has run for a few seconds.
      final since = _emptySince ??= now;
      if (now.difference(since) >= goneAfter) _finish();
      return;
    }
    _emptySince = null;
    final shown = windowsOf(_pids);
    if (shown.window) _sawWindow = true;

    // Play time: only while the game is actually up.
    var seconds = state.elapsedSeconds;
    final last = _lastTick;
    if (_sawWindow && !shown.dialog && last != null) seconds += now.difference(last).inSeconds;
    _lastTick = now;

    final report = renpyErrorReport(_folder, _launchedAt);
    if (shown.dialog || shown.crashReporter || report != null) {
      state = state.copyWith(
        elapsedSeconds: seconds,
        phase: GamePhase.error,
        problem: report != null
            ? 'The game hit an error and wrote a report.'
            : shown.crashReporter
                ? 'The game crashed and its crash reporter is open.'
                : 'The game is showing an error message.',
        reportFile: report,
      );
      _dialog = shown.dialogHandle;
    } else if (shown.window) {
      if (state.phase != GamePhase.running) debugPrint('Game window up: ${state.runningBaseKey} after $seconds s');
      state = state.copyWith(elapsedSeconds: seconds, phase: GamePhase.running);
    } else if (!_sawWindow && now.difference(_launchedAt) >= noWindowAfter) {
      state = state.copyWith(elapsedSeconds: seconds, phase: GamePhase.noWindow);
    } else {
      state = state.copyWith(elapsedSeconds: seconds);
    }
  }

  int _dialog = 0;

  /// The game's processes as last seen. Empty when no game is running.
  Set<int> get pids => Set.unmodifiable(_pids);

  /// Brings the game's error dialog to the front, if it has one.
  void showProblem() => bringToFront(_dialog);

  /// Ends the game and everything it started. The session is recorded.
  void stop() {
    if (!state.isRunning) return;
    endProcesses(gameProcesses(_pids, seen: _seen, since: _launchedAt, born: _born, folder: _folder));
    _finish();
  }

  void _finish() {
    _poll?.cancel();
    _poll = null;
    final key = state.runningBaseKey;
    final seconds = state.elapsedSeconds;
    debugPrint('Game closed: $key after $seconds s');
    _pids = {};
    _seen.clear();
    _born.clear();
    _emptySince = null;
    _dialog = 0;
    if (mounted) state = const PlayTrackerState();
    // Only record meaningful sessions (> 10 seconds to avoid accidental clicks)
    if (key != null && seconds > 10) {
      _ref.read(userDataProvider.notifier).recordPlaySession(key, seconds, versionStr: _versionStr);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}

// ── Provider ──────────────────────────────────────────────────────────────────

final playTrackerProvider =
    StateNotifierProvider<PlayTrackerNotifier, PlayTrackerState>(
  (ref) => PlayTrackerNotifier(ref),
);

// Convenience: is a specific game currently running?
final isGameRunningProvider = Provider.family<bool, String>((ref, baseKey) {
  return ref.watch(playTrackerProvider).runningBaseKey == baseKey;
});
