// The app's version is written in two places: pubspec.yaml (the program's
// file version) and appVersion (About, update checks, the installer's name).
// They must say the same, or a release keeps offering itself as an update.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/services/app_update_service.dart';
import 'package:vn_pathfinder/services/whats_new.dart';

void main() {
  test('pubspec.yaml and appVersion name the same version', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final version = line.substring('version:'.length).trim().split('+').first;
    expect(version, appVersion);
  });

  test("What's new belongs to this version", () {
    expect(currentWhatsNew.id, appVersion);
  });
}
