import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

/// Whether folders can be reached, asked without ever blocking the window
/// (#62). On a network share whose server is off, a plain `existsSync` waits
/// out Windows' network timeout, often tens of seconds, and the window can't
/// respond meanwhile. So the question is asked on a background isolate with
/// a short time limit, and a drive or share found offline is remembered for
/// a while, so the next question about it is answered at once.
class FolderReach {
  FolderReach._();

  /// How long an answer is trusted. Offline is rechecked sooner, so a server
  /// that's switched back on is noticed quickly.
  static const _offlineFor = Duration(seconds: 30);
  static const _onlineFor = Duration(minutes: 2);

  static final _known = <String, (bool, DateTime)>{};

  /// The drive or share [path] lives on: `S:\` or `\\server\share`.
  static String rootOf(String path) {
    final norm = p.normalize(path);
    final unc = RegExp(r'^\\\\[^\\]+\\[^\\]+').firstMatch(norm);
    if (unc != null) return unc.group(0)!.toLowerCase();
    final drive = RegExp(r'^[A-Za-z]:').firstMatch(norm);
    return drive != null ? '${drive.group(0)!.toUpperCase()}\\' : norm.toLowerCase();
  }

  /// What's known about [path]'s drive or share without asking: true or false
  /// if checked recently, null if not.
  static bool? known(String path) {
    final hit = _known[rootOf(path)];
    if (hit == null) return null;
    final (ok, at) = hit;
    return DateTime.now().difference(at) < (ok ? _onlineFor : _offlineFor) ? ok : null;
  }

  /// Whether [path] exists, answered within [limit]. A drive or share that
  /// doesn't answer in time counts as unreachable (false), and so does one
  /// known to be offline, without asking again.
  static Future<bool> exists(String path, {Duration limit = const Duration(seconds: 2)}) async {
    if (path.isEmpty) return false;
    final root = rootOf(path);
    if (known(path) == false) return false;
    try {
      final found = await Isolate.run(() => FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound).timeout(limit);
      // Something answered, so the drive or share itself is there, even if
      // this particular path isn't.
      _known[root] = (true, DateTime.now());
      return found;
    } on TimeoutException {
      _known[root] = (false, DateTime.now());
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Runs [job] (file work under [path]) on a background isolate, within
  /// [limit]. Throws [FolderUnreachable] when [path]'s drive or share is
  /// offline or doesn't answer in time.
  static Future<T> run<T>(String path, T Function() job, {Duration limit = const Duration(seconds: 5)}) async {
    final root = rootOf(path);
    if (known(path) == false) throw FolderUnreachable(path);
    try {
      final result = await Isolate.run(job).timeout(limit);
      _known[root] = (true, DateTime.now());
      return result;
    } on TimeoutException {
      // Only a drive or share that doesn't answer counts as offline; any
      // other failure is the job's own and goes to the caller.
      _known[root] = (false, DateTime.now());
      throw FolderUnreachable(path);
    }
  }

  /// Forgets everything, for tests.
  static void reset() => _known.clear();
}

/// A folder whose drive or share didn't answer.
class FolderUnreachable implements Exception {
  final String path;
  const FolderUnreachable(this.path);

  /// Where it is, for messages: the share or drive.
  String get where => FolderReach.rootOf(path);

  @override
  String toString() => "$where isn't reachable";
}
