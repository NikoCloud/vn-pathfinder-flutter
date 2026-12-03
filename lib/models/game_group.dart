import '../utils/formatters.dart';
import 'game_version.dart';
import 'archive_item.dart';

class GameGroup {
  final String baseKey;
  final String displayName;
  final List<GameVersion> versions;
  final List<ArchiveItem> archives;

  /// For a game split into chapters (#28), which chapter this is.
  final int? chapter;

  const GameGroup({
    required this.baseKey,
    required this.displayName,
    this.versions = const [],
    this.archives = const [],
    this.chapter,
  });

  // Latest version (highest version string, last in sorted list)
  GameVersion? get latestVersion =>
      versions.isEmpty ? null : versions.last;

  /// A metadata field from the newest version that has it. Fetch Metadata
  /// saves into the then-latest version's folder, so a newly installed
  /// version starts without .vnpf/metadata.json — fall back to older versions
  /// the way cover art and screenshots already do.
  String newestMeta(String Function(GameVersion v) field) {
    for (final v in versions.reversed) {
      final value = field(v);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  // Effective title: newest metadata title > latest version's parsed name >
  // group display name
  String get effectiveTitle {
    final t = newestMeta((v) => v.metaTitle);
    final parsed = latestVersion?.displayName;
    final title = t.isNotEmpty ? t : (parsed != null && parsed.isNotEmpty) ? parsed : displayName;
    // A chapter game says which chapter, unless its title already does.
    final c = chapter;
    if (c == null || RegExp(r'(chapter|episode|part|ep|ch)\.?\s*' '$c' r'\b', caseSensitive: false).hasMatch(title)) return title;
    return '$title: Chapter $c';
  }

  // Developer from the newest version that has one
  String get effectiveDeveloper => newestMeta((v) => v.effectiveDeveloper);

  /// Fetched tags from the newest version that has any (see [newestMeta]).
  List<String> get newestMetaTags {
    for (final v in versions.reversed) {
      if (v.metaTags.isNotEmpty) return v.metaTags;
    }
    return const [];
  }

  /// Creator-support links from the newest version that has any.
  List<String> get newestMetaSupportLinks {
    for (final v in versions.reversed) {
      if (v.metaSupportLinks.isNotEmpty) return v.metaSupportLinks;
    }
    return const [];
  }

  /// Other games by the developer from the newest version that has any.
  List<OtherGameLink> get newestMetaOtherGames {
    for (final v in versions.reversed) {
      if (v.metaOtherGames.isNotEmpty) return v.metaOtherGames;
    }
    return const [];
  }

  /// Rating saved by Fetch Metadata, out of 5, from the newest version with one.
  double get storedRating {
    for (final v in versions.reversed) {
      if (v.metaRating > 0) return v.metaRating;
    }
    return 0;
  }

  /// No version has a .vnpf folder, so nothing has been saved for this game.
  /// One version is enough, since metadata and art fall back across versions.
  bool get isUnfetched => !versions.any((v) => v.hasVnpf);

  GameGroup copyWith({
    String? displayName,
    List<GameVersion>? versions,
    List<ArchiveItem>? archives,
  }) => GameGroup(
    baseKey: baseKey,
    displayName: displayName ?? this.displayName,
    versions: versions ?? this.versions,
    archives: archives ?? this.archives,
    chapter: chapter,
  );
}
