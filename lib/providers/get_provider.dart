import '../models/feed_item.dart';
import '../models/game_group.dart';
import '../models/game_status.dart' show isClearlyNewer;
import '../models/game_version.dart';
import '../services/archive_cards.dart';
import '../services/chapters.dart' show chapterOf, versionChapter;
import '../services/folder_reach.dart';
import '../services/old_versions.dart';
import '../services/update_check_service.dart' show UpdateCheckService;
import '../utils/formatters.dart';
import '../widgets/game/game_actions.dart' show siteName;
import 'downloads_provider.dart';
import 'game_details_provider.dart';
import 'release_history_provider.dart';
import 'settings_provider.dart';
import 'thread_provider.dart';
import 'update_provider.dart';

// Getting a game: what the PC's Get sheet and the phone's (#82) both go by.

/// Why a download can't start, or null when it can: online, with a library
/// folder that's reachable.
Future<String?> whyNoDownload(Reader read) async {
  final settings = read(settingsProvider);
  if (settings.lockdown) return 'Go online to download. Lockdown is on.';
  if (settings.libraryDir.isEmpty) return 'Choose a library folder in Settings first.';
  // Downloads go to the first folder. If its drive is unplugged or its
  // network share is off, say so rather than quietly saving somewhere else.
  // Asked in the background with a time limit: an offline share would
  // otherwise freeze the window while Windows waits on it (#62).
  if (!await FolderReach.exists(settings.libraryDir)) {
    return "Downloads go to ${settings.libraryDir}, which isn't reachable. "
        "Connect that drive or turn on the computer it's on, or move another folder to the top in Settings → General.";
  }
  return null;
}

/// The version each site has, as far as the app knows without asking: the
/// newest release the Feed's history saw in that site's thread, and for
/// F95Zone also its daily version check. A site with nothing known is left
/// out.
Map<String, String> siteVersions(List<ThreadSource> sources, Reader read) {
  final history = read(releaseHistoryProvider).history;
  final check = read(updateCheckProvider);
  final out = <String, String>{};
  for (final s in sources) {
    final id = UpdateCheckService.threadId(s.url);
    if (id == null) continue;
    var best = s.source == 'f95zone' ? check.f95Versions[id] : null;
    final seen = check.threadVersions['${s.source}:$id'];
    if (seen != null && (best == null || isClearlyNewer(seen, best))) best = seen;
    for (final e in history.forThread(s.source, id)) {
      if (e.version.isNotEmpty && (best == null || isClearlyNewer(e.version, best))) best = e.version;
    }
    if (best != null) out[s.source] = best;
  }
  return out;
}

/// The newest of [versions], or null when there are none.
String? newestOf(Iterable<String> versions) {
  String? best;
  for (final v in versions) {
    if (best == null || isClearlyNewer(v, best)) best = v;
  }
  return best;
}

/// A site that has the newest version known, so an update isn't got from a
/// site that doesn't have it yet.
ThreadSource bestSource(List<ThreadSource> sources, Map<String, String> versions) {
  final newest = newestOf(versions.values);
  if (newest == null) return sources.first;
  return sources.firstWhere(
    (s) => versions[s.source] != null && !isClearlyNewer(newest, versions[s.source]!),
    orElse: () => sources.first,
  );
}

/// A site's name with the version it has, when known.
String siteChoice(ThreadSource s, Map<String, String> versions) =>
    versions[s.source] == null ? siteName(s.source) : '${siteName(s.source)}  ${fmtVersion(versions[s.source]!)}';

/// Says when the chosen site doesn't have the newest version another site
/// has ([warn]), or which sites are still behind it. Null when they agree.
({String text, bool warn})? behindNote(ThreadSource chosen, List<ThreadSource> sources, Map<String, String> versions) {
  final newest = newestOf(versions.values);
  if (newest == null) return null;
  final mine = versions[chosen.source];
  final ahead = [
    for (final s in sources)
      if (versions[s.source] case final v? when !isClearlyNewer(newest, v)) siteName(s.source),
  ];
  if (mine != null && isClearlyNewer(newest, mine)) {
    return (
      text: '${siteName(chosen.source)} still has ${fmtVersion(mine)}. ${fmtVersion(newest)} is on ${ahead.join(' and ')}.',
      warn: true,
    );
  }
  if (ahead.length >= versions.length) return null;
  final behind = [
    for (final s in sources)
      if (versions[s.source] case final v? when isClearlyNewer(newest, v)) '${siteName(s.source)} (${fmtVersion(v)})',
  ];
  return (
    text: 'Only ${ahead.join(' and ')} ${ahead.length == 1 ? 'has' : 'have'} ${fmtVersion(newest)} so far. Behind: ${behind.join(', ')}.',
    warn: false,
  );
}

/// Whether [version] is a different chapter from the installed one (#28): it
/// may be a separate game, so the installed one is kept.
bool isOtherChapter(String version, GameVersion? installed) {
  final next = chapterOf(version)?.$1, have = installed == null ? null : versionChapter(installed);
  return next != null && have != null && next != have;
}

/// What to do with the installed version once the new one is in.
enum OldVersion {
  keep,
  remove,

  /// Removed, with its download put aside (#24).
  removeKeepDownload,
}

/// The choices for [group]'s installed version, as they read.
List<(OldVersion, String)> oldVersionChoices(GameGroup group, GameVersion installed) {
  final v = fmtVersion(installed.versionStr);
  return [
    (OldVersion.keep, 'Keep $v too'),
    (OldVersion.remove, 'Remove $v'),
    if (archiveForVersion(group, installed) != null) (OldVersion.removeKeepDownload, 'Remove $v, keep its download'),
  ];
}

String otherChapterNote(GameVersion installed) =>
    'This looks like a different chapter from ${fmtVersion(installed.versionStr)}. Games that ship each chapter '
    'separately often need the earlier chapter and its saves, so it stays unless you choose otherwise.';

const oldVersionHelp =
    'Removing it deletes that folder once the new version is in. Its saves move to the new version first '
    "for Ren'Py, which also keeps them in AppData, and for engines whose save folders the app knows; "
    "other games' saves inside the folder go with it. Keeping its download puts the archive aside, so "
    'the game page can restore that version later.';

const getFooter = 'The file goes to your library folder, then Pathfinder extracts it and adds it to your library.';

const noLinksNote = "Pathfinder couldn't read the links in this thread. You can get them from the thread itself.";

/// Everything a download needs to land as [title]'s. [isGame] is false for
/// extras like a walkthrough, which aren't the game.
DownloadIntent getIntent({
  required String title,
  required String version,
  required ThreadSource source,
  required Map<String, String> versions,
  required OldVersion old,
  RawFeedItem? item,
  GameGroup? group,
  ThreadInfo? thread,
  bool isGame = true,
}) {
  final installed = group?.latestVersion;
  // A site that's still behind gives its own version, not the newest one.
  final said = thread?.details.version ?? '';
  final onSite = said.isNotEmpty ? said : versions[source.source] ?? '';
  final got = onSite.isNotEmpty && isClearlyNewer(version, onSite) ? onSite : version;
  return DownloadIntent(
    title: title,
    cover: item?.coverUrl ?? '',
    version: got,
    baseKey: group?.baseKey,
    replaceFolder: old == OldVersion.keep ? null : installed?.folderPath.path,
    keepArchive: old == OldVersion.removeKeepDownload && installed != null && group != null
        ? archiveForVersion(group, installed)
        : null,
    keepVersion: installed?.versionStr ?? '',
    card: !isGame
        ? null
        : ArchiveCardDraft.build(
            title: group?.effectiveTitle ?? title,
            version: got,
            source: source.source,
            threadUrl: source.url,
            nameHint: group?.displayName ?? '',
            item: item,
            details: thread?.details,
          ),
  );
}
