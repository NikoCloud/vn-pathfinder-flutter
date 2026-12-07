import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../theme.dart';
import '../utils/app_paths.dart';
import '../utils/safe_file.dart';
import '../services/fetch_merge.dart' show tagKey;

// ── Settings Model ────────────────────────────────────────────────────────────

class AppSettings {
  /// Library folders, in order. Downloads go to the first one.
  final List<String> libraryDirs;

  /// The first library folder, where downloads go. Empty when none is set.
  String get libraryDir => libraryDirs.isEmpty ? '' : libraryDirs.first;
  final bool lockdown;
  final bool checkUpdates;
  final bool checkGameUpdates;   // ask F95Zone which version each game's thread is on
  final bool fetchMetadata;
  final bool allowProviderLogin;
  final bool allowDownloadLinks;
  final bool autoBackup;
  final bool minimizeToTray;
  final double slideshowInterval; // seconds
  final int concurrentExtractions;
  final bool deleteAfterExtract;
  final String theme;       // 'dark' | 'light' | 'system'
  final String accentColor; // hex string; AppColors.defaultAccentHex = the theme's own
  final double fontSize;
  final double sidebarWidth; // library sidebar in detail view, dragged by the user

  // Persisted site cookies (separate file, but held here for convenience)
  final Map<String, Map<String, String>> siteCredentials;

  // ── Feed settings ─────────────────────────────────────────────────────────
  final bool feedEnabled;
  final int feedRefreshHours;    // 6 | 12 | 24 | 0 = manual only
  final bool feedSourceF95;      // poll F95Zone forum RSS
  final bool feedSourceLC;       // poll LewdCorner forum RSS
  final bool feedSourceAzc;      // poll Azkosel's Corner forum RSS (both game categories)

  // ── Look ───────────────────────────────────────────────────────────────
  final bool discreet;           // blur all art
  final bool tutorialDone;       // first-run tour finished or skipped
  final String whatsNewSeen;     // the What's new screen last shown (its id)
  final bool remotePlay;         // remote play on (#49); Lockdown still stops it
  final bool remotePlayTailscale; // the phone link uses the Tailscale address
  final bool remotePlayRouter;   // the router forwards remote play's port (UPnP)
  final bool remotePlayPcView;   // phones may switch to the app's own window (#77)
  final String? feedSeenAt;      // ISO time of the last "Mark all seen"
  final List<String> feedAddedTags; // tags kept in the Feed's tag list even when no release has them (#61)
  final List<String> favoriteTags; // starred tags: they lift games on Home (#69)
  final double cardWidth;        // Library card width
  final double archiveCardWidth; // Archive card width
  final bool archiveDetails;     // Archive shows every archive as a list row
  final List<String> hiddenArchives; // archive paths cleared from the Archive screen
  final List<String> noSubfolderDirs; // library folders searched at their top level only
  final bool keepOldVersion;     // keep the old version when an update lands
  final Map<String, Map<String, dynamic>> savedViews; // Library views by name

  const AppSettings({
    this.libraryDirs = const [],
    this.lockdown = true,
    this.checkUpdates = true,
    this.checkGameUpdates = true,
    this.fetchMetadata = true,
    this.allowProviderLogin = true,
    this.allowDownloadLinks = true,
    this.autoBackup = true,
    this.minimizeToTray = false,
    this.slideshowInterval = 5.0,
    this.concurrentExtractions = 1,
    this.deleteAfterExtract = false,
    this.theme = 'dark',
    this.accentColor = AppColors.defaultAccentHex,
    this.fontSize = 13.0,
    this.sidebarWidth = AppLayout.sidebarWidth,
    this.siteCredentials = const {},
    this.feedEnabled = false,
    this.feedRefreshHours = 6,
    this.feedSourceAzc = false,
    this.feedSourceF95 = true,
    this.feedSourceLC = true,
    this.discreet = false,
    this.tutorialDone = false,
    this.whatsNewSeen = '',
    this.remotePlay = false,
    this.remotePlayTailscale = false,
    this.remotePlayRouter = false,
    this.remotePlayPcView = false,
    this.feedSeenAt,
    this.feedAddedTags = const [],
    this.favoriteTags = const [],
    this.cardWidth = 272,
    this.archiveCardWidth = 272,
    this.archiveDetails = false,
    this.hiddenArchives = const [],
    this.noSubfolderDirs = const [],
    this.keepOldVersion = true,
    this.savedViews = const {},
  });

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    libraryDirs: _readLibraryDirs(json),
    lockdown: json['lockdown'] as bool? ?? true,
    checkUpdates: json['check_updates'] as bool? ?? true,
    checkGameUpdates: json['check_game_updates'] as bool? ?? true,
    fetchMetadata: json['fetch_metadata'] as bool? ?? true,
    allowProviderLogin: json['allow_provider_login'] as bool? ?? true,
    allowDownloadLinks: json['allow_download_links'] as bool? ?? true,
    autoBackup: json['auto_backup'] as bool? ?? true,
    minimizeToTray: json['minimize_to_tray'] as bool? ?? false,
    slideshowInterval: (json['slideshow_interval'] as num?)?.toDouble() ?? 5.0,
    concurrentExtractions: json['concurrent_extractions'] as int? ?? 1,
    deleteAfterExtract: json['delete_after_extract'] as bool? ?? false,
    theme: json['theme'] as String? ?? 'dark',
    accentColor: json['accent_color'] as String? ?? AppColors.defaultAccentHex,
    fontSize: (json['font_size'] as num?)?.toDouble() ?? 13.0,
    sidebarWidth: (json['sidebar_width'] as num?)?.toDouble() ?? AppLayout.sidebarWidth,
    siteCredentials: (json['site_credentials'] as Map? ?? {}).map(
      (k, v) => MapEntry(k as String,
          Map<String, String>.from(v as Map? ?? {}))),
    feedEnabled: json['feed_enabled'] as bool? ?? false,
    feedRefreshHours: json['feed_refresh_hours'] as int? ?? 6,
    feedSourceAzc: json['feed_source_azc'] as bool? ?? false,
    feedSourceF95: json['feed_source_f95'] as bool? ?? true,
    feedSourceLC: json['feed_source_lc'] as bool? ?? true,
    discreet: json['discreet'] as bool? ?? false,
    tutorialDone: json['tutorial_done'] as bool? ?? false,
    whatsNewSeen: json['whats_new_seen'] as String? ?? '',
    remotePlay: json['remote_play'] as bool? ?? false,
    remotePlayTailscale: json['remote_play_tailscale'] as bool? ?? false,
    remotePlayRouter: json['remote_play_router'] as bool? ?? false,
    remotePlayPcView: json['remote_play_pc_view'] as bool? ?? false,
    feedSeenAt: json['feed_seen_at'] as String?,
    feedAddedTags: [for (final t in json['feed_added_tags'] as List? ?? const []) '$t'],
    favoriteTags: [for (final t in json['favorite_tags'] as List? ?? const []) '$t'],
    cardWidth: (json['card_width'] as num?)?.toDouble() ?? 272,
    archiveCardWidth: (json['archive_card_width'] as num?)?.toDouble() ?? 272,
    archiveDetails: json['archive_details'] as bool? ?? false,
    hiddenArchives: [for (final p in json['hidden_archives'] as List? ?? const []) '$p'],
    noSubfolderDirs: [for (final p in json['library_no_subfolders'] as List? ?? const []) '$p'],
    keepOldVersion: json['keep_old_version'] as bool? ?? true,
    savedViews: (json['saved_views'] as Map? ?? {}).map(
      (k, v) => MapEntry(k as String, Map<String, dynamic>.from(v as Map))),
  );

  /// `library_dirs`, or the single `library_dir` older versions saved.
  static List<String> _readLibraryDirs(Map<String, dynamic> json) {
    final list = json['library_dirs'];
    if (list is List) {
      return list.whereType<String>().where((d) => d.isNotEmpty).toList();
    }
    final one = json['library_dir'] as String? ?? '';
    return one.isEmpty ? const [] : [one];
  }

  Map<String, dynamic> toJson() => {
    'library_dirs': libraryDirs,
    // Kept so an older version still finds the first folder.
    'library_dir': libraryDir,
    'lockdown': lockdown,
    'check_updates': checkUpdates,
    'check_game_updates': checkGameUpdates,
    'fetch_metadata': fetchMetadata,
    'allow_provider_login': allowProviderLogin,
    'allow_download_links': allowDownloadLinks,
    'auto_backup': autoBackup,
    'minimize_to_tray': minimizeToTray,
    'slideshow_interval': slideshowInterval,
    'concurrent_extractions': concurrentExtractions,
    'delete_after_extract': deleteAfterExtract,
    'theme': theme,
    'accent_color': accentColor,
    'font_size': fontSize,
    'sidebar_width': sidebarWidth,
    'site_credentials': siteCredentials,
    'feed_enabled': feedEnabled,
    'feed_refresh_hours': feedRefreshHours,
    'feed_source_azc': feedSourceAzc,
    'feed_source_f95': feedSourceF95,
    'feed_source_lc': feedSourceLC,
    'discreet': discreet,
    'tutorial_done': tutorialDone,
    'whats_new_seen': whatsNewSeen,
    'remote_play': remotePlay,
    'remote_play_tailscale': remotePlayTailscale,
    'remote_play_router': remotePlayRouter,
    'remote_play_pc_view': remotePlayPcView,
    'feed_seen_at': feedSeenAt,
    'feed_added_tags': feedAddedTags,
    'favorite_tags': favoriteTags,
    'card_width': cardWidth,
    'archive_card_width': archiveCardWidth,
    'archive_details': archiveDetails,
    'hidden_archives': hiddenArchives,
    'library_no_subfolders': noSubfolderDirs,
    'keep_old_version': keepOldVersion,
    'saved_views': savedViews,
  };

  AppSettings copyWith({
    List<String>? libraryDirs,
    bool? lockdown,
    bool? checkUpdates,
    bool? checkGameUpdates,
    bool? fetchMetadata,
    bool? allowProviderLogin,
    bool? allowDownloadLinks,
    bool? autoBackup,
    bool? minimizeToTray,
    double? slideshowInterval,
    int? concurrentExtractions,
    bool? deleteAfterExtract,
    String? theme,
    String? accentColor,
    double? fontSize,
    double? sidebarWidth,
    Map<String, Map<String, String>>? siteCredentials,
    bool? feedEnabled,
    int? feedRefreshHours,
    bool? feedSourceAzc,
    bool? feedSourceF95,
    bool? feedSourceLC,
    bool? discreet,
    bool? tutorialDone,
    String? whatsNewSeen,
    bool? remotePlay,
    bool? remotePlayTailscale,
    bool? remotePlayRouter,
    bool? remotePlayPcView,
    String? feedSeenAt,
    List<String>? feedAddedTags,
    List<String>? favoriteTags,
    double? cardWidth,
    double? archiveCardWidth,
    bool? archiveDetails,
    List<String>? hiddenArchives,
    List<String>? noSubfolderDirs,
    bool? keepOldVersion,
    Map<String, Map<String, dynamic>>? savedViews,
  }) => AppSettings(
    libraryDirs: libraryDirs ?? this.libraryDirs,
    lockdown: lockdown ?? this.lockdown,
    checkUpdates: checkUpdates ?? this.checkUpdates,
    checkGameUpdates: checkGameUpdates ?? this.checkGameUpdates,
    fetchMetadata: fetchMetadata ?? this.fetchMetadata,
    allowProviderLogin: allowProviderLogin ?? this.allowProviderLogin,
    allowDownloadLinks: allowDownloadLinks ?? this.allowDownloadLinks,
    autoBackup: autoBackup ?? this.autoBackup,
    minimizeToTray: minimizeToTray ?? this.minimizeToTray,
    slideshowInterval: slideshowInterval ?? this.slideshowInterval,
    concurrentExtractions: concurrentExtractions ?? this.concurrentExtractions,
    deleteAfterExtract: deleteAfterExtract ?? this.deleteAfterExtract,
    theme: theme ?? this.theme,
    accentColor: accentColor ?? this.accentColor,
    fontSize: fontSize ?? this.fontSize,
    sidebarWidth: sidebarWidth ?? this.sidebarWidth,
    siteCredentials: siteCredentials ?? this.siteCredentials,
    feedEnabled: feedEnabled ?? this.feedEnabled,
    feedRefreshHours: feedRefreshHours ?? this.feedRefreshHours,
    feedSourceAzc: feedSourceAzc ?? this.feedSourceAzc,
    feedSourceF95: feedSourceF95 ?? this.feedSourceF95,
    feedSourceLC: feedSourceLC ?? this.feedSourceLC,
    discreet: discreet ?? this.discreet,
    tutorialDone: tutorialDone ?? this.tutorialDone,
    whatsNewSeen: whatsNewSeen ?? this.whatsNewSeen,
    remotePlay: remotePlay ?? this.remotePlay,
    remotePlayTailscale: remotePlayTailscale ?? this.remotePlayTailscale,
    remotePlayRouter: remotePlayRouter ?? this.remotePlayRouter,
    remotePlayPcView: remotePlayPcView ?? this.remotePlayPcView,
    feedSeenAt: feedSeenAt ?? this.feedSeenAt,
    feedAddedTags: feedAddedTags ?? this.feedAddedTags,
    favoriteTags: favoriteTags ?? this.favoriteTags,
    cardWidth: cardWidth ?? this.cardWidth,
    archiveCardWidth: archiveCardWidth ?? this.archiveCardWidth,
    archiveDetails: archiveDetails ?? this.archiveDetails,
    hiddenArchives: hiddenArchives ?? this.hiddenArchives,
    noSubfolderDirs: noSubfolderDirs ?? this.noSubfolderDirs,
    keepOldVersion: keepOldVersion ?? this.keepOldVersion,
    savedViews: savedViews ?? this.savedViews,
  );
}

// ── Settings File Path ────────────────────────────────────────────────────────

File _settingsFile() {
  return File(appDataPath('settings.json'));
}

// ── Notifier ──────────────────────────────────────────────────────────────────

class SettingsNotifier extends StateNotifier<AppSettings> {
  SettingsNotifier() : super(const AppSettings()) {
    _load();
  }

  void _load() {
    final f = _settingsFile();
    if (!f.existsSync()) return;
    try {
      final raw = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      state = AppSettings.fromJson(raw);
    } catch (e) {
      // Starts from the defaults, but what was there is kept, not overwritten.
      debugPrint(keepUnreadable(f, e));
    }
  }

  Future<void>? _saving;
  bool _saveAgain = false;

  /// Writes settings.json. One write at a time: a save asked for while one
  /// is running waits and then writes the newest settings, so two writes
  /// never overlap in the file.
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
        await writeAtomic(_settingsFile(), const JsonEncoder.withIndent('  ').convert(state.toJson()));
      } catch (e) {
        debugPrint('Saving settings failed: $e');
      }
    } while (_saveAgain);
  }

  void update(AppSettings Function(AppSettings) updater) {
    state = updater(state);
    save();
  }

  /// Adds a library folder at the end. Returns why it can't be added, or null.
  String? addLibraryDir(String path) {
    final problem = libraryDirProblem(state.libraryDirs, path);
    if (problem != null) return problem;
    update((s) => s.copyWith(libraryDirs: [...s.libraryDirs, path]));
    return null;
  }

  void removeLibraryDir(String path) => update((s) =>
      s.copyWith(libraryDirs: s.libraryDirs.where((d) => d != path).toList()));

  /// Moves the folder at [from] to [to], as ReorderableListView reports it.
  void moveLibraryDir(int from, int to) => update((s) {
        final dirs = [...s.libraryDirs];
        if (to > from) to -= 1;
        final d = dirs.removeAt(from);
        dirs.insert(to.clamp(0, dirs.length), d);
        return s.copyWith(libraryDirs: dirs);
      });
  void setLockdown(bool v) => update((s) => s.copyWith(lockdown: v));
  void setCheckUpdates(bool v) => update((s) => s.copyWith(checkUpdates: v));
  void setCheckGameUpdates(bool v) => update((s) => s.copyWith(checkGameUpdates: v));
  void setFetchMetadata(bool v) => update((s) => s.copyWith(fetchMetadata: v));
  void setAllowProviderLogin(bool v) => update((s) => s.copyWith(allowProviderLogin: v));
  void setAllowDownloadLinks(bool v) => update((s) => s.copyWith(allowDownloadLinks: v));
  void setAutoBackup(bool v) => update((s) => s.copyWith(autoBackup: v));
  void setMinimizeToTray(bool v) => update((s) => s.copyWith(minimizeToTray: v));
  void setSlideshowInterval(double v) => update((s) => s.copyWith(slideshowInterval: v));
  void setConcurrentExtractions(int v) => update((s) => s.copyWith(concurrentExtractions: v));
  void setDeleteAfterExtract(bool v) => update((s) => s.copyWith(deleteAfterExtract: v));
  void setTheme(String v) => update((s) => s.copyWith(theme: v));
  void setAccentColor(String v) => update((s) => s.copyWith(accentColor: v));
  void setFontSize(double v) => update((s) => s.copyWith(fontSize: v));
  void setSidebarWidth(double v) => update((s) => s.copyWith(sidebarWidth: v));

  void setFeedEnabled(bool v) => update((s) => s.copyWith(feedEnabled: v));
  void setFeedRefreshHours(int v) => update((s) => s.copyWith(feedRefreshHours: v));
  void setFeedSourceAzc(bool v) => update((s) => s.copyWith(feedSourceAzc: v));
  void setFeedSourceF95(bool v) => update((s) => s.copyWith(feedSourceF95: v));
  void setFeedSourceLC(bool v) => update((s) => s.copyWith(feedSourceLC: v));
  void setDiscreet(bool v) => update((s) => s.copyWith(discreet: v));
  void markFeedSeen() => update((s) => s.copyWith(feedSeenAt: DateTime.now().toIso8601String()));

  /// Keeps [tag] in the Feed's tag list even while no release has it (#61).
  void addFeedTag(String tag) => update((s) => s.copyWith(feedAddedTags: [
        ...s.feedAddedTags.where((t) => tagKey(t) != tagKey(tag)),
        tag.trim(),
      ]));

  void removeFeedTag(String tag) =>
      update((s) => s.copyWith(feedAddedTags: [for (final t in s.feedAddedTags) if (tagKey(t) != tagKey(tag)) t]));

  /// Stars or unstars [tag] (#69). Any spelling of it counts.
  void toggleFavoriteTag(String tag) => update((s) {
        final key = tagKey(tag);
        final had = s.favoriteTags.any((t) => tagKey(t) == key);
        return s.copyWith(favoriteTags: [
          for (final t in s.favoriteTags) if (tagKey(t) != key) t,
          if (!had) tag.trim(),
        ]);
      });

  /// The size sliders call these on every step of a drag, so they only change
  /// what's on screen; the slider calls [save] once when it's let go.
  void setCardWidth(double v) => state = state.copyWith(cardWidth: v);
  void setArchiveCardWidth(double v) => state = state.copyWith(archiveCardWidth: v);
  void setArchiveDetails(bool v) => update((s) => s.copyWith(archiveDetails: v));

  /// Search Subfolders for one library folder (#13). On unless turned off.
  void setSearchSubfolders(String dir, bool on) => update((s) => s.copyWith(
      noSubfolderDirs: on
          ? [for (final d in s.noSubfolderDirs) if (d != dir) d]
          : {...s.noSubfolderDirs, dir}.toList()));

  /// Clears archives from the Archive screen without touching the files.
  void hideArchives(Iterable<String> paths) => update((s) =>
      s.copyWith(hiddenArchives: {...s.hiddenArchives, ...paths}.toList()));

  void unhideArchives(Iterable<String> paths) {
    final drop = paths.toSet();
    update((s) => s.copyWith(
        hiddenArchives: [for (final p in s.hiddenArchives) if (!drop.contains(p)) p]));
  }
  void setTutorialDone() => update((s) => s.copyWith(tutorialDone: true));
  void setWhatsNewSeen(String id) => update((s) => s.copyWith(whatsNewSeen: id));
  void setRemotePlay(bool v) => update((s) => s.copyWith(remotePlay: v));
  void setRemotePlayTailscale(bool v) => update((s) => s.copyWith(remotePlayTailscale: v));
  void setRemotePlayRouter(bool v) => update((s) => s.copyWith(remotePlayRouter: v));
  void setRemotePlayPcView(bool v) => update((s) => s.copyWith(remotePlayPcView: v));
  void setKeepOldVersion(bool v) => update((s) => s.copyWith(keepOldVersion: v));
  void saveView(String name, Map<String, dynamic> view) =>
      update((s) => s.copyWith(savedViews: {...s.savedViews, name: view}));
  void deleteView(String name) =>
      update((s) => s.copyWith(savedViews: {...s.savedViews}..remove(name)));

  /// Merge new key-value pairs into the credentials for [site].
  /// E.g. setSiteCredentials('f95zone', {'xf_user': '...', 'xf_session': '...'})
  void setSiteCredentials(String site, Map<String, String> creds) =>
      update((s) => s.copyWith(siteCredentials: {
            ...s.siteCredentials,
            site: {...(s.siteCredentials[site] ?? {}), ...creds},
          }));

  /// Clear all credentials for [site].
  void clearSiteCredentials(String site) =>
      update((s) => s.copyWith(siteCredentials: {
            ...s.siteCredentials,
            site: const {},
          }));
}

// ── Provider ──────────────────────────────────────────────────────────────────

final settingsProvider =
    StateNotifierProvider<SettingsNotifier, AppSettings>(
  (ref) => SettingsNotifier(),
);

// Convenience: lockdown state
final lockdownProvider = Provider<bool>(
  (ref) => ref.watch(settingsProvider).lockdown,
);

// Convenience: the first library folder, where downloads go
final libraryDirProvider = Provider<String>(
  (ref) => ref.watch(settingsProvider).libraryDir,
);

/// Every library folder, in order.
final libraryDirsProvider = Provider<List<String>>(
  (ref) => ref.watch(settingsProvider).libraryDirs,
);

/// Why [path] can't join [existing] library folders, or null if it can.
/// A folder inside another one, or holding one, would find games twice.
String? libraryDirProblem(List<String> existing, String path) {
  for (final d in existing) {
    if (p.equals(d, path)) return 'That folder is already in your library.';
    if (p.isWithin(d, path)) return 'That folder is inside $d, which is already in your library.';
    if (p.isWithin(path, d)) return 'That folder holds $d, which is already in your library. Remove it first, or pick a different folder.';
  }
  return null;
}

/// The library folder that holds [path], or the first folder if none does.
String libraryRootFor(List<String> dirs, String path) {
  for (final d in dirs) {
    if (p.isWithin(d, path) || p.equals(d, path)) return d;
  }
  return dirs.isEmpty ? '' : dirs.first;
}

// Reactive ThemeData derived from persisted settings
final appThemeDataProvider = Provider<ThemeData>((ref) {
  // Only the settings the theme is made from. A new theme rebuilds every
  // widget in the app, so it must not be remade when anything else changes
  // (the card size slider changes a setting on every step of a drag).
  final s = ref.watch(
      settingsProvider.select((s) => (theme: s.theme, accentColor: s.accentColor, fontSize: s.fontSize)));
  final dark = switch (s.theme) {
    'light' => false,
    'system' => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark,
    _ => true,
  };
  // The default accent is the theme's own, so it stays readable on both.
  final accent = AppColors.isDefaultAccent(s.accentColor) ? null : _hexToColor(s.accentColor);
  AppColors.apply(dark: dark, accent: accent);
  return AppTheme.build(accent: accent, fontSize: s.fontSize, dark: dark);
});

// Reactive ThemeMode derived from persisted settings
final appThemeModeProvider = Provider<ThemeMode>((ref) {
  return switch (ref.watch(settingsProvider.select((s) => s.theme))) {
    'light'  => ThemeMode.light,
    'system' => ThemeMode.system,
    _        => ThemeMode.dark,
  };
});

Color? _hexToColor(String hex) {
  final clean = hex.replaceFirst('#', '');
  if (clean.length != 6) return null;
  return Color(int.parse('FF$clean', radix: 16));
}
