// Desktop navigation history: Back/Forward buttons and push/pop cycles
// without a stacked spine pile.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/shell/home.dart';
import 'package:notes_app/shell/navigation.dart' as nav;

import 'db_harness.dart';
import 'stack_flow.dart';

/// A new page with a table of its pages, with one new row open on top whose title is
/// "Day 1". Returns (database, row).
Future<(String, String)> _databaseWithRow(WidgetTester tester) async {
  unawaited(nav.createPage(tester.element(find.byType(HomeScreen))));
  await settle(tester);
  final page = stackOf(tester).topId!;
  await tester.enterText(
    find.descendant(
      of: byKey('stack-sheet-$page'),
      matching: byKey('page-title'),
    ),
    'Lisbon trip',
  );
  await settle(tester);
  await addViewBlock(tester, page);
  await settleUntil(tester, () => byKey('db-new').evaluate().isNotEmpty);
  await tapKey(tester, 'db-new');
  final row = stackOf(tester).topId!;
  expect(row, isNot(page));
  final title = find.descendant(
    of: byKey('stack-sheet-$row'),
    matching: byKey('page-title'),
  );
  await tester.tap(title);
  await settle(tester);
  await tester.enterText(title, 'Day 1');
  await settle(tester, min: const Duration(milliseconds: 600));
  // Back to the database via the history Back button.
  await tester.tap(find.byKey(const ValueKey('nav-back')));
  await settle(tester);
  expect(stackOf(tester).pages.map(stackOf(tester).idOf), [page]);
  return (page, row);
}

void main() {
  setUpAll(initCore);

  dbTest('after popping a row with nav-back, OPEN opens it again', (
    tester,
  ) async {
    await pumpDb(tester, mobile: false);
    final (page, row) = await _databaseWithRow(tester);
    await settleUntil(tester, () => byKey('title-Day 1').evaluate().isNotEmpty);
    final g = await hover(tester, byKey('title-Day 1'));
    await g.removePointer();
    await tapKey(tester, 'open-Day 1');
    expect(tester.takeException(), isNull);
    expect(stackOf(tester).pages.map(stackOf(tester).idOf), [page, row]);
  });

  dbTest('after popping a row with nav-back, editing its cell is safe', (
    tester,
  ) async {
    await pumpDb(tester, mobile: false);
    final (page, _) = await _databaseWithRow(tester);
    await settleUntil(tester, () => byKey('title-Day 1').evaluate().isNotEmpty);
    await tester.tap(byKey('title-Day 1'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(stackOf(tester).pages.map(stackOf(tester).idOf), [page]);
  });

  dbTest('push, pop and push again at depths 1 to 4', (tester) async {
    await pumpDb(tester, mobile: false);
    final ids = <String>[];
    for (final t in ['Weekly review', 'Garden plan', 'Reading notes']) {
      final pages = await core(tester, (v) => v.listChildren(null));
      ids.add(pages.firstWhere((p) => p.title == t).id);
    }
    ids.add(db.host);
    Future<void> push(int i) async {
      final s = stackOf(tester);
      final ctx = s.pages.isEmpty
          ? tester.element(find.byType(HomeScreen))
          : editorOf(tester, s.topId!).context;
      unawaited(nav.openPage(ctx, ids[i], '', stack: true));
      await settle(tester);
    }

    for (var depth = 1; depth <= 4; depth++) {
      for (var i = 0; i < depth; i++) {
        await push(i);
      }
      for (var round = 0; round < 2; round++) {
        if (depth > 1) {
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
          expect(stackOf(tester).pages.length, depth - 1);
          await push(depth - 1);
        } else {
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
          expect(stackOf(tester).pages, isEmpty);
          await push(0);
        }
        expect(tester.takeException(), isNull);
        expect(stackOf(tester).pages.length, depth);
        expectOnTop(tester, ids.take(depth).toList());
      }
      stackOf(tester).clearImmediately();
      await settle(tester);
    }
  });
}
