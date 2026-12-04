import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'renpy_local.dart' show PickledObject, Unpickler, inflateCapped, statementKey;
import 'scanner_service.dart' show readZipEntry;
import 'version_records.dart';

/// How far you are in a version, two ways (#55):
///
/// - **Progress:** where your latest save is, as a share of the way through
///   the version's lines in script order. "Am I ready for the next version?"
/// - **Completion:** the share of the version's lines you've ever read,
///   across every route and replay, from the seen-lines record Ren'Py keeps
///   in `persistent` (`_seen_ever`). "How much is left if I want it all?"
///
/// Both count against the version's record (#44), whose lines carry the
/// same statement IDs Ren'Py uses. Ren'Py only.
class ReadProgress {
  final String version;

  /// Lines (not menu choices) in the version, and how many of them you've read.
  final int total;
  final int read;

  /// Where the latest save is: its share of the way through, and its scene.
  /// Null without a save, or when the save's place can't be found.
  final double? progress;
  final String? scene;

  /// When the latest save was written.
  final DateTime? savedAt;

  /// The furthest any save has got, and its scene: the latest save can be a
  /// replay started from the beginning.
  final double? furthest;
  final String? furthestScene;

  const ReadProgress({
    required this.version,
    required this.total,
    required this.read,
    this.progress,
    this.scene,
    this.savedAt,
    this.furthest,
    this.furthestScene,
  });

  double get completion => total == 0 ? 0 : read / total;
  int get left => total - read;

  /// Far more read than the save's position: the game doesn't run in one
  /// line (a sandbox, or routes the save isn't on), so "percent through"
  /// says little. The page says so rather than show it plainly.
  bool get notLinear => (furthest ?? progress) != null && completion - (furthest ?? progress)! > 0.3;
}

const _maxPersistentBytes = 64 << 20;

/// Statement IDs in the `persistent` files given, merged: Ren'Py keeps one
/// per game in AppData and sometimes one in the game's own saves folder.
Set<String> seenStatements(Iterable<String> persistentFiles) {
  final out = <String>{};
  for (final path in persistentFiles) {
    final f = File(path);
    if (!f.existsSync()) continue;
    try {
      // A real persistent file unpacks to a few MB; a crafted one could be
      // made to fill the memory.
      final raw = inflateCapped(f.readAsBytesSync(), _maxPersistentBytes);
      if (raw == null) continue;
      final obj = Unpickler(raw).load();
      final seen = obj is PickledObject ? obj.attrs['_seen_ever'] : null;
      final keys = seen is Map
          ? seen.keys
          : seen is PickledObject
          ? seen.entries.keys
          : const <Object?>[];
      for (final k in keys) {
        final key = statementKey(k);
        if (key.isNotEmpty) out.add(key);
      }
    } catch (_) {} // a format the reader doesn't know: nothing counted
  }
  return out;
}

/// The statement a save stopped on, as a [statementKey]. Ren'Py saves its
/// rollback log, whose current entry holds the running context and its
/// current statement. Null when it can't be read.
String? saveStatement(File save) {
  try {
    final bytes = readZipEntry(save, 'log');
    if (bytes == null) return null;
    final obj = Unpickler(Uint8List.fromList(bytes)).load();
    return _currentOf(obj);
  } catch (_) {
    return null;
  }
}

String? _currentOf(Object? root) {
  String? fromContext(Object? c) {
    if (c is! PickledObject || !c.cls.endsWith('.Context')) return null;
    final key = statementKey(c.attrs['current']);
    return key.isEmpty ? null : key;
  }

  String? fromRollback(Object? r) => r is PickledObject ? fromContext(r.attrs['context']) : null;

  // Walk the object graph for the rollback log; any context will do if
  // there's none.
  final stack = <Object?>[root];
  final seen = Set<Object>.identity();
  String? anyContext;
  var steps = 0;
  while (stack.isNotEmpty && steps++ < 2000000) {
    final o = stack.removeLast();
    if (o == null || o is String || o is num || o is bool || o is Uint8List) continue;
    if (!seen.add(o)) continue;
    if (o is List) {
      stack.addAll(o);
    } else if (o is Map) {
      stack.addAll(o.values);
    } else if (o is PickledObject) {
      if (o.cls.endsWith('.RollbackLog')) {
        final a = o.attrs;
        final current = fromRollback(a['current']);
        if (current != null) return current;
        final log = a['log'];
        final entries = log is List
            ? log
            : log is PickledObject
            ? log.items
            : const <Object?>[];
        for (final r in entries.reversed) {
          final k = fromRollback(r);
          if (k != null) return k;
        }
      }
      anyContext ??= fromContext(o);
      stack
        ..addAll(o.args)
        ..addAll(o.attrs.values)
        ..addAll(o.items)
        ..addAll(o.entries.values);
    }
  }
  return anyContext;
}

/// Counts [record] against the lines [seen] and the latest save's statement
/// [saveKey].
/// [otherSaveKeys] are the other saves' statements, for the furthest.
ReadProgress measureProgress(
  VersionRecord record,
  Set<String> seen, {
  String? saveKey,
  DateTime? savedAt,
  Iterable<String> otherSaveKeys = const [],
}) {
  final lines = [
    for (final l in record.lines)
      if (!l.isChoice) l,
  ];
  final read = lines.where((l) => l.statement.isNotEmpty && seen.contains(l.statement)).length;
  final index = <String, int>{};
  for (final (i, l) in lines.indexed) {
    if (l.statement.isNotEmpty) index.putIfAbsent(l.statement, () => i);
  }
  int? place(String? key) {
    if (key == null || key.isEmpty) return null;
    final at = index[key] ?? _nearest(lines, key);
    return at < 0 ? null : at;
  }

  final at = place(saveKey);
  int? far = at;
  for (final k in otherSaveKeys) {
    final i = place(k);
    if (i != null && (far == null || i > far)) far = i;
  }
  double? share(int? i) => i == null || lines.isEmpty ? null : (i + 1) / lines.length;
  return ReadProgress(
    version: record.version,
    total: lines.length,
    read: read,
    progress: share(at),
    scene: at == null ? null : lines[at].scene,
    savedAt: savedAt,
    furthest: share(far),
    furthestScene: far == null ? null : lines[far].scene,
  );
}

/// The save stopped on a statement that isn't a line (a menu, a pause, a
/// label): the last line before it from the same script file and the same
/// compile (serial numbers only run in order within one), or, for a label
/// name, that scene's first line. -1 when neither.
int _nearest(List<RecordLine> lines, String key) {
  final parts = key.split('|');
  if (parts.length < 3) return lines.indexWhere((l) => l.scene == key);
  final file = parts.first, stamp = parts[1], serial = int.tryParse(parts.last);
  if (serial == null) return -1;
  var best = -1, bestSerial = -1;
  for (final (i, l) in lines.indexed) {
    final lp = l.statement.split('|');
    if (lp.length < 3 || lp.first != file || lp[1] != stamp) continue;
    final s = int.tryParse(lp.last);
    if (s != null && s <= serial && s > bestSerial) {
      best = i;
      bestSerial = s;
    }
  }
  return best;
}

/// The `.save` files in [folders], newest first.
List<(File, DateTime)> savesNewestFirst(Iterable<String> folders) {
  final out = <(File, DateTime)>[];
  for (final folder in folders) {
    try {
      for (final e in Directory(folder).listSync()) {
        if (e is File && e.path.endsWith('.save')) out.add((e, e.lastModifiedSync()));
      }
    } catch (_) {}
  }
  out.sort((a, b) => b.$2.compareTo(a.$2));
  return out;
}

/// The newest `.save` in [folders], with its time.
(File, DateTime)? latestSave(Iterable<String> folders) => savesNewestFirst(folders).firstOrNull;

/// How many saves are read for the furthest: each takes a moment.
const _savesRead = 30;

/// Progress for one version: its record, the `persistent` files and saves in
/// [saveFolders]. Null without a record.
ReadProgress? versionProgress({required String recordFile, required List<String> saveFolders}) {
  final record = VersionRecord.read(recordFile);
  if (record == null || record.lines.isEmpty) return null;
  final seen = seenStatements([for (final f in saveFolders) p.join(f, 'persistent')]);
  final saves = savesNewestFirst(saveFolders).take(_savesRead).toList();
  final keys = [for (final s in saves) saveStatement(s.$1)];
  return measureProgress(
    record,
    seen,
    saveKey: keys.firstOrNull,
    savedAt: saves.firstOrNull?.$2,
    otherSaveKeys: keys.skip(1).whereType<String>(),
  );
}
