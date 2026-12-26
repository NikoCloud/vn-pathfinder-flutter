import '../models/game_group.dart';
import '../models/game_status.dart';
import '../models/user_data.dart';

/// The phone launcher's list of games (#77): what remote play's host passes
/// to a paired phone so it can show the library and start a game on the PC.
///
/// No file paths: the phone asks for a game's cover by its id, and the host
/// asks the app where that cover is (see RemotePlayNotifier).
///
/// [artEpoch] goes into each game's `art` stamp with its custom art, so the
/// stamp changes when the cover does and the host makes it again.
Map<String, dynamic> remoteGame(GameGroup g, UserData ud, {bool update = false, bool running = false, int artEpoch = 0}) {
  final status = effectiveGameStatus(g, ud);
  // As Home on the PC has it: a game started outside the app counts by its
  // newest save.
  final last = gameLastPlayedAt(g, ud);
  return {
    'id': g.baseKey,
    'title': g.effectiveTitle,
    'dev': g.effectiveDeveloper,
    'version': g.latestVersion?.versionStr ?? '',
    'versions': g.versions.length,
    'status': status.id,
    'status_label': status.label,
    'playtime': ud.playtime[g.baseKey] ?? 0,
    if (last != null) 'last_played': last.toUtc().millisecondsSinceEpoch,
    'favorite': ud.favorites.contains(g.baseKey),
    'update': update,
    'running': running,
    'playable': g.latestVersion?.exePath != null,
    'art': '$artEpoch.${(ud.customArt[g.baseKey] ?? '').hashCode.toRadixString(36)}',
  };
}

/// The library as the PC shows it, without hidden games (unless one is
/// running), each as [remoteGame] has it.
List<Map<String, dynamic>> remoteLibrary(
  List<GameGroup> groups,
  UserData ud, {
  Set<String> updates = const {},
  String? running,
  int artEpoch = 0,
}) =>
    [
      for (final g in groups)
        if (g.versions.isNotEmpty && (!ud.hidden.contains(g.baseKey) || g.baseKey == running))
          remoteGame(g, ud, update: updates.contains(g.baseKey), running: g.baseKey == running, artEpoch: artEpoch),
    ];
