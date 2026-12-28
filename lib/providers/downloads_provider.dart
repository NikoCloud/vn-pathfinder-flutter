import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../services/browser/app_browser.dart';
import '../models/feed_item.dart';
import '../models/game_group.dart';
import '../services/archive_cards.dart';
import '../services/metadata_service.dart';
import '../services/scraping_service.dart';
import '../services/site_browser.dart';
import 'feed_images_provider.dart';
import 'library_provider.dart';
import 'settings_provider.dart';
import '../services/old_versions.dart';
import '../services/update_record.dart';
import '../services/extraction_log.dart';
import '../services/screenshots.dart';
import '../utils/formatters.dart';
import '../services/safe_remove.dart';
import 'notification_provider.dart';

/// [asking]: a program file, paused until the user says to download it.
enum JobStage { asking, downloading, waiting, extracting, ready, saved, failed }

/// Files that run when opened, not game archives. A site (or an ad on it)
/// can start one by itself, so the dock asks before downloading it.
const programExtensions = {
  '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle', '.bat', '.cmd', '.com', '.ps1', '.vbs', '.vbe',
  '.js', '.jse', '.wsf', '.wsh', '.scr', '.pif', '.lnk', '.url', '.hta', '.cpl', '.reg', '.jar',
  // Disk images open as a drive full of programs; these run or open as apps too.
  '.iso', '.img', '.vhd', '.vhdx', '.appref-ms', '.application', '.chm', '.sct', '.scf', '.py', '.pyw',
};

/// Windows drops dots and spaces at the end of a file name, so "setup.exe."
/// is saved as setup.exe: they're ignored here too.
bool isProgramFile(String path) =>
    programExtensions.contains(p.extension(path.replaceFirst(RegExp(r'[. ]+$'), '')).toLowerCase());

/// A game on its way into the library.
class DownloadJob {
  final int id;
  final String title;
  final String cover;
  final String version;
  final String? baseKey;

  /// Folder to delete once this version is in, when the user asked for that.
  final String? replaceFolder;

  /// The replaced version's archive, kept in the hidden old-versions folder
  /// instead of being lost (#24), with that version's string.
  final String? keepArchive;
  final String keepVersion;
  final JobStage stage;
  final int received;
  final int total;
  final String path;
  final double extractProgress;
  final String message;

  /// How many times the browser has tried. It retries a dropped download by
  /// itself, from where it stopped if the host allows that, or else from zero.
  final int tries;

  /// Shown in the corner dock. Dismissing hides it there; Archive's Downloads
  /// list keeps it until it's cleared.
  final bool docked;

  /// Written by the page itself, as Mega's are. That page has to stay.
  final bool inPage;

  const DownloadJob({
    required this.id,
    required this.title,
    this.cover = '',
    this.version = '',
    this.baseKey,
    this.replaceFolder,
    this.keepArchive,
    this.keepVersion = '',
    this.stage = JobStage.downloading,
    this.received = 0,
    this.total = -1,
    this.path = '',
    this.extractProgress = 0,
    this.message = '',
    this.tries = 1,
    this.docked = true,
    this.inPage = false,
  });

  /// 0 to 1, or null while the size isn't known.
  double? get progress => stage == JobStage.extracting
      ? extractProgress
      : total > 0
          ? (received / total).clamp(0.0, 1.0)
          : null;

  bool get active =>
      stage == JobStage.asking || stage == JobStage.downloading || stage == JobStage.waiting || stage == JobStage.extracting;

  DownloadJob copyWith({
    JobStage? stage,
    int? received,
    int? total,
    String? path,
    double? extractProgress,
    String? message,
    String? baseKey,
    int? tries,
    bool? docked,
  }) =>
      DownloadJob(
        id: id,
        title: title,
        cover: cover,
        version: version,
        baseKey: baseKey ?? this.baseKey,
        replaceFolder: replaceFolder,
        keepArchive: keepArchive,
        keepVersion: keepVersion,
        stage: stage ?? this.stage,
        received: received ?? this.received,
        total: total ?? this.total,
        path: path ?? this.path,
        extractProgress: extractProgress ?? this.extractProgress,
        message: message ?? this.message,
        tries: tries ?? this.tries,
        docked: docked ?? this.docked,
        inPage: inPage,
      );
}

/// Whether the panel or phone page a download came from has done its part. A
/// page that downloads by itself stays in view until it's done or left.
bool pageIsDone(DownloadJob job) => !job.inPage || (job.stage != JobStage.downloading && job.stage != JobStage.failed);

/// How a download is doing, in a few words.
String downloadStatus(DownloadJob job) {
  final version = job.version.isEmpty ? 'It' : fmtVersion(job.version);
  final amount = job.progress == null ? fmtBytes(job.received) : '${(job.progress! * 100).round()}%';
  return switch (job.stage) {
    JobStage.asking => 'This is a program, not a game archive. Download it?',
    JobStage.downloading => job.tries > 1 ? 'Connection dropped. Try ${job.tries}, $amount' : 'Downloading $amount',
    JobStage.waiting => 'Waiting to extract',
    JobStage.extracting => 'Extracting to your library',
    JobStage.ready => '$version is ready to play',
    JobStage.saved => job.message,
    JobStage.failed => job.message,
  };
}

/// The library's game a download is for, once it's installed.
GameGroup? gameOfJob(DownloadJob job, List<GameGroup> groups) {
  final key = feedTitleKey(job.title);
  return groups
      .where((g) => g.versions.isNotEmpty && (g.baseKey == job.baseKey || feedTitleKey(g.effectiveTitle) == key))
      .firstOrNull;
}

/// Where an extraction stands, by archive path. Written by the Archive tab,
/// which owns the extraction queue.
/// Why a download stopped, from WebView2's COREWEBVIEW2_DOWNLOAD_INTERRUPT_REASON.
/// The number stays on the end, so a report says exactly what happened.
String downloadStopMessage(int reason, {int tries = 1}) {
  final why = switch (reason) {
    2 => "the library folder can't be written to",
    3 => 'the disk is full',
    1 || 4 || 5 || 6 || 7 || 8 || 9 || 10 || 11 => "the file couldn't be saved",
    12 || 15 || 16 => 'the connection failed',
    13 => 'the connection timed out',
    14 => 'your connection dropped',
    20 || 22 => 'the host refused it',
    24 => 'the host cut it off',
    17 || 18 || 19 || 21 || 23 || 25 => 'the host stopped sending',
    26 => 'cancelled',
    27 => 'the app closed',
    29 => 'the browser crashed',
    _ => '',
  };
  final after = tries > 1 ? ', after $tries tries' : '';
  return why.isEmpty ? 'Download stopped ($reason)$after' : 'Download stopped: $why ($reason)$after';
}

typedef ExtractionStatus = ({bool running, bool queued, bool done, bool failed, double progress, String? error});

final extractionStatusProvider = StateProvider<Map<String, ExtractionStatus>>((ref) => const {});

/// Bumped when a saved card changes, so the Archive tab reads them again.
final archiveCardsEpochProvider = StateProvider<int>((ref) => 0);

/// Every saved card in every library folder, linked or not.
final archiveCardsProvider = Provider<List<ArchiveCard>>((ref) {
  ref.watch(archiveCardsEpochProvider);
  ref.watch(libraryGroupsProvider);
  return [for (final d in ref.watch(libraryDirsProvider)) ...ArchiveCards.all(d)];
});

/// Archives the Archive tab should unpack as soon as a scan has found them.
final extractRequestsProvider = StateProvider<List<String>>((ref) => const []);

final siteBrowserProvider = ChangeNotifierProvider<SiteBrowser>((ref) => SiteBrowser());

/// The one a phone downloads with (#82): its page has a window of its own, for
/// remote play to stream. Apart from the PC's, so neither gets in the way of a
/// page or a download the other has open.
final phoneBrowserProvider = ChangeNotifierProvider<SiteBrowser>((ref) => SiteBrowser());

/// Files still arriving, as canonical paths. They carry their final name from
/// the start, so nothing should treat one as a finished archive.
final downloadingPathsProvider = Provider<Set<String>>((ref) {
  final paths = ref.watch(downloadsProvider.select((jobs) =>
      jobs.where((j) => j.stage == JobStage.downloading).map((j) => p.canonicalize(j.path)).join('\n')));
  return paths.isEmpty ? const {} : paths.split('\n').toSet();
});

/// What the next download in the browser is for: set when the Get sheet opens
/// a link, read when a download starts.
class DownloadIntent {
  final String title;
  final String cover;
  final String version;
  final String? baseKey;
  final String? replaceFolder;
  final String? keepArchive;
  final String keepVersion;

  /// What to save beside the file. Null for anything that isn't the game
  /// itself, like a walkthrough or a mod from the same thread.
  final ArchiveCardDraft? card;
  const DownloadIntent({
    required this.title,
    this.cover = '',
    this.version = '',
    this.baseKey,
    this.replaceFolder,
    this.keepArchive,
    this.keepVersion = '',
    this.card,
  });
}

/// One of the browsers downloads come from.
class _Lane {
  final SiteBrowser Function() browser;
  _Lane(this.browser);

  DownloadIntent? intent;

  /// Its page is on screen.
  bool open = false;

  /// The browser numbers its downloads from 1 again every time it's
  /// recreated, so a new download can share a number with a finished one.
  /// Each download gets its own number for the session instead, and the
  /// browser's numbers are translated to it while the download runs.
  final jobOf = <int, int>{};
}

class DownloadsNotifier extends StateNotifier<List<DownloadJob>> {
  final Ref _ref;
  late final _pc = _Lane(() => _ref.read(siteBrowserProvider));
  late final _phone = _Lane(() => _ref.read(phoneBrowserProvider));
  final _subs = <StreamSubscription>[];

  /// What the next download from the PC's panel is.
  set intent(DownloadIntent? i) => _pc.intent = i;

  /// Cards saved for downloads in progress, by download.
  final _cards = <int, ArchiveCard>{};

  int _nextJobId = 1;

  DownloadsNotifier(this._ref, {Stream<BrowserDownload>? downloads}) : super(const []) {
    _subs.add((downloads ?? _pc.browser().downloads).listen((d) => _onDownload(_pc, d)));
    _subs.add(_phone.browser().downloads.listen((d) => _onDownload(_phone, d)));
    for (final lane in [_pc, _phone]) {
      lane.browser().onIdle = () => _releaseBrowser(lane);
    }
    _ref.listen(extractionStatusProvider, (_, next) => _onExtraction(next));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _update(int id, DownloadJob Function(DownloadJob) change) {
    state = [for (final j in state) j.id == id ? change(j) : j];
  }

  void _onDownload(_Lane lane, BrowserDownload d) {
    if (d.state == BrowserDownloadState.started) {
      lane.jobOf[d.id] = _nextJobId++;
    }
    final id = lane.jobOf[d.id];
    if (id == null) return; // not one this dock saw start
    if (d.state == BrowserDownloadState.completed || d.state == BrowserDownloadState.interrupted) {
      lane.jobOf.remove(d.id);
    }
    switch (d.state) {
      case BrowserDownloadState.started:
        final i = lane.intent;
        final asking = isProgramFile(d.path);
        if (asking) lane.browser().pauseDownload(d.id);
        state = [
          ...state,
          DownloadJob(
            id: id,
            title: i?.title ?? p.basename(d.path),
            cover: i?.cover ?? '',
            version: i?.version ?? '',
            baseKey: i?.baseKey,
            replaceFolder: i?.replaceFolder,
            keepArchive: i?.keepArchive,
            keepVersion: i?.keepVersion ?? '',
            total: d.total,
            path: d.path,
            stage: asking ? JobStage.asking : JobStage.downloading,
            inPage: d.id < 0,
          ),
        ];
        final draft = i?.card;
        if (draft != null) _saveCard(id, d, draft);
      case BrowserDownloadState.progress:
        _update(id, (j) => j.copyWith(received: d.received, total: d.total));
      case BrowserDownloadState.restarted:
        _update(id, (j) => j.copyWith(tries: j.tries + 1, received: d.received));
      case BrowserDownloadState.interrupted:
        _update(id, (j) => j.copyWith(stage: JobStage.failed, message: downloadStopMessage(d.reason, tries: j.tries)));
        _cards.remove(id)?.delete();
        _ref.read(archiveCardsEpochProvider.notifier).update((n) => n + 1);
        // One that a page left unfinished by itself is only reported.
        if (d.id >= 0 || d.reason == 26) _discardPartial(d.path);
        _releaseBrowser(lane);
      case BrowserDownloadState.completed:
        _finished(id, d);
        _releaseBrowser(lane);
    }
  }

  /// What a stopped download left is never a usable archive, and the next try
  /// should get the plain file name.
  Future<void> _discardPartial(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('Removing the partial download failed: $e');
    }
    _ref.read(libraryProvider.notifier).scan();
  }

  /// Saves the game's data beside the file. It never gets in the way of the
  /// download: without it, the archive is just a plain row.
  Future<void> _saveCard(int id, BrowserDownload d, ArchiveCardDraft draft) async {
    final library = _ref.read(settingsProvider).libraryDir;
    if (library.isEmpty) return;
    void refresh() => _ref.read(archiveCardsEpochProvider.notifier).update((n) => n + 1);
    try {
      final card = await ArchiveCards.create(library, p.basename(d.path), draft);
      _cards[id] = card;
      refresh();
      if (draft.coverUrl.isEmpty && draft.screenshotUrls.isEmpty) return;
      await WebViewHold.take(_ref);
      try {
        await MetadataService.downloadImages(
          gameFolder: card.folder,
          coverUrl: draft.coverUrl,
          screenshotUrls: draft.screenshotUrls,
          previewUrls: draft.previewUrls,
          scrapingService: _ref.read(scrapingServiceProvider),
        );
      } finally {
        WebViewHold.letGo(_ref);
      }
      refresh();
    } catch (e) {
      debugPrint('Saving the card for ${p.basename(d.path)} failed: $e');
    }
  }

  void _finished(int id, BrowserDownload d) {
    _cards.remove(id);
    // A small program can finish before the pause reaches the browser. It
    // still waits for the answer: Download keeps it, Cancel deletes it.
    if (state.any((j) => j.id == id && j.stage == JobStage.asking)) {
      _doneWhileAsking.add(id);
      _update(id, (j) => j.copyWith(received: d.received, total: d.total, path: d.path));
      return;
    }
    final ext = p.extension(d.path).toLowerCase();
    if (ext != '.zip' && ext != '.rar' && ext != '.7z') {
      _update(id, (j) => j.copyWith(
            stage: JobStage.saved,
            received: d.received,
            total: d.total,
            path: d.path,
            message: 'In your library folder',
          ));
      _ref.read(libraryProvider.notifier).scan();
      return;
    }
    _update(id, (j) => j.copyWith(stage: JobStage.waiting, received: d.received, total: d.total, path: d.path));
    _ref.read(extractRequestsProvider.notifier).update((paths) => [...paths, d.path]);
    _ref.read(libraryProvider.notifier).scan();
  }

  void _onExtraction(Map<String, ExtractionStatus> statuses) {
    for (final job in state.where((j) => j.active && j.path.isNotEmpty)) {
      final s = statuses[job.path];
      if (s == null) continue;
      if (s.failed) {
        _update(job.id, (j) => j.copyWith(stage: JobStage.failed, message: s.error ?? 'Extraction failed'));
      } else if (s.done) {
        _update(job.id, (j) => j.copyWith(stage: JobStage.ready, extractProgress: 1));
        _removeReplaced(job);
      } else if (s.running) {
        _update(job.id, (j) => j.copyWith(stage: JobStage.extracting, extractProgress: s.progress));
      }
    }
  }

  /// The old version goes only after the new one has landed, and only when
  /// the user ticked that on the Get sheet.
  /// Saves only the old folder has move into the new version first, and its
  /// archive goes to the old-versions folder when the user chose to keep it.
  Future<void> _removeReplaced(DownloadJob job) async {
    final folder = job.replaceFolder;
    if (folder == null) return;
    final notes = _ref.read(notificationProvider.notifier);
    final name = p.basename(folder);
    final newFolder = ExtractionLog.folderFor(job.path);
    // The new version landed in the old one's folder (a re-upload with the
    // same file name, say): that folder is the new install now, so it stays.
    if (newFolder == null || !Directory(newFolder).existsSync() || sameFolder(newFolder, folder)) {
      notes.info('Kept $name: the new version is in that folder');
      return;
    }
    // What the old version held, and thumbnails of what the new one dropped
    // or changed, while the old folder is still there to read (#44).
    final key = job.baseKey;
    if (key != null && job.keepVersion.isNotEmpty) {
      await recordBeforeRemoval(
        ud: _ref.read(userDataProvider.notifier),
        baseKey: key,
        oldVersion: job.keepVersion,
        oldFolder: folder,
        newFolder: newFolder,
      );
    }
    try {
      checkNotInUse(folder);
      final hadSaves = savesIn(folder).isNotEmpty;
      carrySaves(folder, newFolder);
      // Screenshots taken in the old version go to the app's data folder (#54).
      if (job.baseKey != null) keepScreenshots(folder, baseKey: job.baseKey!, version: job.keepVersion);
      final baseKey = job.baseKey;
      if (hadSaves && baseKey != null) {
        _ref.read(userDataProvider.notifier).savesCarriedFrom(baseKey, job.keepVersion);
      }
      final archive = job.keepArchive;
      if (archive != null && File(archive).existsSync()) {
        stashArchive(
          archivePath: archive,
          libraryRoot: libraryRootFor(_ref.read(libraryDirsProvider), archive),
          baseKey: job.baseKey ?? '',
          version: job.keepVersion,
          title: job.title,
        );
      }
    } catch (e) {
      // Saves that didn't make it across stay in the old folder.
      debugPrint('Keeping the old version failed: $e');
      notes.error('Kept $name: ${e is FileSystemException ? e.message : e}');
      return;
    }
    Directory(folder).delete(recursive: true).then((_) {
      _ref.read(libraryProvider.notifier).scan();
    }, onError: (e) {
      debugPrint('Removing the old version failed: $e');
      notes.error("Couldn't fully remove $name. Some files may be left in it.");
      _ref.read(libraryProvider.notifier).scan();
    });
  }

  /// Ends a browser nobody looks at once its last download is done. Until
  /// then its page and ads go, where the download can do without them.
  void _releaseBrowser(_Lane lane) {
    if (lane.open) return;
    final browser = lane.browser();
    if (lane.jobOf.isEmpty && !browser.deciding) {
      browser.shutDown();
    } else {
      browser.leave();
    }
  }

  /// Set by the site panel while it's on screen.
  set browserPanelOpen(bool open) => _pc.open = open;

  /// Program files that finished before they could be paused, still waiting
  /// for the user's answer.
  final _doneWhileAsking = <int>{};

  void panelClosed() {
    _pc.open = false;
    _releaseBrowser(_pc);
  }

  /// A phone opened a page to download [i] from.
  void phonePageOpened(DownloadIntent i) {
    _phone.intent = i;
    _phone.open = true;
  }

  /// The phone's page is gone from the screen. Its downloads carry on.
  void phonePageClosed() {
    _phone.open = false;
    _releaseBrowser(_phone);
  }

  /// The browser downloading [job] and its number there.
  (SiteBrowser, int)? _browserOf(DownloadJob job) {
    for (final lane in [_pc, _phone]) {
      for (final e in lane.jobOf.entries) {
        if (e.value == job.id) return (lane.browser(), e.key);
      }
    }
    return null;
  }

  void cancel(DownloadJob job) {
    if (_browserOf(job) case (final browser, final id)?) browser.cancelDownload(id);
  }

  /// The user's answer for a program file: download it after all, or not.
  void answer(DownloadJob job, {required bool download}) {
    if (job.stage != JobStage.asking) return;
    if (_doneWhileAsking.remove(job.id)) {
      if (download) {
        _update(job.id, (j) => j.copyWith(stage: JobStage.saved, message: 'In your library folder'));
        _ref.read(libraryProvider.notifier).scan();
      } else {
        try {
          File(job.path).deleteSync();
        } catch (_) {}
        _update(job.id, (j) => j.copyWith(stage: JobStage.failed, message: 'Not downloaded'));
      }
      return;
    }
    if (!download) return cancel(job);
    if (_browserOf(job) case (final browser, final id)?) browser.resumeDownload(id);
    _update(job.id, (j) => j.copyWith(stage: JobStage.downloading));
  }

  /// Takes it out of the dock. It stays in Archive's Downloads list.
  void dismiss(DownloadJob job) => _update(job.id, (j) => j.copyWith(docked: false));

  /// Forgets everything that's finished, failed or saved.
  void clearFinished() => state = state.where((j) => j.active).toList();
}

final downloadsProvider = StateNotifierProvider<DownloadsNotifier, List<DownloadJob>>(
  (ref) => DownloadsNotifier(ref),
);
