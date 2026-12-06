// #48: whole-library Local fetch fills only what's missing and can be undone.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/game_layers.dart';
import 'package:vn_pathfinder/services/library_local_fetch.dart';
import 'package:vn_pathfinder/services/renpy_local.dart';

void main() {
  group('planFill', () {
    const info = LocalGameInfo(title: 'Real Name', version: '0.4');
    test('fills only what is missing', () {
      final f = planFill(info, title: '', localVersion: '', folderVersion: '', hasCover: false);
      expect(f.title, 'Real Name');
      expect(f.version, '0.4');
      expect(f.cover, isFalse, reason: 'nothing to use');
      final kept = planFill(info, title: 'Mine', localVersion: '0.3', folderVersion: '', hasCover: true);
      expect(kept.isEmpty, isTrue);
    });
    test('replace is a separate choice; the folder version always wins', () {
      final f = planFill(info, title: 'Mine', localVersion: '0.3', folderVersion: '', hasCover: true, replace: true);
      expect(f.fields, ['title', 'version']);
      expect(planFill(info, title: '', localVersion: '', folderVersion: '0.5', hasCover: false, replace: true).version, isNull);
      expect(planFill(info, title: 'Real Name', localVersion: '0.4', folderVersion: '', hasCover: false, replace: true).isEmpty, isTrue);
    });
  });

  test('fillOne writes only the game-files layer, with a copy; undoFill puts it back', () {
    final root = Directory.systemTemp.createTempSync('vnpf_fill');
    addTearDown(() => root.deleteSync(recursive: true));
    final game = Directory(p.join(root.path, 'Game'))..createSync();
    Directory(p.join(game.path, 'game')).createSync();
    File(p.join(game.path, 'game', 'options.rpy')).writeAsStringSync('define config.name = _("Real Name")\ndefine config.version = "0.4"\n');
    final vnpf = Directory(p.join(game.path, '.vnpf'))..createSync();
    final meta = File(p.join(vnpf.path, 'metadata.json'))..writeAsStringSync(jsonEncode({'developer': 'Dev', 'title': 'Site', 'source_url': 'u'}));

    final change = fillOne(game.path, name: 'Game', folderVersion: '', backupDir: p.join(root.path, 'run', '0'), view: LayerView.normal);
    expect(change, isNotNull);
    expect(change!.fields, containsAll(['title', 'version']));
    expect(loadLayer(game, layerLocal)['title'], 'Real Name');
    expect(loadLayer(game, layerOnline)['title'], 'Site', reason: 'what came from the site is untouched');
    final after = jsonDecode(meta.readAsStringSync()) as Map;
    expect(after['title'], 'Site', reason: 'online ranks above game files');
    expect(after['local_version'], '0.4');
    expect(after['developer'], 'Dev');

    expect(fillOne(game.path, name: 'Game', folderVersion: '', backupDir: p.join(root.path, 'run2', '0')), isNull,
        reason: 'nothing missing any more');

    undoFill(change, view: LayerView.normal);
    expect(loadLayer(game, layerLocal), isEmpty);
    expect((jsonDecode(meta.readAsStringSync()) as Map).containsKey('local_version'), isFalse);
    expect(change.undone, isTrue);

    saveRunLog(p.join(root.path, 'runs', '2026-12-03'), [change], replace: false);
    final last = lastRun(p.join(root.path, 'runs'));
    expect(last!.$2.single.undone, isTrue);
  });

  test('a game that takes longer than its time is left alone, to do by hand', () {
    final root = Directory.systemTemp.createTempSync('vnpf_fill_slow');
    addTearDown(() => root.deleteSync(recursive: true));
    final game = Directory(p.join(root.path, 'Game'))..createSync();
    File(p.join(game.path, 'game', 'options.rpy'))
      ..createSync(recursive: true)
      ..writeAsStringSync('define config.name = _("Real Name")\n');
    final r = readAndFill(game.path, name: 'Game', folderVersion: '', backupDir: p.join(root.path, 'b'), timeLimit: Duration.zero);
    expect(r.timedOut, isTrue);
    expect(r.change, isNull);
    expect(Directory(p.join(game.path, '.vnpf')).existsSync(), isFalse, reason: 'nothing written');
    expect(readAndFill(game.path, name: 'Game', folderVersion: '', backupDir: p.join(root.path, 'b2')).change, isNotNull,
        reason: 'with time to read it');
  });

  test('the games a run read are remembered, so the next run reads only new ones', () {
    final root = Directory.systemTemp.createTempSync('vnpf_fill_read');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(loadReadGames(p.join(root.path, 'none')), isEmpty);
    saveReadGames(root.path, {'S:/Games/A': 'read', 'S:/Games/B': 'timed out'});
    expect(loadReadGames(root.path), {'S:/Games/A': 'read', 'S:/Games/B': 'timed out'});
  });

  test('a game it reads nothing from is not touched', () {
    final root = Directory.systemTemp.createTempSync('vnpf_fill');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(fillOne(root.path, name: 'x', folderVersion: '', backupDir: p.join(root.path, 'b')), isNull);
    expect(Directory(p.join(root.path, '.vnpf')).existsSync(), isFalse);
  });
  test('games fetched online are recognised so a run skips them', () {
    final root = Directory.systemTemp.createTempSync('vnpf_fill_online');
    try {
      expect(fetchedOnline(root.path), isFalse, reason: 'no metadata');
      final f = File(p.join(root.path, '.vnpf', 'metadata.json'))..createSync(recursive: true);
      f.writeAsStringSync(jsonEncode({'title': 'From files', 'local_fetched': 'x'}));
      expect(fetchedOnline(root.path), isFalse, reason: 'only filled from game files');
      f.writeAsStringSync(jsonEncode({'title': 'From the site', 'source_url': 'https://example.com/t/1'}));
      expect(fetchedOnline(root.path), isTrue);
      f.writeAsStringSync('not json');
      expect(fetchedOnline(root.path), isFalse);
    } finally {
      root.deleteSync(recursive: true);
    }
  });
}
