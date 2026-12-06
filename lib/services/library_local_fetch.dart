import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'game_layers.dart';
import 'renpy_local.dart';

/// Local fetch over the whole library (#48): what to fill in for one game,
/// writing it with a copy of what it replaces, and putting that copy back.
///
/// Not in the app until Local fetch can be trusted to change a library
/// without a look at each game; see [libraryLocalFetchReady].

/// Flip to true once the owner trusts Local fetch's results. Until then the
/// whole-library run shows only in development builds.
const libraryLocalFetchReady = false;

/// What a run fills in for one game.
class LocalFill {
  final String? title;
  final String? version;
  final bool cover;
  const LocalFill({this.title, this.version, this.cover = false});

  bool get isEmpty => title == null && version == null && !cover;

  /// "title, version, cover", for the summary.
  List<String> get fields => [if (title != null) 'title', if (version != null) 'version', if (cover) 'cover'];
}

/// What to fill in from [info]. By default only what's missing: a game that
/// has a title, version or cover keeps it. [replace] replaces those too.
/// The folder's own version always wins, as in per-game Local fetch, so a
/// version is only used when the folder name has none.
LocalFill planFill(
  LocalGameInfo info, {
  required String title,
  required String localVersion,
  required String folderVersion,
  required bool hasCover,
  bool replace = false,
}) {
  final t = info.title?.trim();
  final v = info.version?.trim();
  return LocalFill(
    title: t != null && t.isNotEmpty && t != title && (replace || title.isEmpty) ? t : null,
    version: v != null && v.isNotEmpty && folderVersion.isEmpty && v != localVersion && (replace || localVersion.isEmpty) ? v : null,
    cover: info.cover != null && (replace || !hasCover),
  );
}

/// One game a run changed.
class FillChange {
  final String folder;
  final String name;
  final List<String> fields;

  /// Where the files it replaced were copied to.
  final String backup;
  bool undone;
  FillChange({required this.folder, required this.name, required this.fields, required this.backup, this.undone = false});

  Map<String, dynamic> toJson() => {'folder': folder, 'name': name, 'fields': fields, 'backup': backup, 'undone': undone};
  factory FillChange.fromJson(Map<String, dynamic> j) => FillChange(
    folder: j['folder'] as String? ?? '',
    name: j['name'] as String? ?? '',
    fields: [for (final f in j['fields'] as List? ?? const []) '$f'],
    backup: j['backup'] as String? ?? '',
    undone: j['undone'] as bool? ?? false,
  );
}

const _vnpf = '.vnpf';
const _metadata = 'metadata.json';

/// Whether [folder]'s game was fetched online (it has a source page). A run
/// skips those without opening the game: what came from the site is kept,
/// even with "Also replace".
bool fetchedOnline(String folder) {
  final f = File(p.join(folder, _vnpf, _metadata));
  if (!f.existsSync()) return false;
  try {
    final meta = jsonDecode(f.readAsStringSync());
    return meta is Map && (meta['source_url'] as String? ?? '').trim().isNotEmpty;
  } catch (_) {
    return false;
  }
}

/// The files a fill can change, in a game's local layer.
bool _touched(String name) {
  final n = name.toLowerCase();
  return n == _metadata || n == 'icon.png' || n.startsWith('cover.');
}

/// Reads [folder] (a Ren'Py version) and fills its local layer (see
/// game_layers.dart) with what [planFill] allows, first copying that layer
/// into [backupDir]. Only the local layer is written: what an online fetch
/// or a hand edit put there is never touched, and shows over it unless the
/// View menu says otherwise. Null when it read nothing useful or the layer
/// already says the same: such a game isn't touched. [replace] also
/// replaces what an earlier fill put in the layer.
FillChange? fillOne(String folder,
        {required String name, required String folderVersion, required String backupDir, bool replace = false, LayerView? view}) =>
    readAndFill(folder, name: name, folderVersion: folderVersion, backupDir: backupDir, replace: replace, view: view).change;

/// [fillOne], giving up on a game that takes longer than [timeLimit] to
/// read: that game is left to look up by hand ([timedOut]).
({FillChange? change, bool timedOut}) readAndFill(String folder,
    {required String name,
    required String folderVersion,
    required String backupDir,
    bool replace = false,
    Duration? timeLimit,
    LayerView? view}) {
  final info = localFetch(Directory(folder), timeLimit: timeLimit);
  if (info.timedOut) return (change: null, timedOut: true);
  return (
    change: _fill(folder, info, name: name, folderVersion: folderVersion, backupDir: backupDir, replace: replace, view: view),
    timedOut: false
  );
}

FillChange? _fill(String folder, LocalGameInfo info,
    {required String name, required String folderVersion, required String backupDir, required bool replace, LayerView? view}) {
  if (info.isEmpty) return null;
  final game = Directory(folder);
  ensureLayers(game);
  final dir = layerDir(game, layerLocal);
  final meta = loadLayer(game, layerLocal);
  final hasCover = dir.existsSync() && dir.listSync().any((f) => p.basename(f.path).toLowerCase().startsWith('cover.'));
  final fill = planFill(
    info,
    title: meta['title'] as String? ?? '',
    localVersion: meta['local_version'] as String? ?? '',
    folderVersion: folderVersion,
    hasCover: hasCover,
    replace: replace,
  );
  if (fill.isEmpty) return null;

  // The copy first: the layer as it was, and a list of what was there.
  final backup = Directory(backupDir)..createSync(recursive: true);
  final had = <String>[];
  if (dir.existsSync()) {
    for (final f in dir.listSync().whereType<File>()) {
      final n = p.basename(f.path);
      if (!_touched(n)) continue;
      f.copySync(p.join(backup.path, n));
      had.add(n);
    }
  }
  File(p.join(backup.path, 'had.json')).writeAsStringSync(jsonEncode({'folder': folder, 'layer': layerLocal, 'files': had}));

  dir.createSync(recursive: true);
  if (fill.title != null) meta['title'] = fill.title;
  if (fill.version != null) meta['local_version'] = fill.version;
  meta['local_fetched'] = DateTime.now().toIso8601String();
  if (fill.cover && info.icon != null) File(p.join(dir.path, 'icon.png')).writeAsBytesSync(info.icon!);
  if (fill.cover) setLayerCover(game, layerLocal, info.cover, ext: info.coverExt, view: view);
  saveLayer(game, layerLocal, meta, view: view);
  return FillChange(folder: folder, name: name, fields: fill.fields, backup: backup.path);
}

/// Puts back what [change] replaced: the local layer as it was, and what's
/// shown rebuilt. Throws when the copy is gone.
void undoFill(FillChange change, {LayerView? view}) {
  final had = File(p.join(change.backup, 'had.json'));
  if (!had.existsSync()) throw const FileSystemException('The copy of what it replaced is gone');
  final files = [for (final f in (jsonDecode(had.readAsStringSync()) as Map)['files'] as List) '$f'];
  final game = Directory(change.folder);
  final dir = layerDir(game, layerLocal);
  if (dir.existsSync()) {
    for (final f in dir.listSync().whereType<File>()) {
      if (_touched(p.basename(f.path))) f.deleteSync();
    }
  }
  if (files.isNotEmpty) dir.createSync(recursive: true);
  for (final n in files) {
    File(p.join(change.backup, n)).copySync(p.join(dir.path, n));
  }
  showLayers(game, view ?? LayerView.current);
  change.undone = true;
}

/// A run's record, kept with its copies so undo works after a restart.
void saveRunLog(String runDir, List<FillChange> changes, {required bool replace}) {
  Directory(runDir).createSync(recursive: true);
  File(p.join(runDir, 'run.json')).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({'replace': replace, 'changes': [for (final c in changes) c.toJson()]}),
  );
}

/// The newest run in [root], or null.
(String, List<FillChange>)? lastRun(String root) {
  final dir = Directory(root);
  if (!dir.existsSync()) return null;
  final runs = dir.listSync().whereType<Directory>().where((d) => File(p.join(d.path, 'run.json')).existsSync()).toList()
    ..sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
  if (runs.isEmpty) return null;
  try {
    final j = jsonDecode(File(p.join(runs.first.path, 'run.json')).readAsStringSync()) as Map;
    return (runs.first.path, [for (final c in j['changes'] as List) FillChange.fromJson(Map<String, dynamic>.from(c as Map))]);
  } catch (_) {
    return null;
  }
}

/// The games a run has already read, by folder, so the next run reads only
/// new ones: 'read', or 'timed out' for a game that took too long.
Map<String, String> loadReadGames(String root) {
  try {
    final m = jsonDecode(File(p.join(root, 'read.json')).readAsStringSync());
    return {for (final e in (m as Map).entries) '${e.key}': '${e.value}'};
  } catch (_) {
    return {};
  }
}

void saveReadGames(String root, Map<String, String> read) {
  try {
    Directory(root).createSync(recursive: true);
    File(p.join(root, 'read.json')).writeAsStringSync(jsonEncode(read));
  } catch (_) {}
}
