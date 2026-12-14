// Bar-free mobile navigation at 390x844: consistent top bar with fullscreen
// sidebar, Day|Calendar segmented toggle, top-right Search/Agent, conditional
// Today row when away from Today, real mobile Back history, and unclipped 7-day
// strip.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/addons/tasks/api.dart'
    show VaultCalendarScreen, TaskData, saveTask, taskDateString;

import 'harness.dart';

Finder key(String name) => find.byKey(ValueKey(name));

/// The harness's phone is 375x812; these tests use the 390x844 viewport.
Future<TestVault> pumpPhone(WidgetTester tester) async {
  final f = await pumpApp(tester, mobile: true);
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  await settle(tester);
  return f;
}

void main() {
  setUpAll(initCore);

  group('bar-free mobile chrome', () {
    appTest(
      'top bar has sidebar, Day|Calendar switch, Search, and Agent without dock or FAB',
      (tester) async {
        await pumpPhone(tester);
        for (final k in [
          'mobile-top-bar',
          'mobile-sidebar-open',
          'today-calendar-switch',
          'switch-day',
          'switch-calendar',
          'mobile-search-btn',
          'agent-panel-toggle',
        ]) {
          expect(key(k), findsOneWidget, reason: k);
        }
        expect(key('mobile-dock'), findsNothing);
        expect(key('mobile-create'), findsNothing);
        expect(key('back'), findsNothing);
      },
    );

    appTest('fullscreen sidebar opens, closes with x or Android back, and searches', (
      tester,
    ) async {
      await pumpPhone(tester);
      await tapAndSettle(tester, key('mobile-sidebar-open'));
      expect(key('mobile-sidebar'), findsOneWidget);
      expect(key('mobile-sidebar-search'), findsOneWidget);
      expect(key('mobile-sidebar-today'), findsNothing);
      expect(key('pages-list'), findsOneWidget);
      expect(key('pages-trash'), findsOneWidget);
      expect(key('pages-settings'), findsOneWidget);
      expect(key('new-page'), findsOneWidget);

      await tapAndSettle(tester, key('mobile-sidebar-close'));
      expect(key('mobile-sidebar'), findsNothing);

      await tapAndSettle(tester, key('mobile-sidebar-open'));
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(key('mobile-sidebar'), findsNothing);

      await tapAndSettle(tester, key('mobile-sidebar-open'));
      await tapAndSettle(tester, key('mobile-sidebar-search'));
      expect(key('search-field'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(key('search-field'), findsNothing);
    });

    appTest(
      'opening a page from fullscreen sidebar preserves mobile Back history and shows Today row',
      (tester) async {
        final f = await pumpPhone(tester);
        await tapAndSettle(tester, key('mobile-sidebar-open'));
        await tapAndSettle(tester, key('pages-${f.pages['Recipes']}'));
        expect(key('mobile-title'), findsOneWidget);
        expect(tester.widget<Text>(key('mobile-title')).data, 'Recipes');

        // From a Page, the fullscreen sidebar reveals the Today row.
        await tapAndSettle(tester, key('mobile-sidebar-open'));
        expect(key('mobile-sidebar-today'), findsOneWidget);
        await tapAndSettle(tester, key('pages-${f.pages['Budget']}'));
        expect(tester.widget<Text>(key('mobile-title')).data, 'Budget');

        // Back returns to Recipes, not Home.
        await tapAndSettle(tester, key('back'));
        expect(tester.widget<Text>(key('mobile-title')).data, 'Recipes');

        // Back again returns to Today.
        await tapAndSettle(tester, key('back'));
        expect(key('mobile-title'), findsNothing);
        expect(key('today-date-strip'), findsOneWidget);
      },
    );

    appTest('Day | Calendar switch shares the selected date and supports Agent', (
      tester,
    ) async {
      final f = await pumpPhone(tester);
      final selected = DateTime(2026, 10, 8);
      await tapAndSettle(tester, key('today-date-2026-10-08'));
      expect(f.app.agenda.selectedDay, selected);

      await tapAndSettle(tester, key('switch-calendar'));
      expect(find.byType(VaultCalendarScreen), findsOneWidget);
      expect(key('mobile-sidebar-open'), findsOneWidget);
      expect(key('mobile-search-btn'), findsOneWidget);
      expect(key('agent-panel-toggle'), findsOneWidget);

      await tapAndSettle(tester, key('switch-day'));
      expect(find.byType(VaultCalendarScreen), findsNothing);
      expect(f.app.agenda.selectedDay, selected);
    });

    appTest('7-day strip displays all 7 days unclipped and steps weeks cleanly', (
      tester,
    ) async {
      final f = await pumpPhone(tester);
      expect(key('today-back'), findsNothing);
      final firstDay = f.app.agenda.days.first;
      final firstDayKey =
          'today-date-${firstDay.year.toString().padLeft(4, '0')}-${firstDay.month.toString().padLeft(2, '0')}-${firstDay.day.toString().padLeft(2, '0')}';
      for (final day in f.app.agenda.days) {
        final keyStr =
            'today-date-${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
        final rect = tester.getRect(key(keyStr));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(390));
      }
      await tapAndSettle(tester, key('today-strip-next'));
      expect(f.app.agenda.isToday, isTrue);
      expect(key(firstDayKey), findsNothing);
      expect(key('today-back'), findsOneWidget);
      await tapAndSettle(tester, key('today-back'));
      expect(f.app.agenda.isToday, isTrue);
      expect(key(firstDayKey), findsOneWidget);
      expect(key('today-back'), findsNothing);
    });

    appTest('quick inline task creation works on mobile Today', (tester) async {
      final f = await pumpPhone(tester);
      final field = find.descendant(
        of: key('today-inline-add-task'),
        matching: find.byType(EditableText),
      );
      await core(tester, (v) async {
        final id = await v.createPage(title: 'Mobile seed', pageType: 'task');
        await saveTask(v, id, TaskData(date: taskDateString(f.app.agenda.today)));
        await v.flush();
      });
      await tester.enterText(field, 'Buy oat milk');
      await tapAndSettle(tester, key('today-inline-add-submit'));
      await settleUntil(
        tester,
        () => f.app.agenda.selectedItems.any((i) => i.title == 'Buy oat milk'),
      );
      expect(find.text('Buy oat milk'), findsOneWidget);
    });

    appTest(
      'mobile sidebar close sits top-left and swipe gestures dismiss overlays',
      (tester) async {
        await pumpPhone(tester);
        final menuRect = tester.getRect(key('mobile-sidebar-open'));
        await tapAndSettle(tester, key('mobile-sidebar-open'));
        expect(key('mobile-sidebar'), findsOneWidget);
        final closeRect = tester.getRect(key('mobile-sidebar-close'));
        expect(closeRect.left, lessThan(60));
        expect((closeRect.left - menuRect.left).abs(), lessThan(12));

        // Short drag snaps back without closing.
        await tester.drag(key('mobile-sidebar'), const Offset(40, 0));
        await settle(tester);
        expect(key('mobile-sidebar'), findsOneWidget);

        // Left-to-right fling dismisses the fullscreen sidebar.
        await tester.fling(
          key('mobile-sidebar'),
          const Offset(250, 0),
          1000,
        );
        await settle(tester);
        expect(key('mobile-sidebar'), findsNothing);

        // Right-to-left fling also dismisses the bidirectional sidebar.
        await tapAndSettle(tester, key('mobile-sidebar-open'));
        expect(key('mobile-sidebar'), findsOneWidget);
        await tester.fling(
          key('mobile-sidebar'),
          const Offset(-250, 0),
          1000,
        );
        await settle(tester);
        expect(key('mobile-sidebar'), findsNothing);

        // Left-to-right fling dismisses mobile Search back to Today.
        await tapAndSettle(tester, key('mobile-search-btn'));
        expect(key('search-field'), findsOneWidget);
        await tester.fling(
          key('search-field'),
          const Offset(250, 0),
          1000,
        );
        await settle(tester);
        expect(key('search-field'), findsNothing);
      },
    );
  });
}
