import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'game_detect.dart';

/// Turning an extraction into one tidy game folder in the library (#68).
///
/// An archive is unpacked into a hidden staging folder next to it
/// (`.vnp-extract-…`, skipped by the library scan). Whatever layout the
/// uploader used, the result should be one folder with the game directly in
/// it:
///
/// - Wrapper folders are lifted out, as many levels as there are, so
///   `Game/Game-pc/…` doesn't stay two levels deep. A folder that is a game
///   itself is never opened further.
/// - Text files beside a wrapper (`readme.txt`, a `.url` to the developer's
///   page) don't stop that: they're carried into the game folder.
/// - Junk (`__MACOSX`, `Thumbs.db`, `desktop.ini`, `.DS_Store`) is dropped.
/// - When what's left is a single archive (a Ren'Py build zipped again, often
///   behind a password), that one is extracted too, as part of the same job.

/// Files and folders that never belong in a game folder.
bool isExtractionJunk(String name) =>
    const {'__macosx', '.ds_store', 'thumbs.db', 'desktop.ini'}.contains(name.toLowerCase());

/// Files that may sit beside a wrapper folder without being part of the game:
/// notes, links and documents. Programs, libraries and web pages are not in
/// this list, so `Game.exe` + `Game_Data/` is never taken for a wrapper.
bool isSideFile(String name) =>
    const {'.txt', '.md', '.nfo', '.url', '.rtf', '.pdf'}.contains(p.extension(name).toLowerCase());

/// Archives that can hold the game a second time.
bool isInnerArchive(String name) => const {'.zip', '.rar', '.7z'}.contains(p.extension(name).toLowerCase());

/// How a staging folder becomes a game folder.
class PlacementPlan {
  /// The folder whose contents become the game folder: the staging folder
  /// itself, or a folder inside it.
  final String root;

  /// Side files found above [root], to carry into the game folder.
  final List<String> extras;

  /// Junk at the top levels, removed before anything moves.
  final List<String> junk;

  /// The folder names lifted out, outermost first. Used for naming.
  final List<String> lifted;

  const PlacementPlan({required this.root, this.extras = const [], this.junk = const [], this.lifted = const []});

  /// The name of the innermost folder that was lifted out, if any.
  String? get innerFolder => lifted.isEmpty ? null : lifted.last;
}

/// How many wrapper levels are lifted at most.
const _maxLift = 4;

/// Works out where the game is inside [staging]. Only reads.
PlacementPlan planPlacement(String staging) {
  var root = staging;
  final extras = <String>[];
  final junk = <String>[];
  final lifted = <String>[];
  for (var level = 0; level <= _maxLift; level++) {
    final entries = Directory(root).listSync(followLinks: false);
    final dirs = <Directory>[];
    final side = <String>[];
    var other = false;
    for (final e in entries) {
      final name = p.basename(e.path);
      if (isExtractionJunk(name)) {
        junk.add(e.path);
      } else if (e is Directory) {
        dirs.add(e);
      } else if (e is File && isSideFile(name)) {
        side.add(e.path);
      } else {
        other = true;
      }
    }
    // Lift only a lone folder with nothing but notes beside it, and only when
    // this level isn't a game already (a Ren'Py game is game/ plus files, a
    // patch can be game/ alone).
    if (level == _maxLift || other || dirs.length != 1 || detectEngine(Directory(root)) != null) break;
    extras.addAll(side);
    root = dirs.single.path;
    lifted.add(p.basename(root));
  }
  return PlacementPlan(root: root, extras: extras, junk: junk, lifted: lifted);
}

/// The archive to extract next, when [plan]'s game folder holds nothing but
/// one archive (plus notes and junk).
String? innerArchiveOf(PlacementPlan plan) {
  String? archive;
  for (final e in Directory(plan.root).listSync(followLinks: false)) {
    final name = p.basename(e.path);
    if (isExtractionJunk(name) || (e is File && isSideFile(name))) continue;
    if (e is! File || !isInnerArchive(name) || archive != null) return null;
    archive = e.path;
  }
  return archive;
}

/// The folder in [parent] to place an extraction named [name] in. The folder
/// it went to before ([previous]) is reused, so extracting again updates it;
/// any other existing folder is left alone and the new one gets "-dupN".
String chooseTarget(String parent, String name, {String? previous}) {
  final target = p.join(parent, name);
  if (!Directory(target).existsSync() || (previous != null && p.equals(target, previous))) return target;
  var n = 2;
  while (Directory(p.join(parent, '$name-dup$n')).existsSync()) {
    n++;
  }
  return p.join(parent, '$name-dup$n');
}

/// Moves the game out of [staging] into [target] as [plan] says, then removes
/// the staging folder. An existing [target] (an earlier extraction of the
/// same archive) is updated in place: files are replaced, nothing else in it
/// is removed. Same drive, so everything is a rename.
void applyPlacement(String staging, PlacementPlan plan, String target) {
  for (final j in plan.junk) {
    final e = FileSystemEntity.typeSync(j, followLinks: false);
    if (e == FileSystemEntityType.directory) {
      Directory(j).deleteSync(recursive: true);
    } else if (e != FileSystemEntityType.notFound) {
      File(j).deleteSync();
    }
  }
  // A `.vnpf` folder that came inside the archive isn't ours: it could carry
  // links, launch options or a program to run. The app's own data for the
  // game is written after placing, never taken from a download.
  final shipped = p.join(plan.root, '.vnpf');
  switch (FileSystemEntity.typeSync(shipped, followLinks: false)) {
    case FileSystemEntityType.directory:
      Directory(shipped).deleteSync(recursive: true);
    case FileSystemEntityType.link:
      Link(shipped).deleteSync();
    case FileSystemEntityType.notFound:
      break;
    default:
      File(shipped).deleteSync();
  }
  final merging = Directory(target).existsSync();
  if (merging) {
    _mergeInto(plan.root, target);
  } else if (p.equals(plan.root, staging)) {
    Directory(staging).renameSync(target);
  } else {
    Directory(plan.root).renameSync(target);
  }
  for (final extra in plan.extras) {
    var dest = p.join(target, p.basename(extra));
    if (File(dest).existsSync()) {
      if (merging) {
        File(dest).deleteSync();
      } else {
        dest = _freeName(dest); // the game's own readme keeps its name
      }
    }
    File(extra).renameSync(dest);
  }
  if (Directory(staging).existsSync()) Directory(staging).deleteSync(recursive: true);
}

/// Moves every file under [from] into [to], keeping relative paths and
/// replacing files that already exist.
void _mergeInto(String from, String to) {
  for (final f in Directory(from).listSync(recursive: true, followLinks: false).whereType<File>()) {
    final dest = File(p.join(to, p.relative(f.path, from: from)));
    dest.parent.createSync(recursive: true);
    if (dest.existsSync()) dest.deleteSync();
    f.renameSync(dest.path);
  }
}

/// `readme (2).txt` for `readme.txt`, the first that's free.
String _freeName(String path) {
  final dir = p.dirname(path), stem = p.basenameWithoutExtension(path), ext = p.extension(path);
  var n = 2;
  while (FileSystemEntity.typeSync(p.join(dir, '$stem ($n)$ext')) != FileSystemEntityType.notFound) {
    n++;
  }
  return p.join(dir, '$stem ($n)$ext');
}

/// A fresh hidden folder in [parent] (same drive as the archive, so the
/// result moves into place with a rename). The library scan skips
/// dot-folders.
Directory newStagingDir(String parent) {
  final dir = Directory(p.join(parent, '.vnp-extract-${DateTime.now().microsecondsSinceEpoch}'));
  dir.createSync(recursive: true);
  return dir;
}

/// Unpacks [archive] (using [unpack], which fills an empty folder and owns
/// any password prompts) and places the game next to it. An archive inside
/// the archive is extracted too, up to [maxNested] levels; the inner archive
/// goes away with the staging folder, and notes from the outer level are
/// carried along. [nameFor] gets the name hints (the folder lifted out, else
/// the inner archive's name) and returns the folder name; [previous] is
/// where this archive was extracted before. Returns the game folder's path.
///
/// Staging folders are removed on failure or cancel; nothing outside them is
/// touched until the game is moved into place.
Future<String> extractAndPlace(
  String archive, {
  required Future<void> Function(String archive, String dest) unpack,
  required String Function(String? innerName) nameFor,
  String? previous,
  int maxNested = 2,
}) async {
  final parent = p.dirname(archive);
  final stagings = <Directory>[];
  try {
    var staging = newStagingDir(parent);
    stagings.add(staging);
    await unpack(archive, staging.path);
    var plan = await Isolate.run(() => planPlacement(staging.path));
    String? innerName = plan.innerFolder;
    final carried = <String>[];
    for (var depth = 0; depth < maxNested; depth++) {
      final inner = innerArchiveOf(plan);
      if (inner == null) break;
      final next = newStagingDir(parent);
      stagings.add(next);
      await unpack(inner, next.path);
      // Notes from this level travel with the game.
      carried
        ..addAll(plan.extras)
        ..addAll(Directory(plan.root)
            .listSync(followLinks: false)
            .whereType<File>()
            .where((f) => isSideFile(p.basename(f.path)))
            .map((f) => f.path));
      final from = plan.innerFolder ?? p.basenameWithoutExtension(inner);
      staging = next;
      plan = await Isolate.run(() => planPlacement(next.path));
      innerName = plan.innerFolder ?? from;
    }
    final name = nameFor(innerName);
    final target = chooseTarget(parent, name, previous: previous);
    final finalPlan = PlacementPlan(
      root: plan.root,
      extras: [...carried, ...plan.extras],
      junk: plan.junk,
      lifted: plan.lifted,
    );
    final finalStaging = staging.path;
    await Isolate.run(() => applyPlacement(finalStaging, finalPlan, target));
    return target;
  } finally {
    for (final s in stagings) {
      if (s.existsSync()) await Isolate.run(() => s.deleteSync(recursive: true));
    }
  }
}
