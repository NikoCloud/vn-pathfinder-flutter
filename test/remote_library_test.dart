import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/models/game_group.dart';
import 'package:vn_pathfinder/models/game_version.dart';
import 'package:vn_pathfinder/models/user_data.dart';
import 'package:vn_pathfinder/services/remote_library.dart';

GameGroup game(String key, List<String> versions, {bool exe = true}) => GameGroup(
      baseKey: key,
      displayName: key,
      versions: [
        for (final v in versions)
          GameVersion(
            folderName: '$key-$v',
            folderPath: Directory('$key-$v'),
            baseKey: key,
            versionStr: v,
            displayName: key,
            exePath: exe ? File('$key-$v/$key.exe') : null,
            localSaveDir: Directory('saves'),
          ),
      ],
    );

void main() {
  test('the phone list carries what the launcher shows, and no paths', () {
    final ud = UserData(
      playtime: const {'glass': 5400},
      lastPlayed: const {'glass': '2026-12-01T20:00:00Z'},
      favorites: const {'glass'},
    );
    final list = remoteLibrary(
      [game('glass', ['0.4', '0.5']), game('cranes', ['1.0'], exe: false)],
      ud,
      updates: {'cranes'},
      running: 'glass',
    );
    final glass = list[0], cranes = list[1];
    expect(glass['id'], 'glass');
    expect(glass['version'], '0.5');
    expect(glass['versions'], 2);
    expect(glass['playtime'], 5400);
    expect(glass['last_played'], DateTime.utc(2026, 12, 1, 20).millisecondsSinceEpoch);
    expect(glass['favorite'], true);
    expect(glass['running'], true);
    expect(glass['playable'], true);
    expect(cranes['update'], true);
    expect(cranes['playable'], false);
    expect(cranes.containsKey('last_played'), false);
    // Nothing on the PC's disk leaves it.
    for (final g in list) {
      for (final v in g.values) {
        expect('$v'.contains(r'\') || '$v'.contains('/'), false, reason: '$v');
      }
    }
  });
}
