import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/folder_reach.dart';
import '../services/old_versions.dart';
import '../services/scanner_service.dart' show compareVersionStrings;
import 'library_provider.dart';
import 'settings_provider.dart';

/// A game's kept downloads (#24) with each one's size, newest version first.
/// Read in the background: they live in each library folder, and one on a
/// network share that's off must not freeze the game page (#62). A folder
/// that doesn't answer is skipped. Read again after each library scan.
final keptDownloadsProvider = FutureProvider.family<List<(KeptDownload, int)>, String>((ref, baseKey) async {
  final dirs = ref.watch(libraryDirsProvider);
  ref.watch(libraryProvider.select((s) => s.groups));
  final out = <(KeptDownload, int)>[];
  for (final dir in dirs) {
    try {
      out.addAll(await _keptIn(baseKey, dir));
    } catch (_) {
      // Offline or unreadable: nothing from this folder for now.
    }
  }
  out.sort((a, b) => compareVersionStrings(b.$1.version, a.$1.version));
  return out;
});

// Top-level, so only the two strings go to the background isolate.
Future<List<(KeptDownload, int)>> _keptIn(String baseKey, String dir) =>
    FolderReach.run(dir, () => _withSizes(baseKey, dir));

List<(KeptDownload, int)> _withSizes(String baseKey, String dir) =>
    [for (final k in keptDownloads(baseKey, [dir])) (k, File(k.file).lengthSync())];
