// A game's data in layers: each writer keeps to its own, what shows is
// built from them in the View's order, and existing data is sorted in once.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/services/gallery_service.dart';
import 'package:vn_pathfinder/services/game_layers.dart';

void main() {
  late Directory game;
  setUp(() => game = Directory.systemTemp.createTempSync('vnpf_layers'));
  tearDown(() => game.deleteSync(recursive: true));

  Map<String, dynamic> shown() => jsonDecode(File(p.join(game.path, '.vnpf', 'metadata.json')).readAsStringSync()) as Map<String, dynamic>;
  File shownCover() => Directory(p.join(game.path, '.vnpf')).listSync().whereType<File>().firstWhere(
        (f) => p.basename(f.path).startsWith('cover.'),
        orElse: () => File(p.join(game.path, 'none')),
      );
  void oldData(Map<String, dynamic> meta, {List<int>? cover}) {
    File(p.join(game.path, '.vnpf', 'metadata.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(meta));
    if (cover != null) File(p.join(game.path, '.vnpf', 'cover.jpg')).writeAsBytesSync(cover);
  }

  test('existing data is sorted by what wrote it', () {
    expect(layerForOldData({'source_url': 'https://f95zone.to/threads/1', 'title': 'X'}), layerOnline);
    expect(layerForOldData({'title': 'X', 'local_fetched': '2026'}), layerLocal);
    expect(layerForOldData({'title': 'X'}), layerManual);
  });

  test('sorting in keeps what shows, moves settings to manual, copies the cover', () {
    oldData({'title': 'Site Name', 'source_url': 'u', 'launch_arguments': '-x'}, cover: [1, 2, 3]);
    ensureLayers(game);
    expect(hasLayers(game), isTrue);
    expect(loadLayer(game, layerOnline), {'title': 'Site Name', 'source_url': 'u'});
    expect(loadLayer(game, layerManual), {'launch_arguments': '-x'});
    expect(File(p.join(layerDir(game, layerOnline).path, 'cover.jpg')).readAsBytesSync(), [1, 2, 3]);
    showLayers(game, LayerView.normal);
    expect(shown()['title'], 'Site Name');
    expect(shown()['launch_arguments'], '-x');
    expect(shownCover().readAsBytesSync(), [1, 2, 3]);
  });

  test('a game without data is left alone', () {
    ensureLayers(game);
    expect(Directory(p.join(game.path, '.vnpf')).existsSync(), isFalse);
  });

  test('each field from the first shown layer that has it', () {
    oldData({'title': 'Site Name', 'developer': 'Dev', 'source_url': 'u'});
    saveLayer(game, layerLocal, {'title': 'File Name', 'local_version': '0.4'}, view: LayerView.normal);
    expect(shown()['title'], 'Site Name', reason: 'online ranks above game files');
    expect(shown()['local_version'], '0.4', reason: 'only game files has it');

    showLayers(game, const LayerView(order: [layerLocal, layerManual, layerOnline]));
    expect(shown()['title'], 'File Name');
    expect(shown()['developer'], 'Dev');

    showLayers(game, const LayerView(off: {layerOnline}));
    expect(shown()['title'], 'File Name');
    expect(shown().containsKey('developer'), isFalse);
    expect(shown()['source_url'], 'u', reason: 'settings and addresses show whatever is off');

    showLayers(game, const LayerView(off: {layerManual, layerOnline, layerLocal}));
    expect(shown().keys.where((k) => !k.startsWith('_')), ['source_url']);
  });

  test('an empty value never hides one below it', () {
    expect(
      mergeLayers({
        layerManual: {'title': '  ', 'tags_fetched': []},
        layerOnline: {'title': 'Name', 'tags_fetched': ['a']},
      }, LayerView.normal),
      {'title': 'Name', 'tags_fetched': ['a']},
    );
  });

  test('the cover follows the View, and none shows when every layer with one is off', () {
    oldData({'source_url': 'u'}, cover: [1, 1, 1]);
    setLayerCover(game, layerLocal, [2, 2], ext: '.png', view: LayerView.normal);
    expect(shownCover().readAsBytesSync(), [1, 1, 1]);
    expect(shown()[coverFromKey], layerOnline);

    showLayers(game, const LayerView(off: {layerOnline}));
    expect(shownCover().readAsBytesSync(), [2, 2]);
    expect(p.basename(shownCover().path), 'cover.png');

    showLayers(game, const LayerView(off: {layerOnline, layerLocal}));
    expect(shownCover().existsSync(), isFalse, reason: "the game's own art shows instead");

    showLayers(game, LayerView.normal);
    expect(shownCover().readAsBytesSync(), [1, 1, 1]);
  });

  test("a cover an online fetch wrote straight into .vnpf is claimed for online", () {
    oldData({'title': 'X', 'local_fetched': 't'}, cover: [5]);
    showLayers(game, LayerView.normal);
    expect(loadLayer(game, layerLocal)['title'], 'X');
    // The download replaces the shown cover.
    shownCover().deleteSync();
    File(p.join(game.path, '.vnpf', 'cover.webp')).writeAsBytesSync([9, 9]);
    claimShownCover(game, layerOnline, view: LayerView.normal);
    expect(File(p.join(layerDir(game, layerOnline).path, 'cover.webp')).readAsBytesSync(), [9, 9]);
    expect(File(p.join(layerDir(game, layerLocal).path, 'cover.jpg')).readAsBytesSync(), [5], reason: 'game files keep theirs');
    expect(shownCover().readAsBytesSync(), [9, 9]);

    // Claiming again with nothing new changes nothing.
    claimShownCover(game, layerLocal, view: LayerView.normal);
    expect(File(p.join(layerDir(game, layerLocal).path, 'cover.jpg')).readAsBytesSync(), [5]);
  });

  test('a manual edit on a new game starts its layers', () {
    editManual(game, (m) => m['title'] = 'Mine', view: LayerView.normal);
    expect(hasLayers(game), isTrue);
    expect(shown()['title'], 'Mine');
  });

  test('custom art shows only with manual edits shown above the cover', () {
    expect(customArtShown({coverFromKey: layerOnline}, LayerView.normal), isTrue);
    expect(customArtShown({}, const LayerView(off: {layerManual})), isFalse);
    expect(customArtShown({coverFromKey: layerOnline}, const LayerView(order: [layerOnline, layerManual, layerLocal])), isFalse);
    expect(customArtShown({coverFromKey: layerLocal}, const LayerView(order: [layerOnline, layerManual, layerLocal])), isTrue);
  });

  test('the View is saved and read back, whatever is missing', () {
    const v = LayerView(order: [layerLocal, layerOnline, layerManual], off: {layerOnline});
    expect(LayerView.fromJson(jsonDecode(jsonEncode(v.toJson()))), v);
    expect(LayerView.fromJson({'order': ['online', 'bogus']}).order, [layerOnline, layerManual, layerLocal]);
    expect(LayerView.fromJson(null).isNormal, isTrue);
  });

  test('a cover picked in the gallery is a manual edit and survives a View change', () {
    oldData({'source_url': 'u'}, cover: [1, 1, 1]);
    final vnpf = Directory(p.join(game.path, '.vnpf'));
    File(p.join(vnpf.path, 'screenshot_1.png')).writeAsBytesSync([7, 7]);
    GalleryService.setCover(vnpf, File(p.join(vnpf.path, 'screenshot_1.png')));
    expect(shownCover().readAsBytesSync(), [7, 7]);
    expect(File(p.join(layerDir(game, layerManual).path, 'cover.png')).readAsBytesSync(), [7, 7]);
    showLayers(game, const LayerView(order: [layerOnline, layerManual, layerLocal]));
    expect(shownCover().readAsBytesSync(), [1, 1, 1], reason: 'online ranked first');
    showLayers(game, LayerView.normal);
    expect(shownCover().readAsBytesSync(), [7, 7], reason: 'still there');
  });

  test('the first image added to a game without a cover becomes its manual cover', () {
    final pick = File(p.join(game.path, 'pick.jpg'))..writeAsBytesSync([3]);
    GalleryService.add(Directory(p.join(game.path, '.vnpf')), [pick]);
    showLayers(game, LayerView.normal);
    expect(shownCover().readAsBytesSync(), [3]);
    expect(File(p.join(layerDir(game, layerManual).path, 'cover.jpg')).existsSync(), isTrue);
  });
}
