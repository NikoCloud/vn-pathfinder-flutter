import 'dart:io';
import '../utils/formatters.dart';
import '../services/game_detect.dart';

/// What a version's Ren'Py save files say — read at scan time.
class SaveInfo {
  /// Newest save or `persistent` file (Ren'Py writes `persistent` the first
  /// time a game runs), local or AppData. Null if there are none.
  final DateTime? lastSaveAt;

  /// This version's own game/saves has saves. Ren'Py writes every save there
  /// as well as to AppData, so a freshly installed version starts without any.
  final bool hasLocalSaves;

  /// Saves the player made: page/slot saves ("1-1-LT1") and quicksaves.
  final int manualSaves;

  /// Ren'Py autosaves ("auto-1-LT1"), written before choices.
  final int autoSaves;

  /// The game's own version (config.version) recorded in the newest save.
  final String? newestSaveVersion;
  final DateTime? newestSaveAt;

  const SaveInfo({
    this.lastSaveAt,
    this.hasLocalSaves = false,
    this.manualSaves = 0,
    this.autoSaves = 0,
    this.newestSaveVersion,
    this.newestSaveAt,
  });

  Map<String, dynamic> toJson() => {
        if (lastSaveAt != null) 'last': lastSaveAt!.toIso8601String(),
        'local': hasLocalSaves,
        'manual': manualSaves,
        'auto': autoSaves,
        if (newestSaveVersion != null) 'ver': newestSaveVersion,
        if (newestSaveAt != null) 'newest': newestSaveAt!.toIso8601String(),
      };

  factory SaveInfo.fromJson(Map json) => SaveInfo(
        lastSaveAt: DateTime.tryParse('${json['last'] ?? ''}'),
        hasLocalSaves: json['local'] == true,
        manualSaves: (json['manual'] as num?)?.toInt() ?? 0,
        autoSaves: (json['auto'] as num?)?.toInt() ?? 0,
        newestSaveVersion: json['ver'] as String?,
        newestSaveAt: DateTime.tryParse('${json['newest'] ?? ''}'),
      );
}

class GameVersion {
  final String folderName;
  final Directory folderPath;
  final String baseKey;
  final String versionStr;
  final String displayName;
  final File? exePath;
  final Directory localSaveDir;
  final Directory? appdataSaveDir;
  final Map<String, dynamic> metadata;
  final bool isRenpy;

  /// The engine recognised from the game's files (#13). Null for versions
  /// built by hand in tests or older code paths.
  final GameEngine? engine;
  final SaveInfo saves;

  /// This folder has a .vnpf folder, where Fetch Metadata saves its results.
  final bool hasVnpf;

  const GameVersion({
    required this.folderName,
    required this.folderPath,
    required this.baseKey,
    required this.versionStr,
    required this.displayName,
    this.exePath,
    required this.localSaveDir,
    this.appdataSaveDir,
    this.metadata = const {},
    this.isRenpy = true,
    this.engine,
    this.saves = const SaveInfo(),
    this.hasVnpf = false,
  });

  // Metadata convenience getters (sourced from .vnpf/metadata.json)
  String get metaTitle       => metadata['title'] as String? ?? '';
  String get metaDeveloper   => cleanDeveloperName(metadata['developer'] as String? ?? '');
  String get metaSynopsis    => metadata['synopsis'] as String? ?? '';
  List<String> get metaImages => (metadata['images'] as List?)
      ?.map((e) => e.toString()).toList() ?? [];
  String get metaSourceUrl   => metadata['source_url'] as String? ?? '';
  String get metaF95Url      => metadata['f95_url'] as String? ?? '';
  String get metaVndbUrl     => metadata['vndb_url'] as String? ?? '';
  String get metaItchUrl     => metadata['itch_url'] as String? ?? '';
  String get metaLcUrl       => metadata['lc_url'] as String? ?? '';
  String get metaAzcUrl      => metadata['azc_url'] as String? ?? '';
  String get metaDiscordUrl  => metadata['discord_url'] as String? ?? '';
  String get metaEngine      => metadata['engine'] as String? ?? '';
  String get metaLaunchArgs  => metadata['launch_arguments'] as String? ?? '';
  String get metaReleaseDate => metadata['release_date'] as String? ?? '';
  double get metaRating      => (metadata['rating'] as num?)?.toDouble() ?? 0;
  List<String> get metaSupportLinks {
    final list = metadata['support_links'];
    return [
      if (list is List)
        for (final e in list)
          if ('$e'.trim().isNotEmpty) '$e'.trim(),
      if (metaDiscordUrl.isNotEmpty) metaDiscordUrl,
    ];
  }
  List<OtherGameLink> get metaOtherGames {
    final list = metadata['other_games'];
    if (list is! List) return const [];
    final out = <OtherGameLink>[];
    for (final item in list) {
      if (item is Map) {
        final title = '${item['title'] ?? ''}'.trim();
        final url = '${item['url'] ?? ''}'.trim();
        if (title.isNotEmpty && url.isNotEmpty) out.add((title: title, url: url));
      }
    }
    return out;
  }

  /// Tags fetched from metadata providers (stored in .vnpf/metadata.json).
  /// Reads both 'tags_fetched' (2.0 format) and 'tags' (1.0 legacy format).
  List<String> get metaTags {
    final fromFetched = (metadata['tags_fetched'] as List?)
        ?.map((e) => e.toString()).toList() ?? [];
    final fromTags = (metadata['tags'] as List?)
        ?.map((e) => e.toString()).toList() ?? [];
    // Merge: prefer tags_fetched, append any tags not already present
    final seen = <String>{};
    return [...fromFetched, ...fromTags]
        .where((t) => t.isNotEmpty && seen.add(t))
        .toList();
  }

  /// The engine as people write it, from the scan or the fetched metadata.
  String get engineName {
    final e = engine;
    // Recognised from the game's files; "Other" says nothing, so fall back
    // to what Fetch Metadata found.
    if (e != null && e != GameEngine.other) return e.label;
    if (isRenpy) return "Ren'Py";
    return switch (metaEngine.toLowerCase()) {
      'renpy' => "Ren'Py",
      'rpgm' || 'rpg maker' => 'RPGM',
      'unity' => 'Unity',
      'html' || 'web' => 'HTML',
      'unreal' => 'Unreal',
      _ => metaEngine,
    };
  }

  // Effective display name: custom metadata title > parsed display name
  String get effectiveTitle => metaTitle.isNotEmpty ? metaTitle : displayName;

  // Effective developer from metadata
  String get effectiveDeveloper => metaDeveloper;

  GameVersion copyWith({
    String? versionStr,
    Map<String, dynamic>? metadata,
    File? exePath,
    Directory? appdataSaveDir,
  }) => GameVersion(
    folderName: folderName,
    folderPath: folderPath,
    baseKey: baseKey,
    versionStr: versionStr ?? this.versionStr,
    displayName: displayName,
    exePath: exePath ?? this.exePath,
    localSaveDir: localSaveDir,
    appdataSaveDir: appdataSaveDir ?? this.appdataSaveDir,
    metadata: metadata ?? this.metadata,
    isRenpy: isRenpy,
    engine: engine,
    saves: saves,
    hasVnpf: hasVnpf,
  );
}
