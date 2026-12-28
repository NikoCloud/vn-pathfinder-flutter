import 'dart:io';

import 'package:path/path.dart' as p;

import 'browser/app_browser.dart';

/// Whether an archive has the ending its format gives it: true or false for
/// ZIP and 7z, and for RAR only true, or null when it can't be told.
bool? archiveIsWhole(String path) {
  RandomAccessFile? f;
  try {
    f = File(path).openSync();
    final size = f.lengthSync();
    if (size < 32) return false;
    List<int> read(int at, int count) {
      f!.setPositionSync(at);
      return f.readSync(count);
    }

    switch (p.extension(path).toLowerCase()) {
      case '.zip':
        // The end record, which only a comment can follow.
        final n = size < 65557 ? size : 65557;
        final tail = read(size - n, n);
        for (var i = tail.length - 22; i >= 0; i--) {
          if (tail[i] == 0x50 && tail[i + 1] == 0x4b && tail[i + 2] == 5 && tail[i + 3] == 6) return true;
        }
        return false;
      case '.7z':
        // Its start says where the end is.
        final head = read(0, 32);
        int number(int at) => [for (var i = 7; i >= 0; i--) head[at + i]].fold(0, (n, b) => (n << 8) | b);
        final end = 32 + number(12) + number(20);
        return end > 32 && size >= end;
      default:
        const endings = [
          [0x1d, 0x77, 0x56, 0x51, 0x03, 0x05, 0x04, 0x00],
          [0xc4, 0x3d, 0x7b, 0x00, 0x40, 0x07, 0x00],
        ];
        for (final e in endings) {
          final tail = read(size - e.length, e.length);
          if ([for (var i = 0; i < e.length; i++) tail[i] == e[i]].every((same) => same)) return true;
        }
        return null;
    }
  } catch (_) {
    return null;
  } finally {
    f?.closeSync();
  }
}

class _InPage {
  _InPage(this.id, this.path, this.changed);
  final int id;
  final String path;
  int size = 0;

  /// When it last grew, or the page last had it open.
  DateTime changed;
  int quiet = 0;
}

/// Follows downloads a page writes into [folder] by itself, as Mega's does,
/// which the browser doesn't report (#47).
///
/// While the page writes `Game.zip`, the browser keeps a `Game.zip.crswap`
/// beside it. Mega puts what it has into the real file every so often, so that
/// one can sit unchanged for minutes, a quarter of the way in. Only when the
/// companion is gone and the archive has its ending is it finished.
class InPageDownloads {
  InPageDownloads(this.folder, {required this.report, required this.nextId, required this.reported}) {
    final (archives, companions) = _look();
    _before = {...archives.keys, ...companions.map((c) => c.$1.toLowerCase())};
  }

  final String folder;
  final void Function(BrowserDownload) report;
  final int Function() nextId;

  /// Files the browser reported itself, as normalized lower-case paths.
  final Set<String> reported;

  /// How long an archive without its ending waits before it's given up.
  static const patience = Duration(seconds: 60);

  late final Set<String> _before;
  final _running = <String, _InPage>{};
  final _still = <String, (int, int)>{};

  bool get active => _running.isNotEmpty;
  bool has(int id) => _running.values.any((d) => d.id == id);

  static String _key(String path) => p.normalize(path).toLowerCase();
  static final _companion = RegExp(r'^(.+\.(?:zip|rar|7z))(?:\.\d+| \(\d+\))?\.crswap$', caseSensitive: false);

  /// The folder's archives by key, and companion files with the archive each
  /// belongs to.
  (Map<String, String>, List<(String, String)>) _look() {
    final archives = <String, String>{};
    final companions = <(String, String)>[];
    try {
      for (final f in Directory(folder).listSync().whereType<File>()) {
        if (const {'.zip', '.rar', '.7z'}.contains(p.extension(f.path).toLowerCase())) {
          archives[_key(f.path)] = f.path;
        } else if (_companion.firstMatch(p.basename(f.path)) case final m?) {
          companions.add((f.path, p.join(p.dirname(f.path), m[1]!)));
        }
      }
    } catch (_) {}
    return (archives, companions);
  }

  /// The size with what's still being written: a directory's own listing only
  /// catches up when the file is closed.
  static int _size(String path) {
    RandomAccessFile? f;
    try {
      f = File(path).openSync();
      return f.lengthSync();
    } catch (_) {
      try {
        return File(path).lengthSync();
      } catch (_) {
        return 0;
      }
    } finally {
      f?.closeSync();
    }
  }

  void _say(_InPage d, BrowserDownloadState state, {int reason = 0}) => report(BrowserDownload(
      id: d.id, state: state, received: d.size, total: -1, url: '', path: d.path, mime: '', reason: reason));

  void _end(String key, BrowserDownloadState state, {int reason = 0}) {
    final d = _running.remove(key);
    if (d == null) return;
    reported.add(key);
    _say(d, state, reason: reason);
  }

  void check([DateTime? at]) {
    final now = at ?? DateTime.now();
    final (archives, companions) = _look();
    final open = <String, int>{};
    for (final (path, target) in companions) {
      if (_before.contains(path.toLowerCase())) continue;
      final key = _key(target);
      final size = _size(path);
      if (size >= (open[key] ?? 0)) open[key] = size;
      if (!_running.containsKey(key)) {
        final d = _running[key] = _InPage(nextId(), target, now);
        reported.remove(key);
        _say(d, BrowserDownloadState.started);
      }
    }
    for (final MapEntry(:key, value: d) in _running.entries.toList()) {
      final path = archives[key];
      final written = path == null ? 0 : _size(path);
      final beside = open[key] ?? 0;
      final size = written > beside ? written : beside;
      if (size > d.size) {
        d.size = size;
        d.changed = now;
        _say(d, BrowserDownloadState.progress);
      }
      if (open.containsKey(key)) {
        d.changed = now;
        d.quiet = 0;
        continue;
      }
      if (++d.quiet < 2) continue;
      if (path == null) {
        // Cancelled on the page, which takes its files away.
        _end(key, BrowserDownloadState.interrupted, reason: 26);
        continue;
      }
      final whole = written == 0 ? false : archiveIsWhole(path);
      if (whole == true) {
        _end(key, BrowserDownloadState.completed);
      } else if (now.difference(d.changed) >= patience) {
        _end(key, whole == null ? BrowserDownloadState.completed : BrowserDownloadState.interrupted,
            reason: whole == null ? 0 : 17);
      }
    }
    // One that arrived some other way, already whole.
    for (final MapEntry(:key, value: path) in archives.entries) {
      if (_before.contains(key) || reported.contains(key) || _running.containsKey(key)) continue;
      final size = _size(path);
      final (last, times) = _still[key] ?? (-1, 0);
      final same = size > 0 && size == last ? times + 1 : 0;
      _still[key] = (size, same);
      if (same == 0) continue;
      final whole = archiveIsWhole(path);
      if (whole == false || (whole == null && same < 30)) continue;
      final d = _InPage(nextId(), path, now)..size = size;
      reported.add(key);
      _say(d, BrowserDownloadState.started);
      _say(d, BrowserDownloadState.completed);
    }
  }

  /// Ends [id] at the user's word. Its page has to be gone already.
  void cancel(int id) {
    for (final MapEntry(:key, value: d) in _running.entries.toList()) {
      if (d.id == id) _end(key, BrowserDownloadState.interrupted, reason: 26);
    }
  }
}
