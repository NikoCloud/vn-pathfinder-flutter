import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../services/chapters.dart' show splitChapters;
import '../models/game_group.dart';
import '../models/game_status.dart';
import '../models/game_version.dart';
import '../services/game_detect.dart';
import '../models/user_data.dart';
import '../services/library_cache.dart';
import '../services/scanner_service.dart';
import 'notification_provider.dart';
import 'settings_provider.dart';
import '../utils/app_paths.dart';
import '../utils/safe_file.dart';
import '../models/version_stats.dart';

// ── Image Epoch ───────────────────────────────────────────────────────────────

/// Bumped after Fetch Metadata rewrites a game's .vnpf images. Flutter caches
/// decoded images by file path and the new files reuse the old names, so the
/// widgets showing them key on this to rebuild and read the new files.
final imageEpochProvider = StateProvider<int>((ref) => 0);

// ── UserData Provider ─────────────────────────────────────────────────────────

File _userdataFile() {
  return File(appDataPath('userdata.json'));
}

class UserDataNotifier extends StateNotifier<UserData> {
  final Ref _ref;

  /// Loads from disk unless given [initial] data.
  UserDataNotifier(this._ref, {UserData? initial}) : super(initial ?? UserData.empty()) {
    if (initial == null) _load();
  }

  void _load() {
    final f = _userdataFile();
    if (!f.existsSync()) return;
    try {
      final raw = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      state = UserData.fromJson(raw);
    } catch (e) {
      // A file it can't read is kept, and not backed up over the good copies.
      debugPrint(keepUnreadable(f, e));
      return;
    }

    // Perform background backup on startup
    _performBackup();
  }

  Future<void> _performBackup() async {
    try {
      final settings = _ref.read(settingsProvider);
      if (!settings.autoBackup) return;

      final f = _userdataFile();
      if (!f.existsSync()) return;

      final backupDir = Directory(p.join(f.parent.path, 'backups'));
      if (!backupDir.existsSync()) {
        backupDir.createSync(recursive: true);
      }

      // Format: userdata_20231027_153045.json
      final timestamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.\-]'), '');
      final backupFile = File(p.join(backupDir.path, 'userdata_$timestamp.json'));
      
      await f.copy(backupFile.path);

      // Keep only last 5 backups
      final backups = backupDir.listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('userdata_'))
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path)); // Newest first

      if (backups.length > 5) {
        for (final old in backups.sublist(5)) {
          await old.delete();
        }
      }
    } catch (e) {
      debugPrint('Backup failed: $e');
    }
  }

  Future<void>? _saving;
  bool _saveAgain = false;

  /// Writes userdata.json. One write at a time, as settings do: a save asked
  /// for while one runs (a note typed key by key, a status set on many games)
  /// waits and then writes the newest data once, and each write replaces the
  /// file in one step.
  Future<void> save() {
    if (_saving != null) {
      _saveAgain = true;
      return _saving!;
    }
    return _saving = _write().whenComplete(() => _saving = null);
  }

  Future<void> _write() async {
    do {
      _saveAgain = false;
      try {
        await writeAtomic(_userdataFile(), const JsonEncoder.withIndent('  ').convert(state.toJson()));
      } catch (e) {
        debugPrint('Saving your library data failed: $e');
      }
    } while (_saveAgain);
  }

  void update(UserData Function(UserData) updater) {
    state = updater(state);
    save();
  }

  void setNote(String baseKey, String note) =>
      update((ud) => ud.copyWith(notes: {...ud.notes, baseKey: note}));

  void setTags(String baseKey, List<String> tags) =>
      update((ud) => ud.copyWith(tags: {...ud.tags, baseKey: tags}));

  void setCustomArt(String baseKey, String path) =>
      update((ud) => ud.copyWith(customArt: {...ud.customArt, baseKey: path}));

  void setCustomDisplayName(String baseKey, String name) =>
      update((ud) => ud.copyWith(
          customDisplayNames: {...ud.customDisplayNames, baseKey: name}));

  void recordPlaySession(String baseKey, int seconds, {String? versionStr}) {
    update((ud) {
      final playtime = Map<String, int>.from(ud.playtime);
      final playCount = Map<String, int>.from(ud.playCount);
      playtime[baseKey] = (playtime[baseKey] ?? 0) + seconds;
      playCount[baseKey] = (playCount[baseKey] ?? 0) + 1;
      return ud.copyWith(
        playtime: playtime,
        playCount: playCount,
        lastPlayed: {
          ...ud.lastPlayed,
          baseKey: DateTime.now().toIso8601String(),
        },
        lastPlayedVersion: versionStr == null
            ? null
            : {...ud.lastPlayedVersion, baseKey: versionStr},
        sessions: [...ud.sessions, PlaySession(baseKey, DateTime.now(), seconds)],
      );
    });
  }

  /// What [versionStr] of a game holds, as last counted (#44).
  VersionStats? statsFor(String baseKey, String versionStr) => state.versionStats[baseKey]?[versionStr];

  void recordVersionStats(String baseKey, String versionStr, VersionStats stats) => update((ud) => ud.copyWith(
        versionStats: {
          ...ud.versionStats,
          baseKey: {...?ud.versionStats[baseKey], versionStr: stats},
        },
      ));

  /// Saves carried from [versionStr]'s folder into a newer one would make the
  /// newer version look played (#52). Unless a version was already launched
  /// from the app, the one the saves came from counts as the last played.
  void savesCarriedFrom(String baseKey, String versionStr) {
    if (versionStr.isEmpty || state.lastPlayedVersion.containsKey(baseKey)) return;
    update((ud) => ud.copyWith(lastPlayedVersion: {...ud.lastPlayedVersion, baseKey: versionStr}));
  }

  void setWatching(String titleKey, bool watching) => update((ud) => ud.copyWith(
        watching: watching ? {...ud.watching, titleKey} : ud.watching.difference({titleKey}),
      ));

  void setMuted(String titleKey, bool muted) => update((ud) => ud.copyWith(
        muted: muted ? {...ud.muted, titleKey} : ud.muted.difference({titleKey}),
      ));

  void setFavorite(String baseKey, bool on) => update((ud) => ud.copyWith(
        favorites: on ? {...ud.favorites, baseKey} : ud.favorites.difference({baseKey}),
      ));

  /// Whether [baseKey] is in [list]: Favorites ([kFavoritesList]) or a view.
  bool inList(String list, String baseKey) => list == kFavoritesList
      ? state.favorites.contains(baseKey)
      : (state.viewGames[list] ?? const []).contains(baseKey);

  /// Adds games to Favorites or a view; games already in it stay where they are.
  void addToList(String list, Iterable<String> baseKeys) {
    if (list == kFavoritesList) {
      update((ud) => ud.copyWith(favorites: {...ud.favorites, ...baseKeys}));
      return;
    }
    update((ud) {
      final games = [...?ud.viewGames[list]];
      for (final k in baseKeys) {
        if (!games.contains(k)) games.add(k);
      }
      return ud.copyWith(viewGames: {...ud.viewGames, list: games});
    });
  }

  void removeFromList(String list, String baseKey) {
    if (list == kFavoritesList) {
      setFavorite(baseKey, false);
      return;
    }
    update((ud) => ud.copyWith(viewGames: {
          ...ud.viewGames,
          list: [...?ud.viewGames[list]]..remove(baseKey),
        }));
  }

  /// Forgets a deleted view's games.
  void forgetView(String name) => update((ud) => ud.copyWith(viewGames: {...ud.viewGames}..remove(name)));

  void setPatchState(String metaKey, String patchName, bool active) {
    update((ud) {
      final patches = Map<String, Map<String, bool>>.from(ud.appliedPatches);
      patches[metaKey] = Map<String, bool>.from(patches[metaKey] ?? {});
      patches[metaKey]![patchName] = active;
      return ud.copyWith(appliedPatches: patches);
    });
  }

  /// Atomically replace the entire patch map for [metaKey] with [states].
  /// Used by the patch scanner to purge ghosts and correct state drift in one write.
  void syncPatchStates(String metaKey, Map<String, bool> states) {
    update((ud) {
      final patches = Map<String, Map<String, bool>>.from(ud.appliedPatches);
      if (states.isEmpty) {
        patches.remove(metaKey);
      } else {
        patches[metaKey] = Map<String, bool>.from(states);
      }
      return ud.copyWith(appliedPatches: patches);
    });
  }

  void setHidden(String baseKey, bool hidden) {
    final newHidden = {...state.hidden};
    if (hidden) {
      newHidden.add(baseKey);
    } else {
      newHidden.remove(baseKey);
    }
    state = state.copyWith(hidden: newHidden);
    save();

    if (hidden) {
      _ref.read(notificationProvider.notifier).info('Game hidden from library');
    } else {
      _ref.read(notificationProvider.notifier).success('Game restored to library');
    }
  }

  /// Remembers [tag] as a preset offered when adding tags.
  void addCustomPreset(String tag) {
    if (state.customPresets.contains(tag)) return;
    update((ud) => ud.copyWith(customPresets: [...ud.customPresets, tag]));
  }

  /// You already have the release a site calls [version] (see
  /// UserData.ownedReleases): no more reminders until a newer one is out.
  void markReleaseOwned(GameGroup g, String version) => update((ud) => ud.copyWith(ownedReleases: {
        ...ud.ownedReleases,
        g.baseKey: {...?ud.ownedReleases[g.baseKey], version: g.latestVersion?.versionStr ?? ''},
      }));

  /// Undoes [markReleaseOwned], and forgets what the newest version was
  /// downloaded as, so [g]'s own version alone decides again.
  void forgetReleaseNames(GameGroup g) => update((ud) => ud.copyWith(
        ownedReleases: {...ud.ownedReleases}..remove(g.baseKey),
        downloadedAs: {...ud.downloadedAs}..remove(g.latestVersion?.folderName),
      ));

  /// [thread] ("site:threadId") is another game, not [baseKey]: it's no
  /// longer offered as an update. [rejected] false takes that back.
  void setThreadRejected(String baseKey, String thread, bool rejected) => update((ud) => ud.copyWith(rejectedThreads: {
        ...ud.rejectedThreads,
        baseKey: rejected
            ? {...?ud.rejectedThreads[baseKey], thread}
            : {...?ud.rejectedThreads[baseKey]}.difference({thread}),
      }));

  /// Remembers that the game in [folderName] was downloaded as [version].
  /// Without one, what an earlier game in that folder was is forgotten.
  void setDownloadedAs(String folderName, String version) {
    if (version.isEmpty && !state.downloadedAs.containsKey(folderName)) return;
    update((ud) => ud.copyWith(
          downloadedAs: version.isEmpty
              ? ({...ud.downloadedAs}..remove(folderName))
              : {...ud.downloadedAs, folderName: version},
        ));
  }

  /// Stops suggesting that games [a] and [b] are duplicates.
  void markNotDuplicate(String a, String b) => update((ud) =>
      ud.copyWith(notDuplicates: {...ud.notDuplicates, UserData.pairKey(a, b)}));

  /// Makes game [source] part of game [target]. No files move.
  void mergeGames(String source, String target) {
    update((ud) => ud.withGameMerged(source, target));
    _ref.read(libraryProvider.notifier).scan();
  }

  /// Splits game [key] into one game per chapter (#28), or joins it back.
  /// The caller scans the library again.
  void setChapterGame(String key, bool split) {
    update((ud) => ud.copyWith(chapterGames: split ? {...ud.chapterGames, key} : ({...ud.chapterGames}..remove(key))));
  }

  /// Puts games [keys] in one series, or takes [keys] out of theirs.
  void linkSeries(Iterable<String> keys, String? series) {
    update((ud) {
      final links = {...ud.seriesLinks};
      for (final k in keys) {
        series == null ? links.remove(k) : links[k] = series;
      }
      return ud.copyWith(seriesLinks: links);
    });
  }

  /// Undoes a merge: [source]'s folders are their own game again. Play
  /// history stays with the game it was merged into.
  void unmergeGame(String source) {
    update((ud) => ud.copyWith(gameMerges: {...ud.gameMerges}..remove(source)));
    _ref.read(libraryProvider.notifier).scan();
    _ref.read(notificationProvider.notifier).success('Game separated');
  }

  /// Sets a game's status by GameStatus id; '' clears it so the status is
  /// detected again ("Auto").
  void setStatus(String baseKey, String status) {
    final statuses = Map<String, String>.from(state.status);
    if (status.isEmpty) {
      statuses.remove(baseKey);
    } else {
      statuses[baseKey] = status;
    }
    state = state.copyWith(status: statuses);
    save();

    final label = GameStatus.fromId(status)?.label ?? 'Auto';
    _ref.read(notificationProvider.notifier).success('Status set to $label');
  }
}

final userDataProvider =
    StateNotifierProvider<UserDataNotifier, UserData>(
  (ref) => UserDataNotifier(ref),
);

// ── Library State ─────────────────────────────────────────────────────────────

class LibraryState {
  final List<GameGroup> groups;
  final bool loading;
  final String? error;
  final String? selectedBaseKey;

  /// The running scan's progress, for the loading screen. Null when idle.
  final ScanProgress? progress;

  const LibraryState({
    this.groups = const [],
    this.loading = false,
    this.error,
    this.selectedBaseKey,
    this.progress,
  });

  LibraryState copyWith({
    List<GameGroup>? groups,
    bool? loading,
    String? error,
    String? selectedBaseKey,
    bool clearSelection = false,
    ScanProgress? progress,
    bool clearProgress = false,
  }) => LibraryState(
    groups: groups ?? this.groups,
    loading: loading ?? this.loading,
    error: error,
    selectedBaseKey: clearSelection ? null : (selectedBaseKey ?? this.selectedBaseKey),
    progress: clearProgress ? null : (progress ?? this.progress),
  );

  GameGroup? get selectedGroup => selectedBaseKey == null
      ? null
      : groups.cast<GameGroup?>().firstWhere(
            (g) => g?.baseKey == selectedBaseKey,
            orElse: () => null);
}

/// Made outside the notifier so it carries only the path and engine: a
/// closure made in a method also carries the notifier, which can't be sent to
/// another isolate.
GameVersion? Function() _rereadJob(String path, GameEngine? engine) =>
    () => scanGameVersion(Directory(path), engine: engine);

class LibraryNotifier extends StateNotifier<LibraryState> {
  final Ref _ref;

  LibraryNotifier(this._ref) : super(const LibraryState());

  /// The real list, set aside while the tour shows sample games.
  LibraryState? _real;

  /// Shows [groups] in place of the library until [endSample]. Nothing is
  /// written; a scan meanwhile updates the real library set aside.
  void showSample(List<GameGroup> groups) {
    _real ??= state;
    state = LibraryState(groups: groups);
  }

  void endSample() {
    final real = _real;
    if (real == null) return;
    _real = null;
    state = real;
  }

  /// The library cache: loaded once, replaced after every full scan.
  Map<String, dynamic>? _cache;
  bool _quickDone = false;

  /// The scan in progress, if any. Only one runs at a time: adding folders
  /// quickly used to start overlapping scans, and whichever finished last won,
  /// even when it didn't include the newest folder.
  Future<void>? _running;
  bool _rescan = false;

  Future<void> scan() async {
    final running = _running;
    if (running != null) {
      // Picked up by the loop below once the current pass ends.
      _rescan = true;
      return running;
    }
    final run = _scanLoop();
    _running = run;
    try {
      await run;
    } finally {
      _running = null;
    }
  }

  /// Scans again while requests keep arriving mid-scan, so everyone waiting
  /// on [scan] gets a list that includes their change.
  Future<void> _scanLoop() async {
    do {
      _rescan = false;
      await _scanOnce();
    } while (_rescan);
  }

  /// Changes the real library: the one on screen, or the one set aside while
  /// the tour shows sample games. Scans run during the tour (#27) and land
  /// in the real list, which appears when the tour ends.
  void _update(LibraryState Function(LibraryState) change) {
    final real = _real;
    if (real != null) {
      _real = change(real);
    } else {
      state = change(state);
    }
  }

  Future<void> _scanOnce() async {
    final dirs = _ref.read(libraryDirsProvider);
    if (dirs.isEmpty) {
      _update((s) => s.copyWith(error: 'No library directory set. Open Settings to configure.'));
      return;
    }
    _update((s) => s.copyWith(loading: true, error: null));
    try {
      final ud = _ref.read(userDataProvider);
      final libraryDirs = [for (final d in dirs) Directory(d)];
      final cache = _cache ??= LibraryCache.load();

      // The first scan of a session with a cache: show the games it knows
      // first (saves reread where they changed), then search for the rest.
      // `loading` stays on, so update checks wait for the full search.
      if (!_quickDone && cache.isNotEmpty) {
        _quickDone = true;
        try {
          final quick = await ScannerService.scanCached(libraryDirs, cache,
              merges: ud.gameMerges, noSubfolders: _ref.read(settingsProvider).noSubfolderDirs.toSet());
          ScannerService.autoDetectPatches(quick.groups, ud);
          if (quick.groups.isNotEmpty) _update((s) => s.copyWith(groups: splitChapters(quick.groups, ud.chapterGames)));
        } catch (e) {
          // Never let the cache stop a start: the full search below still runs.
          debugPrint('Quick start from the cache failed: $e');
        }
      }
      _quickDone = true;

      var lastShown = DateTime(0);
      final result = await ScannerService.scanLibrary(libraryDirs,
          merges: ud.gameMerges,
          noSubfolders: _ref.read(settingsProvider).noSubfolderDirs.toSet(),
          cache: cache, onProgress: (prog) {
        // About ten updates a second is plenty for a progress bar.
        final now = DateTime.now();
        if (now.difference(lastShown).inMilliseconds < 100) return;
        lastShown = now;
        _update((s) => s.copyWith(progress: prog));
        _ref.read(scanProgressProvider.notifier).state = prog;
      });
      _cache = result.cache;
      LibraryCache.save(result.cache);
      final groups = splitChapters(result.groups, ud.chapterGames);
      ScannerService.autoDetectPatches(groups, ud);
      _update((s) => s.copyWith(groups: groups, loading: false, clearProgress: true));
      _ref.read(scanProgressProvider.notifier).state = null;
      _ref.read(realGameCountProvider.notifier).state = groups.where((g) => g.versions.isNotEmpty).length;
    } catch (e) {
      _update((s) => s.copyWith(loading: false, error: e.toString(), clearProgress: true));
      _ref.read(scanProgressProvider.notifier).state = null;
    }
  }

  /// Rereads one game folder and puts the result in the list, without
  /// searching the library again. For a change to a single game's own files
  /// (its metadata or cover), where a full scan would make the user wait for
  /// every other game to be read too. Returns false when the folder isn't in
  /// the list, so the caller can fall back to [scan].
  Future<bool> refreshFolder(Directory folder) async {
    bool holds(GameGroup g) => g.versions.any((v) => p.equals(v.folderPath.path, folder.path));
    final current = (_real ?? state).groups.where(holds).firstOrNull;
    final old = current?.versions.where((v) => p.equals(v.folderPath.path, folder.path)).firstOrNull;
    if (old == null) return false;
    // A chapter game's versions are rewritten when it's split: a full scan.
    if (current!.chapter != null) return false;
    final engine = old.engine;
    final path = folder.path;
    final fresh = await Isolate.run(_rereadJob(path, engine));
    if (fresh == null) return false;
    _update((s) {
      final groups = [
        for (final g in s.groups)
          if (!holds(g))
            g
          else
            g.copyWith(
              versions: [
                for (final v in g.versions) p.equals(v.folderPath.path, path) ? fresh : v,
              ]..sort((a, b) => compareVersionStrings(a.versionStr, b.versionStr)),
            ),
      ]..sort((a, b) => a.effectiveTitle.toLowerCase().compareTo(b.effectiveTitle.toLowerCase()));
      return s.copyWith(groups: groups);
    });
    return true;
  }

  void select(String? baseKey) =>
      state = state.copyWith(selectedBaseKey: baseKey);

  void clearSelection() => state = state.copyWith(clearSelection: true);
}

/// The running scan's progress, seen even while the tour shows sample games.
final scanProgressProvider = StateProvider<ScanProgress?>((ref) => null);

/// Games found by the last full scan, for the tour's "your library is ready".
final realGameCountProvider = StateProvider<int?>((ref) => null);

final libraryProvider =
    StateNotifierProvider<LibraryNotifier, LibraryState>(
  (ref) => LibraryNotifier(ref),
);

// Auto-scan on startup and whenever the library dir changes
/// The games alone, so selecting one doesn't recompute what depends on the list.
final libraryGroupsProvider = Provider<List<GameGroup>>((ref) {
  return ref.watch(libraryProvider.select((s) => s.groups));
});

final libraryScanProvider = Provider<void>((ref) {
  // Initial scan if dir is already configured
  final dirs = ref.read(libraryDirsProvider);
  if (dirs.isNotEmpty) {
    Future.microtask(() => ref.read(libraryProvider.notifier).scan());
  }
  // Re-scan whenever a folder is added or removed. Reordering doesn't change
  // what's found, so it doesn't rescan.
  // Turning Search subfolders on or off for a folder changes what's found.
  ref.listen<List<String>>(settingsProvider.select((s) => s.noSubfolderDirs), (prev, next) {
    if (!listEquals(prev, next)) ref.read(libraryProvider.notifier).scan();
  });
  ref.listen<List<String>>(libraryDirsProvider, (prev, next) {
    final before = {...?prev}, after = {...next};
    if (before.length != after.length || !before.containsAll(after)) {
      ref.read(libraryProvider.notifier).scan();
    }
  });
});
