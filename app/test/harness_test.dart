// Tests of the widget-test harness itself.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  setUpAll(initCore);

  appTest('settle does not deadlock on a poll the app has in flight', (
    tester,
  ) async {
    final tv = await pumpApp(tester, mobile: false);
    // Started here, this poll can only finish while frames are pumped.
    unawaited(tv.app.feed.poll());
    expect(tv.app.feed.idle, isFalse);
    await settle(tester);
    expect(tv.app.feed.idle, isTrue);
  });
}
