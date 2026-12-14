import 'package:bb_ui_testing/bb_ui_testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

void main() {
  setUpAll(initCore);

  appTest('desktop Today and Page keep distinct non-redundant controls', (
    tester,
  ) async {
    final f = await pumpApp(tester, mobile: false);
    expectDistinctControls(
      takeControlInventory(tester, view: 'desktop-today'),
      reportDirectory: null,
    );

    await tapAndSettle(tester, _key('tree-${f.pages['Budget']}'));
    expect(_key('page-title'), findsOneWidget);
    expectDistinctControls(
      takeControlInventory(tester, view: 'desktop-page'),
      reportDirectory: null,
    );
  });

  appTest('mobile Today, Fullscreen Sidebar, and Page keep distinct controls', (
    tester,
  ) async {
    final f = await pumpApp(tester, mobile: true);
    expectDistinctControls(
      takeControlInventory(tester, view: 'mobile-today'),
      reportDirectory: null,
    );

    await openMobileTree(tester);
    expect(_key('mobile-sidebar'), findsOneWidget);
    expectDistinctControls(
      takeControlInventory(tester, view: 'mobile-sidebar'),
      reportDirectory: null,
    );

    await tapAndSettle(tester, _key('pages-${f.pages['Budget']}'));
    expect(_key('page-title'), findsOneWidget);
    expectDistinctControls(
      takeControlInventory(tester, view: 'mobile-page'),
      reportDirectory: null,
    );
  });
}
