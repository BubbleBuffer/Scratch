import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import '../core/change_feed.dart';
import '../core/debounce.dart';
import '../core/models.dart';
import '../editor/page_screen.dart';
import '../state/agenda_store.dart';
import '../state/app_state.dart';
import '../state/page_store.dart';
import '../shell/navigation.dart';
import '../ui/toast.dart';
import '../ui/ui.dart';

/// The selected day's ordinary Journal document, edited with PageScreen.
class TodayDayNote extends StatelessWidget {
  const TodayDayNote({super.key});

  @override
  Widget build(BuildContext context) {
    final day = context.watch<AgendaStore>().selectedDay;
    return _DayNote(key: ValueKey('today-day-note-${dayStamp(day)}'), day: day);
  }
}

class _DayNote extends StatefulWidget {
  const _DayNote({super.key, required this.day});
  final DateTime day;

  @override
  State<_DayNote> createState() => _DayNoteState();
}

class _OpenDayNoteIntent extends Intent {
  const _OpenDayNoteIntent();
}

class _RetryDayNoteIntent extends Intent {
  const _RetryDayNoteIntent();
}

class _DayNoteState extends State<_DayNote> {
  final _draft = TextEditingController();
  final _focus = FocusNode();
  final _debounce = Debounce();
  AppState? _app;
  String? _page;
  String? _firstBlock;
  String? _bootstrapPage;
  String? _bootstrapBlock;
  /// The editor is loading: the starter stays and takes typing until the
  /// editor's block takes focus.
  bool _handover = false;
  String _written = '';
  TextEditingValue _draftValue = TextEditingValue.empty;
  bool _loading = true;
  bool _creating = false;
  bool _opening = false;
  bool _failed = false;
  int _lookupGeneration = 0;

  @override
  void initState() {
    super.initState();
    _draft.addListener(_rememberDraft);
  }

  void _rememberDraft() => _draftValue = _draft.value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_app != null) return;
    _app = context.app;
    _app!.feed.addListener(_changed);
    unawaited(_lookup());
  }

  void _changed(ChangeBatch batch) {
    if (_creating || _failed || _app!.vault.isClosed) return;
    if (_page == null || batch.touches(_page!) || batch.treeChanged) {
      _debounce.run(
        const Duration(milliseconds: 100),
        () => unawaited(_lookup()),
      );
    }
  }

  Future<void> _lookup() async {
    if (!mounted || _creating || _app!.vault.isClosed) return;
    final generation = ++_lookupGeneration;
    try {
      final id = await _app!.vault.run(
        (v) => v.dailyNote(
          dayMs: dayStamp(widget.day),
          title: dayTitle(widget.day, year: true),
          create: false,
        ),
      );
      if (!mounted || _creating || generation != _lookupGeneration) return;
      setState(() {
        _loading = false;
        _failed = false;
        if (_page != id) {
          _endHandover();
          _page = id;
          _firstBlock = null;
        }
      });
    } catch (_) {
      if (!mounted || generation != _lookupGeneration) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  /// This input exists only before a document does. Keep accepting typing
  /// while creation runs, then hand its exact value to the real block editor.
  Future<void> _create() async {
    if (_creating || (_draftValue.text.isEmpty && _bootstrapPage == null)) {
      return;
    }
    final app = _app!;
    final day = widget.day; // A later selected date cannot redirect this write.
    _creating = true;
    _lookupGeneration++;
    setState(() => _failed = false);
    try {
      final id = (await app.vault.run(
        (v) => v.dailyNote(
          dayMs: dayStamp(day),
          title: dayTitle(day, year: true),
          create: true,
        ),
        writes: true,
      ))!;
      if (_bootstrapPage != id) _bootstrapBlock = null;
      _bootstrapPage = id;
      final data = await app.vault.loadPage(id);
      final roots = data.blocks.where((b) => b.depth == 0).toList();
      final log = roots.indexWhere(
        (b) => b.kind == Kinds.toggle && b.text == 'Log',
      );
      final after = log < 0
          ? (roots.isEmpty ? null : roots.last.id)
          : (log == 0 ? null : roots[log - 1].id);
      // An insert may already have succeeded before a later buffered update
      // failed. Re-read its identity so retry updates that paragraph once.
      final priorBlock = _bootstrapBlock;
      final exists =
          priorBlock != null && data.blocks.any((b) => b.id == priorBlock);
      final block = exists ? priorBlock : newId();
      _bootstrapBlock = block;
      var saved = _draftValue.text;
      await app.vault.apply(id, [
        BOp(
          op: exists ? OpKind.setText : OpKind.insert,
          id: block,
          after: exists ? null : after,
          kind: Kinds.paragraph,
          text: saved,
          marks: const [],
          checked: false,
        ),
      ]);
      while (saved != _draftValue.text) {
        saved = _draftValue.text;
        await app.vault.apply(id, [
          BOp(
            op: OpKind.setText,
            id: block,
            kind: Kinds.paragraph,
            text: saved,
            marks: const [],
            checked: false,
          ),
        ]);
      }
      // The value remains available after disposal, so a rapid day switch
      // still saves the old day's draft without focusing the newly viewed day.
      if (!mounted) return;
      setState(() {
        // An editor already up for this page has nothing to take over.
        if (_page != id) _handover = true;
        _page = id;
        _firstBlock = block;
        _written = saved;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _failed = true);
        showErrorToast(context, 'Could not save this day’s note. Try again.');
      }
    } finally {
      _creating = false;
    }
  }

  /// Gives up waiting for the editor, writing what the starter took since the
  /// last write.
  void _endHandover() {
    if (!_handover) return;
    _handover = false;
    final text = _draftValue.text;
    if (text == _written || _app!.vault.isClosed) return;
    unawaited(
      _app!.vault
          .apply(_page!, [
            BOp(
              op: OpKind.setText,
              id: _firstBlock!,
              kind: Kinds.paragraph,
              text: text,
              marks: const [],
              checked: false,
            ),
          ])
          .catchError((Object e) => debugPrint('day note draft failed: $e')),
    );
  }

  Future<void> _openPage() async {
    final id = _page;
    if (id == null || _opening) return;
    final pages = context.read<PageStore>();
    _endHandover();
    // Release the inline editor before opening the same document as a page.
    // PageSession's live-document callbacks belong to one editor at a time.
    setState(() => _opening = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await pages.lastSave;
    if (!mounted) return;
    try {
      await openPage(context, id, dayTitle(widget.day, year: true));
    } finally {
      // The full-page editor hands its queued edits back on pop. Finish that
      // save before mounting a new inline session for the same document.
      await pages.lastSave;
      if (mounted) {
        setState(() {
          _opening = false;
          _firstBlock = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final page = _page;
    final stack = PageStackScope.of(context);
    // Other entry points (capture, search, reminders) can also open this page.
    final openAsPage = stack.topId != null;
    if (openAsPage) {
      _endHandover();
      _firstBlock = null;
    }
    return Actions(
      actions: {
        _OpenDayNoteIntent: IntentAction<_OpenDayNoteIntent>(
          (_, _) => _openPage(),
          enabled: (_) => !_opening,
        ),
        _RetryDayNoteIntent: IntentAction<_RetryDayNoteIntent>(
          (_, _) => _bootstrapPage != null || _draftValue.text.isNotEmpty
              ? _create()
              : _lookup(),
        ),
      },
      child: Container(
        key: const ValueKey('today-note-card'),
        padding: const EdgeInsets.all(Space.lg),
        decoration: BlockDecoration(
          color: c.bgPrimary,
          borderRadius: Radii.panel,
          border: Border.all(color: c.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Daily note · ${weekdays[widget.day.weekday - 1].substring(0, 3)} '
                    '${widget.day.day} ${months[widget.day.month - 1].substring(0, 3)}',
                    style: ts(
                      context.type.uiSmall,
                      c.textSecondary,
                      weight: Weight.strong,
                    ),
                  ),
                ),
                if (page != null)
                  Button.quiet(
                    label: 'Open full page',
                    key: const ValueKey('today-note-open-page'),
                    color: c.textSecondary,
                    intent: const _OpenDayNoteIntent(),
                  ),
              ],
            ),
            const Gap(Space.md),
            if (_loading)
              Text('Loading…', style: ts(context.type.uiSmall, c.textTertiary))
            else if (page != null)
              if (!_opening && !openAsPage)
                Offstage(
                  key: ValueKey('today-note-editor-slot-$page'),
                  offstage: _handover,
                  child: PageScreen(
                    key: ValueKey('today-note-editor-$page'),
                    pageId: page,
                    initialTitle: dayTitle(widget.day, year: true),
                    embedded: true,
                    initialBlock: _firstBlock,
                    initialEditingValue: _handover ? () => _draftValue : null,
                    onInitialFocus: () {
                      if (mounted) setState(() => _handover = false);
                    },
                  ),
                )
              else
                const SizedBox.shrink(),
            if (!_loading && (page == null || _handover))
              Padding(
                key: const ValueKey('today-note-start-slot'),
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: PlainField(
                  key: const ValueKey('today-note-start'),
                  controller: _draft,
                  focusNode: _focus,
                  style: ts(context.type.body, c.textPrimary),
                  placeholder: 'Start writing today’s note…',
                  textInputAction: TextInputAction.newline,
                  onChanged: (_) {
                    // During the handover the editor takes this text over.
                    if (!_handover) unawaited(_create());
                  },
                ),
              ),
            if (_failed)
              const Align(
                alignment: Alignment.centerLeft,
                child: Button.quiet(
                  label: 'Retry',
                  key: ValueKey('today-note-retry'),
                  intent: _RetryDayNoteIntent(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _lookupGeneration++;
    _endHandover();
    _debounce.cancel();
    _app?.feed.removeListener(_changed);
    _draft.removeListener(_rememberDraft);
    _draft.dispose();
    _focus.dispose();
    super.dispose();
  }
}
