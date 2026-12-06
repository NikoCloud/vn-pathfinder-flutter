import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/game_group.dart';
import '../utils/app_paths.dart';

/// The screenshots you take while playing (#54). Ren'Py saves one when you
/// press S (`screenshot0001.png`) in the game's folder. They stay there while
/// the version is installed; before the app removes a version (an update
/// that replaces it, or merging copies) they're moved to the app's data
/// folder, `screenshots\<game>\`, so they're never lost with it.
///
/// Ren'Py only to start: other engines' screenshot folders come with their
/// support (#14, #26).

/// One screenshot.
class Shot {
  final File file;

  /// The version it was taken in, as far as known.
  final String version;
  final DateTime taken;

  /// Moved out of a removed version into the app's data folder.
  final bool kept;
  const Shot(this.file, {required this.version, required this.taken, this.kept = false});

  String get path => file.path;
  String get name => p.basename(file.path);
}

final _renpyShot = RegExp(r'^screenshot\d+\.(png|jpe?g|webp|bmp)$', caseSensitive: false);

/// A file name Ren'Py gives a screenshot.
bool isGameScreenshot(String name) => _renpyShot.hasMatch(name);

/// The folder a game's kept screenshots live in.
Directory keptFolder(String baseKey) =>
    Directory(appDataPath('screenshots', baseKey.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')));

/// Screenshots in a version folder: its top level and `game/`, where
/// different Ren'Py versions put them.
List<File> screenshotsIn(String folder) {
  final out = <File>[];
  for (final dir in [folder, p.join(folder, 'game')]) {
    try {
      for (final e in Directory(dir).listSync(followLinks: false)) {
        if (e is File && isGameScreenshot(p.basename(e.path))) out.add(e);
      }
    } catch (_) {} // missing or unreadable
  }
  return out;
}

/// All of [g]'s screenshots, newest first: in its installed versions, and
/// those kept from removed ones.
List<Shot> shotsFor(GameGroup g) {
  final out = <Shot>[];
  for (final v in g.versions) {
    for (final f in screenshotsIn(v.folderPath.path)) {
      out.add(Shot(f, version: v.versionStr, taken: _time(f)));
    }
  }
  final kept = keptFolder(g.baseKey);
  if (kept.existsSync()) {
    for (final f in kept.listSync().whereType<File>()) {
      final name = p.basename(f.path);
      final m = RegExp(r'^(.*?) (screenshot\d+.*)$', caseSensitive: false).firstMatch(name);
      out.add(Shot(f, version: m?.group(1) ?? '', taken: _time(f), kept: true));
    }
  }
  out.sort((a, b) => b.taken.compareTo(a.taken));
  return out;
}

DateTime _time(File f) {
  try {
    return f.lastModifiedSync();
  } catch (_) {
    return DateTime(0);
  }
}

/// Moves the screenshots out of [folder] (a version about to be removed) into
/// [baseKey]'s kept folder, named `<version> screenshot0001.png` so the
/// version stays known and versions don't clash. Keeps each file's time.
/// Returns how many were kept.
int keepScreenshots(String folder, {required String baseKey, required String version}) {
  final shots = screenshotsIn(folder);
  if (shots.isEmpty) return 0;
  final dest = keptFolder(baseKey)..createSync(recursive: true);
  final tag = version.isEmpty ? 'unknown' : version.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  for (final f in shots) {
    final time = _time(f);
    var target = File(p.join(dest.path, '$tag ${p.basename(f.path)}'));
    var n = 2;
    while (target.existsSync()) {
      target = File(p.join(dest.path, '$tag ${p.basenameWithoutExtension(f.path)} ($n)${p.extension(f.path)}'));
      n++;
    }
    try {
      f.renameSync(target.path);
    } on FileSystemException {
      f.copySync(target.path); // another drive
      f.deleteSync();
    }
    target.setLastModifiedSync(time);
  }
  return shots.length;
}

/// Copies [files] into [folder], never overwriting: a clash gets " (2)".
/// Returns how many were copied.
int exportShots(List<File> files, String folder) {
  Directory(folder).createSync(recursive: true);
  var count = 0;
  for (final f in files) {
    var target = File(p.join(folder, p.basename(f.path)));
    var n = 2;
    while (target.existsSync()) {
      target = File(p.join(folder, '${p.basenameWithoutExtension(f.path)} ($n)${p.extension(f.path)}'));
      n++;
    }
    f.copySync(target.path);
    count++;
  }
  return count;
}

/// Puts the image itself on the clipboard, to paste into a chat or an editor.
Future<bool> copyImageToClipboard(String path) async {
  // The path goes in an environment variable, never into the script: Windows
  // PowerShell also ends a string at curly quotes (’), which game names have.
  final r = await Process.run(
    'powershell',
    [
      '-NoProfile',
      '-STA',
      '-Command',
      r'Add-Type -AssemblyName System.Windows.Forms; Add-Type -AssemblyName System.Drawing; '
          r'$img = [System.Drawing.Image]::FromFile($env:VNPF_CLIP_PATH); '
          r'[System.Windows.Forms.Clipboard]::SetImage($img); $img.Dispose()',
    ],
    environment: {'VNPF_CLIP_PATH': path},
  );
  return r.exitCode == 0;
}

/// Copies [shot] into the app's data folder as [baseKey]'s card image, so it
/// stays when its version is removed. Returns the copy's path.
String copyAsCardImage(File shot, String baseKey) {
  final dir = Directory(appDataPath('art'))..createSync(recursive: true);
  final safe = baseKey.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
  final target = p.join(dir.path, '$safe-${DateTime.now().millisecondsSinceEpoch}${p.extension(shot.path).toLowerCase()}');
  shot.copySync(target);
  return target;
}
