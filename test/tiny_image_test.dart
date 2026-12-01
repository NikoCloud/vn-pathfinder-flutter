// #60: Discreet pictures are shrunk to a fixed tiny size whatever the
// decoder does, so nothing sharp can come through.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vn_pathfinder/widgets/common/art.dart';

void main() {
  testWidgets('a large picture comes back exactly the tiny width, keeping its shape', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('vnpf_tiny_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = File(p.join(tmp.path, 'cover.png'));

    await tester.runAsync(() async {
      // A 1200 × 600 picture with detail in it.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var x = 0; x < 1200; x += 20) {
        canvas.drawRect(Rect.fromLTWH(x.toDouble(), 0, 10, 600), Paint()..color = x % 40 == 0 ? Colors.white : Colors.black);
      }
      final big = await recorder.endRecording().toImage(1200, 600);
      file.writeAsBytesSync((await big.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());

      final provider = TinyFileImage(file.path, width: TinyFileImage.discreetWidth);
      final stream = provider.resolve(ImageConfiguration.empty);
      final info = await _first(stream);
      expect(info.image.width, TinyFileImage.discreetWidth);
      expect(info.image.height, 6, reason: '2:1 kept');
    });
  });

  test('two pictures, or one at another size, are cached apart', () {
    expect(const TinyFileImage('a.png', width: 12), const TinyFileImage('a.png', width: 12));
    expect(const TinyFileImage('a.png', width: 12) == const TinyFileImage('a.png', width: 24), isFalse);
    expect(const TinyFileImage('a.png', width: 12) == const TinyFileImage('b.png', width: 12), isFalse);
  });
}

Future<ImageInfo> _first(ImageStream stream) {
  final done = Completer<ImageInfo>();
  late ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    stream.removeListener(listener);
    done.complete(info);
  }, onError: (e, s) => done.completeError(e, s));
  stream.addListener(listener);
  return done.future;
}
