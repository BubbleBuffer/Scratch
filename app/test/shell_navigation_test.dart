import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/addons/tasks/api.dart';
import 'package:notes_app/registry/addon_registry.dart';
import 'package:notes_app/shell/home.dart';
import 'package:notes_app/ui/ui.dart';

import 'harness.dart';

Finder key(String name) => find.byKey(ValueKey(name));

Future<void> pumpFrame(WidgetTester tester, String destination) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppTheme(
      colors: AppColors.light,
      density: Density.touch,
      child: WidgetsApp(
        color: AppColors.light.bgPrimary,
        pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, _) => builder(context),
        ),
        home: ShellMobileFrame(
          destinationId: destination,
          onPages: () {},
          onToday: () {},
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(initCore);

  test('Tasks boot keeps Calendar out of sidebar/dock while preserving command', () {
    final ctx = AddonContext();
    bootAddons(const [TasksAddon()], ctx);
    final entry = ctx.shellNavigation.of('calendar')!;
    expect(entry.label, 'Calendar');
    expect(entry.routeName, calendarRouteName);
    expect(entry.sidebar, isFalse);
    expect(entry.mobileDock, isFalse);
    expect(ctx.shellPrimaryActions.of('task.new')!.destinations, {
      'today',
      'calendar',
    });
    final command = ctx.commands.of('calendar.open')!;
    expect(command.shortcuts, [
      const SingleActivator(
        LogicalKeyboardKey.keyC,
        control: true,
        shift: true,
      ),
    ]);
    ctx.noteTypes.dispose();
  });

  testWidgets('ShellMobileFrame renders bar-free pass-through without dock or FAB', (
    tester,
  ) async {
    await pumpFrame(tester, 'today');
    expect(key('mobile-dock'), findsNothing);
    expect(key('mobile-create'), findsNothing);
  });

  appTest('Today/Calendar switch toggles view and keeps Today selected in sidebar', (
    tester,
  ) async {
    await pumpApp(tester, mobile: false, empty: true);
    expect(key('sidebar-calendar'), findsNothing);
    expect(key('sidebar-agent'), findsNothing);
    expect(key('today-calendar-switch'), findsOneWidget);
    await tapAndSettle(tester, key('switch-calendar'));
    expect(find.byType(VaultCalendarScreen), findsOneWidget);
    final home = tester.widget<Hover>(
      find.descendant(of: key('sidebar-home'), matching: find.byType(Hover)),
    );
    expect(home.selected, isTrue);
    await tapAndSettle(tester, key('switch-day'));
    expect(find.byType(VaultCalendarScreen), findsNothing);
  });
}
