// Closing the app (NotesApp's exit request) saves what open pages hold,
// including a title still waiting on its rename delay.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/editor/page_screen.dart';
import 'package:notes_app/shell/boot.dart';
import 'package:notes_app/shell/home.dart';
import 'package:notes_app/shell/navigation.dart';
import 'package:notes_app/state/app_state.dart';

import 'harness.dart';

void main() {
  setUpAll(initCore);

  testWidgets('a title typed just before closing the app is saved', (t) async {
    final dir = Directory.systemTemp.createTempSync('notes-exit-');
    t.view.devicePixelRatio = 1.0;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    Future<void> until(bool Function() done, Duration frame) async {
      for (var i = 0; i < 250 && !done(); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(frame);
      }
      expect(done(), isTrue);
    }

    await t.pumpWidget(NotesApp(dataDir: dir.path));
    await until(() => find.byType(HomeScreen).evaluate().isNotEmpty, const Duration(milliseconds: 16));
    final home = t.element(find.byType(HomeScreen));
    final app = AppScope.of(home);
    final id = (await t.runAsync(() => app.vault.createPage()))!;
    unawaited(openPage(home, id, '', isNew: true));
    await until(() => find.byType(PageScreen).evaluate().isNotEmpty, const Duration(milliseconds: 16));
    final editor = t.state<PageEditorState>(find.byType(PageScreen));
    await until(() => editor.doc != null, const Duration(milliseconds: 16));
    await t.enterText(
      find.byWidgetPredicate((w) => w is EditableText && w.focusNode == editor.titleFocus),
      'Typed just now',
    );

    AppExitResponse? response;
    unawaited(t.binding.handleRequestAppExit().then((r) => response = r));
    // One millisecond a frame stays well inside the rename delay.
    await until(() => response != null, const Duration(milliseconds: 1));
    expect(response, AppExitResponse.exit);
    expect((await t.runAsync(() => app.vault.loadPage(id)))!.title, 'Typed just now');

    await t.pumpWidget(const SizedBox.shrink());
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump(const Duration(seconds: 3));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
}
