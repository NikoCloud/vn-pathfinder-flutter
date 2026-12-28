// Settings → About: the Discord and problem buttons open their pages in the
// browser, only when clicked.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/providers/settings_provider.dart';
import 'package:vn_pathfinder/services/app_update_service.dart';
import 'package:vn_pathfinder/widgets/modals/settings_modal.dart';

class _Settings extends SettingsNotifier {
  _Settings() {
    state = const AppSettings(lockdown: true, tutorialDone: true);
  }
  @override
  Future<void> save() async {}
}

void main() {
  testWidgets('About links to the Discord and the issues page', (t) async {
    await t.runAsync(() async {
      final loader = FontLoader('Inter');
      for (final f in Directory('assets/fonts').listSync().whereType<File>()) {
        if (f.uri.pathSegments.last.startsWith('Inter-')) loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
      }
      await loader.load();
    });
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final opened = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
      if (call.method == 'launch') opened.add((call.arguments as Map)['url'] as String);
      return true;
    });

    final c = ProviderContainer(overrides: [settingsProvider.overrideWith((ref) => _Settings())]);
    addTearDown(c.dispose);
    final shot = GlobalKey();
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: c.read(appThemeDataProvider),
        home: RepaintBoundary(key: shot, child: const Material(child: SettingsModal())),
      ),
    ));
    await t.pump();
    await t.tap(find.text('About'));
    await t.pump(const Duration(milliseconds: 400));
    expect(opened, isEmpty);
    await t.tap(find.text('Join the Discord'));
    await t.tap(find.text('Report a problem'));
    await t.pump();
    expect(opened, [AppUpdateService.discordInvite, AppUpdateService.issuesPage]);
    expect(t.takeException(), isNull);
    if (Platform.environment['VNPF_SHOTS'] case final dir?) {
      await t.runAsync(() async {
        final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/about.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
