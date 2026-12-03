// #32: controls the keyboard can reach and use.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_pathfinder/widgets/common/kit.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: child))));

  testWidgets('TapTarget: Tab reaches it, Enter taps, the Menu key opens its menu', (tester) async {
    var taps = 0;
    Offset? menu;
    await pump(
      tester,
      TapTarget(
        onTap: () => taps++,
        onSecondaryTapDown: (d) => menu = d.globalPosition,
        child: const SizedBox(width: 40, height: 20),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(taps, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    expect(menu, tester.getCenter(find.byType(SizedBox).last));
  });

  testWidgets('Pressable: Shift+F10 opens its menu, focus shows the hover look', (tester) async {
    var menus = 0;
    final seen = <Set<WidgetState>>[];
    await pump(
      tester,
      Pressable(
        onTap: () {},
        onSecondaryTapDown: (_) => menus++,
        builder: (context, states) {
          seen.add(states);
          return const SizedBox(width: 40, height: 20);
        },
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(seen.last, containsAll([WidgetState.focused, WidgetState.hovered]));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(menus, 1);
  });
}
