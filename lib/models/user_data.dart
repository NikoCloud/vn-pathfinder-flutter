// UserData — schema v4 (mirrors 1.0 exactly)
// Persisted to %APPDATA%/VN Pathfinder/userdata.json

import 'version_stats.dart';

/// One sitting with a game.
class PlaySession {
  final String baseKey;
  final DateTime at;
  final int seconds;

  const PlaySession(this.baseKey, this.at, this.seconds);

  factory PlaySession.fromJson(Map<String, dynamic> j) => PlaySession(
        j['game'] as String? ?? '',
        DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime(2000),
        j['seconds'] as int? ?? 0,
      );

  Map<String, dynamic> toJson() => {'game': baseKey, 'at': at.toIso8601String(), 'seconds': seconds};
}

/// The list name for Favorites in [UserData] and the Library's filters. A
/// view can't be called this: names are typed, and this has a null in it.
const kFavoritesList = '\u0000favorites';

class UserData {
  // v1
  final Map<String, String> notes;               // base_key → note text
  final Set<String> hidden;                       // base_key → hidden from list
  final Set<String> manualPlayed;                 // folder_name → force-played
  final Set<String> manualUnplayed;               // folder_name → force-unplayed
  final Map<String, String> customDisplayNames;   // base_key → display name

  // v2 — 1.0 keyed these by folder name; 2.0 records sessions per base_key
  final Map<String, int> playtime;               // base_key → seconds
  final Map<String, String> lastPlayed;          // base_key → ISO datetime
  final Map<String, int> playCount;              // base_key → N
  final Map<String, List<String>> tags;          // base_key → [tag, ...]
  final Map<String, String> customArt;           // base_key → absolute path
  final Map<String, String> patchAssignments;    // archive_name → base_key

  // v3 / v4
  // Key: "{base_key}::{version_str or '_'}" → {patch_filename: is_active}
  final Map<String, Map<String, bool>> appliedPatches;
  final List<String> customPresets;              // user-promoted preset tags

  // Play status the user picked, by GameStatus id. Missing key = detected
  // (Unplayed / Playing / Updated) — see effectiveGameStatus.
  final Map<String, String> status;             // base_key → status id

  // 2.0 addition (1.0 ignores it): the version string last launched from the
  // app, so "Updated since last played" can compare versions.
  final Map<String, String> lastPlayedVersion;  // base_key → version_str

  // 2.0 addition: entries the user merged, for games the scanner can't tell
  // are the same. Folders with the first key join the game with the second.
  final Map<String, String> gameMerges;         // base_key → base_key

  // 2.0 addition (#28): games you said are separate chapters, split into one
  // game per chapter, and games linked into a series by hand.
  final Set<String> chapterGames;               // base_keys
  final Map<String, String> seriesLinks;        // base_key → series key

  // 2.0 addition: pairs the user said aren't duplicates (see pairKey).
  final Set<String> notDuplicates;

  // 2.0 addition: releases you said you already have, for updates that don't
  // exist: a site's "0.7 Final" can be the "0.7" on your disk. base_key →
  // {the site's version: the newest version installed when you said so}.
  final Map<String, Map<String, String>> ownedReleases;

  // 2.0 addition: the version a site listed when the app downloaded a game,
  // by the folder it was extracted to (folder_name → version).
  final Map<String, String> downloadedAs;

  // 2.0 addition: forum threads you said are another game with the same
  // title. base_key → {"site:threadId"} (see rejectedThreadsOf).
  final Map<String, Set<String>> rejectedThreads;

  // 2.0 addition: Feed games, by title key (see feedTitleKey).
  final Set<String> watching;
  final Set<String> muted;

  // 2.0 addition: games marked as favourites (base_keys), and games added by
  // hand to a Library view (view name → base_keys, in the order added).
  final Set<String> favorites;
  final Map<String, List<String>> viewGames;

  // 2.0 addition (#44): what each version holds, counted from its files, by
  // base_key then version. Kept after a version is removed, so the history
  // of how a game grew survives.
  final Map<String, Map<String, VersionStats>> versionStats;

  // 2.0 addition: one entry per play session, newest last. 1.0 only kept
  // totals, so the weekly chart starts when this does.
  final List<PlaySession> sessions;

  /// One key for a pair of games, whichever order they come in.
  static String pairKey(String a, String b) => a.compareTo(b) < 0 ? '$a|$b' : '$b|$a';

  const UserData({
    this.notes = const {},
    this.hidden = const {},
    this.manualPlayed = const {},
    this.manualUnplayed = const {},
    this.customDisplayNames = const {},
    this.playtime = const {},
    this.lastPlayed = const {},
    this.playCount = const {},
    this.tags = const {},
    this.customArt = const {},
    this.patchAssignments = const {},
    this.appliedPatches = const {},
    this.customPresets = const [],
    this.status = const {},
    this.lastPlayedVersion = const {},
    this.gameMerges = const {},
    this.chapterGames = const {},
    this.seriesLinks = const {},
    this.notDuplicates = const {},
    this.ownedReleases = const {},
    this.downloadedAs = const {},
    this.rejectedThreads = const {},
    this.watching = const {},
    this.muted = const {},
    this.favorites = const {},
    this.viewGames = const {},
    this.versionStats = const {},
    this.sessions = const [],
  });

  factory UserData.empty() => const UserData(
    hidden: {},
    manualPlayed: {},
    manualUnplayed: {},
  );

  factory UserData.fromJson(Map<String, dynamic> json) {
    final version = json['version'] as int? ?? 1;
    return UserData(
      notes: Map<String, String>.from(json['notes'] as Map? ?? {}),
      hidden: Set<String>.from(json['hidden'] as List? ?? []),
      manualPlayed: Set<String>.from(json['manual_played'] as List? ?? []),
      manualUnplayed: Set<String>.from(json['manual_unplayed'] as List? ?? []),
      customDisplayNames: Map<String, String>.from(
          json['custom_display_names'] as Map? ?? {}),
      playtime: Map<String, int>.from(json['playtime'] as Map? ?? {}),
      lastPlayed: Map<String, String>.from(json['last_played'] as Map? ?? {}),
      playCount: Map<String, int>.from(json['play_count'] as Map? ?? {}),
      tags: (json['tags'] as Map? ?? {}).map(
          (k, v) => MapEntry(k as String, List<String>.from(v as List? ?? []))),
      customArt: Map<String, String>.from(json['custom_art'] as Map? ?? {}),
      patchAssignments: Map<String, String>.from(
          json['patch_assignments'] as Map? ?? {}),
      // v3→v4: applied_patches key format changed; reset on migration
      appliedPatches: version >= 4
          ? (json['applied_patches'] as Map? ?? {}).map((k, v) =>
              MapEntry(k as String,
                  Map<String, bool>.from(v as Map? ?? {})))
          : {},
      customPresets: List<String>.from(json['custom_presets'] as List? ?? []),
      status: Map<String, String>.from(json['status'] as Map? ?? {}),
      lastPlayedVersion: Map<String, String>.from(
          json['last_played_version'] as Map? ?? {}),
      gameMerges: Map<String, String>.from(json['game_merges'] as Map? ?? {}),
      chapterGames: Set<String>.from(json['chapter_games'] as List? ?? []),
      seriesLinks: Map<String, String>.from(json['series_links'] as Map? ?? {}),
      notDuplicates: Set<String>.from(json['not_duplicates'] as List? ?? []),
      ownedReleases: {
        for (final e in (json['owned_releases'] as Map? ?? {}).entries)
          if (e.value is Map) '${e.key}': {for (final r in (e.value as Map).entries) '${r.key}': '${r.value}'},
      },
      downloadedAs: Map<String, String>.from(json['downloaded_as'] as Map? ?? {}),
      rejectedThreads: {
        for (final e in (json['rejected_threads'] as Map? ?? {}).entries)
          if (e.value is List) '${e.key}': {for (final t in e.value as List) '$t'},
      },
      watching: Set<String>.from(json['watching'] as List? ?? []),
      muted: Set<String>.from(json['muted'] as List? ?? []),
      // Before favourites existed, people tagged games "Favorite"; those
      // become favourites the first time this version reads the file.
      favorites: json.containsKey('favorites')
          ? Set<String>.from(json['favorites'] as List? ?? [])
          : {
              for (final e in (json['tags'] as Map? ?? {}).entries)
                if ((e.value as List? ?? []).any((t) => '$t'.trim().toLowerCase() == 'favorite')) '${e.key}',
            },
      versionStats: {
        for (final e in (json['version_stats'] as Map? ?? {}).entries)
          if (e.value is Map)
            '${e.key}': {
              for (final v in (e.value as Map).entries)
                if (v.value is Map) '${v.key}': VersionStats.fromJson(v.value as Map),
            },
      },
      viewGames: (json['view_games'] as Map? ?? {})
          .map((k, v) => MapEntry('$k', List<String>.from(v as List? ?? []))),
      sessions: (json['sessions'] as List? ?? [])
          .map((e) => PlaySession.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 4,
    'notes': notes,
    'hidden': hidden.toList()..sort(),
    'manual_played': manualPlayed.toList()..sort(),
    'manual_unplayed': manualUnplayed.toList()..sort(),
    'custom_display_names': customDisplayNames,
    'playtime': playtime,
    'last_played': lastPlayed,
    'play_count': playCount,
    'tags': tags,
    'custom_art': customArt,
    'patch_assignments': patchAssignments,
    'applied_patches': appliedPatches,
    'custom_presets': customPresets,
    'status': status,
    'last_played_version': lastPlayedVersion,
    'game_merges': gameMerges,
    'chapter_games': chapterGames.toList()..sort(),
    'series_links': seriesLinks,
    'not_duplicates': notDuplicates.toList()..sort(),
    'owned_releases': ownedReleases,
    'downloaded_as': downloadedAs,
    'rejected_threads': {for (final e in rejectedThreads.entries) e.key: e.value.toList()..sort()},
    'watching': watching.toList()..sort(),
    'muted': muted.toList()..sort(),
    'favorites': favorites.toList()..sort(),
    'view_games': viewGames,
    'version_stats': {
      for (final e in versionStats.entries) e.key: {for (final v in e.value.entries) v.key: v.value.toJson()},
    },
    'sessions': sessions.map((s) => s.toJson()).toList(),
  };

  UserData copyWith({
    Map<String, String>? notes,
    Set<String>? hidden,
    Set<String>? manualPlayed,
    Set<String>? manualUnplayed,
    Map<String, String>? customDisplayNames,
    Map<String, int>? playtime,
    Map<String, String>? lastPlayed,
    Map<String, int>? playCount,
    Map<String, List<String>>? tags,
    Map<String, String>? customArt,
    Map<String, String>? patchAssignments,
    Map<String, Map<String, bool>>? appliedPatches,
    List<String>? customPresets,
    Map<String, String>? status,
    Map<String, String>? lastPlayedVersion,
    Map<String, String>? gameMerges,
    Set<String>? chapterGames,
    Map<String, String>? seriesLinks,
    Set<String>? notDuplicates,
    Map<String, Map<String, String>>? ownedReleases,
    Map<String, String>? downloadedAs,
    Map<String, Set<String>>? rejectedThreads,
    Set<String>? watching,
    Set<String>? muted,
    Set<String>? favorites,
    Map<String, List<String>>? viewGames,
    Map<String, Map<String, VersionStats>>? versionStats,
    List<PlaySession>? sessions,
  }) => UserData(
    notes: notes ?? this.notes,
    hidden: hidden ?? this.hidden,
    manualPlayed: manualPlayed ?? this.manualPlayed,
    manualUnplayed: manualUnplayed ?? this.manualUnplayed,
    customDisplayNames: customDisplayNames ?? this.customDisplayNames,
    playtime: playtime ?? this.playtime,
    lastPlayed: lastPlayed ?? this.lastPlayed,
    playCount: playCount ?? this.playCount,
    tags: tags ?? this.tags,
    customArt: customArt ?? this.customArt,
    patchAssignments: patchAssignments ?? this.patchAssignments,
    appliedPatches: appliedPatches ?? this.appliedPatches,
    customPresets: customPresets ?? this.customPresets,
    status: status ?? this.status,
    lastPlayedVersion: lastPlayedVersion ?? this.lastPlayedVersion,
    gameMerges: gameMerges ?? this.gameMerges,
    chapterGames: chapterGames ?? this.chapterGames,
    seriesLinks: seriesLinks ?? this.seriesLinks,
    notDuplicates: notDuplicates ?? this.notDuplicates,
    ownedReleases: ownedReleases ?? this.ownedReleases,
    downloadedAs: downloadedAs ?? this.downloadedAs,
    rejectedThreads: rejectedThreads ?? this.rejectedThreads,
    watching: watching ?? this.watching,
    muted: muted ?? this.muted,
    favorites: favorites ?? this.favorites,
    viewGames: viewGames ?? this.viewGames,
    versionStats: versionStats ?? this.versionStats,
    sessions: sessions ?? this.sessions,
  );

  /// This data with game [source] made part of game [target]: its folders
  /// join [target] from now on, and its play history, notes and tags move
  /// across. Where both have one value (name, art, status), [target]'s stays.
  UserData withGameMerged(String source, String target) {
    Map<String, V> moved<V>(Map<String, V> map, V Function(V from, V to) combine) {
      if (!map.containsKey(source)) return map;
      final out = Map<String, V>.from(map);
      final from = out.remove(source) as V;
      out[target] = out.containsKey(target) ? combine(from, out[target] as V) : from;
      return out;
    }

    String keepTarget(String from, String to) => to;
    int add(int from, int to) => from + to;
    final sourceIsNewer = (lastPlayed[source] ?? '').compareTo(lastPlayed[target] ?? '') > 0;

    return copyWith(
      gameMerges: {
        for (final e in gameMerges.entries) e.key: e.value == source ? target : e.value,
        source: target,
      },
      notes: moved(notes, (from, to) => to.isEmpty ? from : '$to\n\n$from'),
      hidden: hidden.difference({source}),
      customDisplayNames: moved(customDisplayNames, keepTarget),
      playtime: moved(playtime, add),
      playCount: moved(playCount, add),
      lastPlayed: moved(lastPlayed, (from, to) => sourceIsNewer ? from : to),
      lastPlayedVersion: moved(lastPlayedVersion, (from, to) => sourceIsNewer ? from : to),
      tags: moved(tags, (from, to) => {...to, ...from}.toList()),
      customArt: moved(customArt, keepTarget),
      status: moved(status, keepTarget),
      ownedReleases: moved(ownedReleases, (from, to) => {...from, ...to}),
      rejectedThreads: moved(rejectedThreads, (from, to) => {...from, ...to}),
      patchAssignments: {
        for (final e in patchAssignments.entries) e.key: e.value == source ? target : e.value,
      },
      appliedPatches: {
        for (final e in appliedPatches.entries)
          e.key.startsWith('$source::')
              ? '$target${e.key.substring(source.length)}'
              : e.key: e.value,
      },
      sessions: [
        for (final s in sessions) s.baseKey == source ? PlaySession(target, s.at, s.seconds) : s,
      ],
    );
  }
}
