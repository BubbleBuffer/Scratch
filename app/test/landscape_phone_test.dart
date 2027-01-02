// A phone turned to landscape keeps the phone layout, inside the safe area.

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/editor/page_screen.dart';
import 'package:notes_app/shell/home.dart';
import 'package:notes_app/shell/navigation.dart';

import 'harness.dart';

const _size = Size(915, 412);
const _top = 24.0, _side = 48.0;

/// Every text that can be tapped on screen lies clear of the insets.
void _expectInsideInsets(WidgetTester tester, String screen) {
  final texts = find.byType(RichText).hitTestable();
  expect(texts, findsWidgets, reason: screen);
  for (final element in texts.evaluate()) {
    final box = element.renderObject! as RenderParagraph;
    final at = box.localToGlobal(Offset.zero);
    final text = '$screen: "${box.text.toPlainText()}"';
    expect(at.dx, greaterThanOrEqualTo(_side), reason: text);
    expect(at.dy, greaterThanOrEqualTo(_top), reason: text);
    expect(at.dx + box.size.width, lessThanOrEqualTo(_size.width - _side), reason: text);
  }
}

void main() {
  setUpAll(initCore);

  appTest('a phone in landscape uses the phone layout inside the safe area', (tester) async {
    await pumpApp(tester, mobile: true);
    final dpr = tester.view.devicePixelRatio;
    tester.view.physicalSize = _size * dpr;
    tester.view.padding = FakeViewPadding(left: _side * dpr, top: _top * dpr, right: _side * dpr);
    tester.view.viewPadding = tester.view.padding;
    await settle(tester);

    expect(find.byKey(const ValueKey('mobile-sidebar-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-settings')), findsNothing);
    _expectInsideInsets(tester, 'Today');
    await openMobileTree(tester);
    _expectInsideInsets(tester, 'Sidebar');
    await closeMobileTreeWithBack(tester);

    // Overflows on any of these screens fail the test by themselves.
    await tapAndSettle(tester, find.byKey(const ValueKey('switch-calendar')));
    expect(find.byKey(const ValueKey('calendar-month-scroll')), findsOneWidget);
    _expectInsideInsets(tester, 'Calendar');
    await tester.binding.handlePopRoute();
    await settle(tester);

    await tapAndSettle(tester, find.byKey(const ValueKey('mobile-search-btn')));
    _expectInsideInsets(tester, 'Search');
    await tester.binding.handlePopRoute();
    await settle(tester);

    await openMobileSettings(tester);
    _expectInsideInsets(tester, 'Settings');
    await tapAndSettle(tester, find.byKey(const ValueKey('settings-nav-sync')));
    _expectInsideInsets(tester, 'Settings, Sync and devices');
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);

    // The tree is too low here to have the row built: open the page directly.
    unawaited(openPage(tester.element(find.byType(HomeScreen)), current.showcaseId, ''));
    await settle(tester);
    expect(find.byType(PageScreen), findsOneWidget);
    _expectInsideInsets(tester, 'Page');
  });
}
