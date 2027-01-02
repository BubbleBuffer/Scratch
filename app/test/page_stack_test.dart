import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/editor/page_screen.dart';
import 'package:notes_app/core/models.dart';
import 'package:notes_app/shell/home.dart';
import 'package:notes_app/shell/navigation.dart';

import 'harness.dart';

Finder screen(String id, {bool skipOffstage = true}) => find.byWidgetPredicate(
  (w) => w is PageScreen && w.pageId == id && w.snapshot == null,
  skipOffstage: skipOffstage,
);
PageEditorState editor(WidgetTester t, String id) =>
    t.state<PageEditorState>(screen(id));
PageStackNavigator sheets(WidgetTester t) =>
    PageStackScope.of(t.element(find.byType(HomeScreen)));
Future<void> open(WidgetTester t, String id, {bool stack = false}) async {
  final ctx = sheets(t).pages.isEmpty
      ? t.element(find.byType(HomeScreen))
      : editor(t, sheets(t).topId!).context;
  unawaited(
    openPage(ctx, id, current.app.pages.meta(id)?.title ?? '', stack: stack),
  );
  await settle(t);
}

void main() {
  setUpAll(initCore);

  appTest('an internal page link opens full-bleed without a stacked spine pile', (
    t,
  ) async {
    final s = await pumpApp(t, mobile: false);
    final a = s.pages['Recipes']!, b = s.pages['Budget']!;
    await open(t, a);
    editor(t, a).openPage(b);
    await settle(t);
    expect(sheets(t).pages.map(sheets(t).idOf), [a, b]);
    expect(t.getTopLeft(find.byKey(ValueKey('stack-sheet-$b'))), const Offset(240, 0));
    expect(find.byKey(ValueKey('stack-spine-$a')), findsNothing);
    expect(find.byKey(const ValueKey('stack-edge-0')), findsNothing);
    expect(find.byKey(const ValueKey('stack-fan')), findsNothing);
  });

  appTest('the sidebar replaces stacked page sheets', (t) async {
    final s = await pumpApp(t, mobile: false);
    await open(t, s.pages['Recipes']!);
    await open(t, s.pages['Budget']!, stack: true);
    final target = s.pages['Weekly review']!;
    await tapAndSettle(t, find.byKey(ValueKey('tree-$target')));
    expect(sheets(t).pages.map(sheets(t).idOf), [target]);
  });

  appTest('opening a page already on the stack pops to its existing editor', (
    t,
  ) async {
    final s = await pumpApp(t, mobile: false);
    final a = s.pages['Recipes']!, b = s.pages['Budget']!;
    await open(t, a);
    final original = editor(t, a);
    await open(t, b, stack: true);
    await open(t, a, stack: true);
    expect(sheets(t).pages.map(sheets(t).idOf), [a]);
    expect(editor(t, a), same(original));
    expect(s.app.ui.lastPage, a);
  });

  appTest('Back and Forward navigate across Home and visited pages', (t) async {
    final s = await pumpApp(t, mobile: false);
    final a = s.pages['Recipes']!, b = s.pages['Budget']!;
    expect(sheets(t).canBack, isFalse);
    expect(sheets(t).canForward, isFalse);
    await open(t, a);
    expect(sheets(t).canBack, isTrue);
    await open(t, b);
    expect(sheets(t).topId, b);

    await tapAndSettle(t, find.byKey(const ValueKey('nav-back')));
    expect(sheets(t).topId, a);
    expect(sheets(t).canForward, isTrue);

    await tapAndSettle(t, find.byKey(const ValueKey('nav-back')));
    expect(sheets(t).pages, isEmpty);

    await tapAndSettle(t, find.byKey(const ValueKey('nav-forward')));
    expect(sheets(t).topId, a);
    await tapAndSettle(t, find.byKey(const ValueKey('nav-forward')));
    expect(sheets(t).topId, b);
  });

  appTest('a page opened after Back replaces the forward entries', (t) async {
    final s = await pumpApp(t, mobile: false);
    final [a, b, c, d, e] = [
      for (final title in [
        'Recipes',
        'Budget',
        'Garden plan',
        'Reading notes',
        'Travel checklist',
      ])
        s.pages[title]!,
    ];
    final back = find.byKey(const ValueKey('nav-back'));
    for (final id in [a, b, c]) {
      await open(t, id);
    }
    await tapAndSettle(t, back);
    expect(sheets(t).topId, b);
    await open(t, d);
    await open(t, e);
    expect(sheets(t).canForward, isFalse);
    await tapAndSettle(t, back);
    expect(sheets(t).topId, d);
  });

  appTest('Escape pops one sheet but a focused text field retains it', (
    t,
  ) async {
    final s = await pumpApp(t, mobile: false);
    final a = s.pages['Recipes']!, b = s.pages['Budget']!;
    await open(t, a);
    await open(t, b, stack: true);
    final ed = editor(t, b);
    ed.titleFocus.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(sheets(t).pages.length, 2);
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(sheets(t).pages.map(sheets(t).idOf), [a]);
  });

  appTest('Escape closes an open block menu or link box and keeps the page', (
    t,
  ) async {
    final s = await pumpApp(t, mobile: false);
    final a = s.showcaseId;
    await open(t, a);
    final ed = editor(t, a);
    final node = ed.doc!.byId['sc03']!;
    Future<void> escape() async {
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
    }

    await focusAt(t, editableWith(node.text), 0, extent: 3);
    ed.openLink();
    await settle(t);
    expect(find.byKey(const ValueKey('link-field')), findsOneWidget);
    await escape();
    expect(find.byKey(const ValueKey('link-field')), findsNothing);
    expect(sheets(t).pages.map(sheets(t).idOf), [a]);

    ed.openBlockMenu(node, t.getRect(editableWith(node.text)));
    await settle(t);
    expect(find.byKey(const ValueKey('block-menu')), findsOneWidget);
    await escape();
    expect(find.byKey(const ValueKey('block-menu')), findsNothing);
    expect(sheets(t).pages.map(sheets(t).idOf), [a]);

    // With nothing open, Escape still goes back.
    await escape();
    expect(sheets(t).pages, isEmpty);
  });

  appTest('the Today sidebar row clears the stack back to Home', (t) async {
    final s = await pumpApp(t, mobile: false);
    final a = s.pages['Recipes']!, b = s.pages['Budget']!;
    await open(t, a);
    await open(t, b, stack: true);
    await tapAndSettle(t, find.byKey(const ValueKey('sidebar-home')));
    expect(sheets(t).pages, isEmpty);
    expect(s.app.ui.lastPage, isNull);
  });

  appTest('covered editors ignore pointer input', (t) async {
    final s = await pumpApp(t, mobile: false);
    await open(t, s.showcaseId);
    final lower = editor(t, s.showcaseId);
    final title = lower.titleCtl.text;
    await open(t, s.pages['Budget']!, stack: true);
    final lowerTitle = find.descendant(
      of: screen(s.showcaseId),
      matching: find.byKey(const ValueKey('page-title')),
    );
    expect(lowerTitle, findsNothing);
    expect(
      find.descendant(
        of: screen(s.showcaseId, skipOffstage: false),
        matching: find.byKey(const ValueKey('page-title'), skipOffstage: false),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(lower.titleFocus.hasFocus, isFalse);
    expect(lower.titleCtl.text, title);
  });

  appTest('covered editor state scroll and undo survive a push and back', (
    t,
  ) async {
    final s = await pumpApp(t, mobile: false);
    await open(t, s.showcaseId);
    final lower = editor(t, s.showcaseId);
    final block = lower.doc!.byId['sc03']!;
    final before = lower.ctl(block).text;
    final editable = find.descendant(
      of: screen(s.showcaseId),
      matching: find.byWidgetPredicate(
        (w) => w is EditableText && w.controller == lower.ctl(block),
      ),
    );
    await t.enterText(editable, '$before Kept.');
    await settle(t);
    lower.scroll.jumpTo(lower.scroll.position.maxScrollExtent.clamp(0, 100));
    await t.pump();
    final offset = lower.scroll.offset;
    await open(t, s.pages['Budget']!, stack: true);
    expect(lower.scroll.offset, offset);
    await tapAndSettle(t, find.byKey(const ValueKey('nav-back')));
    expect(editor(t, s.showcaseId), same(lower));
    expect(lower.scroll.offset, offset);
    expect(lower.ctl(block).text, '$before Kept.');
    expect(lower.canUndo, isTrue);
    lower.undo();
    await settle(t);
    expect(lower.ctl(block).text, before);
  });

  appTest('a reminder reveals an offscreen block on its retained sheet', (
    t,
  ) async {
    final s = await pumpApp(t, mobile: false, big: true);
    final id = s.bigId!;
    await open(t, id);
    final original = editor(t, id);
    final target = original.doc!.flat.lastWhere((n) => n.kind == Kinds.todo);
    expect(original.rows.containsKey(target.id), isFalse);
    await open(t, s.pages['Budget']!, stack: true);
    final context = editor(t, s.pages['Budget']!).context;
    unawaited(
      openReminder(context, jsonEncode({'page': id, 'block': target.id})),
    );
    final revealDeadline = Stopwatch()..start();
    while (original.highlightedBlock != target.id &&
        revealDeadline.elapsed < const Duration(seconds: 30)) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await t.pump();
    }
    expect(original.highlightedBlock, target.id);
    expect(sheets(t).pages.map(sheets(t).idOf), [id]);
    expect(editor(t, id), same(original));
    expect(original.rows[target.id], isNotNull);
    expect(original.scroll.offset, greaterThan(0));
    final row = original.rows[target.id]!;
    final box = row.context.findRenderObject() as RenderBox;
    final origin = box.localToGlobal(Offset.zero);
    expect(origin.dy, greaterThanOrEqualTo(52));
    expect(origin.dy + box.size.height, lessThanOrEqualTo(900));
  });
}
