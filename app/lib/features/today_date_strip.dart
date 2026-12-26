import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../addons/tasks/api.dart' show CalendarJumpPicker;
import '../core/debounce.dart';
import '../core/models.dart';
import '../state/agenda_store.dart';
import '../state/app_state.dart';
import '../ui/ui.dart';

String todayDateKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// Fixed 7-day Monday-to-Sunday week strip synced to [AgendaStore.selectedDay].
class TodayDateStrip extends StatefulWidget {
  const TodayDateStrip({super.key});

  @override
  State<TodayDateStrip> createState() => _TodayDateStripState();
}

class _JumpMonthIntent extends Intent {
  const _JumpMonthIntent();
}

class _BackToTodayIntent extends Intent {
  const _BackToTodayIntent();
}

class _StepWeekIntent extends ValueIntent {
  const _StepWeekIntent(this.delta);
  final int delta;

  @override
  List<Object?> get props => [delta];
}

class _RetryStripMarkersIntent extends Intent {
  const _RetryStripMarkersIntent();
}

class _TodayDateStripState extends State<TodayDateStrip> {
  final _focus = FocusNode();
  final _debounce = Debounce();
  AppState? _app;
  DateTime? _loadedWeek;
  DateTime? _weekStart;
  DateTime? _lastSelectedDay;
  int _generation = 0;
  bool _jumpOpen = false;
  bool _failed = false;
  Map<int, List<AgendaItem>> _marks = {};
  Set<int> _notes = {};
  CalendarSettings _calendars = const CalendarSettings(
    calendars: [],
    databases: [],
  );

  DateTime _add(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.app;
    if (_app == null) {
      _app = app;
      app.feed.addListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadWeek());
      });
    }
  }

  void _changed(ChangeBatch _) {
    _loadedWeek = null;
    _generation++;
    _debounce.run(
      const Duration(milliseconds: 150),
      () => unawaited(_loadWeek()),
    );
  }

  Future<void> _loadWeek({bool force = false}) async {
    final app = _app;
    if (!mounted || app == null || app.vault.isClosed) return;
    final first = _weekStart ?? app.agenda.weekStart;
    if (!force && _loadedWeek != null && sameDay(_loadedWeek!, first)) return;
    _loadedWeek = first;
    final last = _add(first, 7);
    final from = dayStamp(first);
    final to = dayStamp(last);
    final generation = ++_generation;
    try {
      await app.vault.flush();
      final results = await Future.wait<Object>([
        app.vault.run(
          (v) => v.agenda(
            timedFromMs: first.millisecondsSinceEpoch,
            timedToMs: last.millisecondsSinceEpoch,
            dayFromMs: from,
            dayToMs: to,
          ),
        ),
        app.vault.dayNotesInRange(fromMs: from, toMs: to),
        app.vault.listCalendars(),
      ]);
      if (!mounted || app.vault.isClosed || generation != _generation) return;
      final marks = <int, List<AgendaItem>>{};
      for (final item in results[0] as List<AgendaItem>) {
        if (item.kind == AgendaKind.mention) continue;
        final day = DateTime.fromMillisecondsSinceEpoch(
          item.startMs.toInt(),
          isUtc: !item.hasTime,
        );
        marks.putIfAbsent(dayStamp(day), () => []).add(item);
      }
      setState(() {
        _marks = marks;
        _notes = (results[1] as List<int>).toSet();
        _calendars = results[2] as CalendarSettings;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      _loadedWeek = null;
      setState(() => _failed = true);
    }
  }

  void _select(DateTime day) {
    _app!.agenda.selectDay(day);
    _focus.requestFocus();
  }

  void _stepWeek(int delta) {
    setState(() {
      _weekStart = _add(_weekStart ?? _app!.agenda.weekStart, delta * 7);
    });
    _focus.requestFocus();
    unawaited(_loadWeek());
  }

  Future<void> _jump() async {
    if (_jumpOpen) return;
    _jumpOpen = true;
    try {
      final date = await showPickerSheet<DateTime>(
        context,
        (_) => CalendarJumpPicker(selected: _app!.agenda.selectedDay),
        desktopWidth: 350,
        desktopHeight: 440,
      );
      if (!mounted) return;
      if (date != null) _select(date);
      _focus.requestFocus();
    } finally {
      _jumpOpen = false;
    }
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent ||
        _jumpOpen ||
        ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused?.widget is EditableText ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _select(
        _add(
          _app!.agenda.selectedDay,
          key == LogicalKeyboardKey.arrowLeft ? -1 : 1,
        ),
      );
    } else if (key == LogicalKeyboardKey.keyT) {
      _app!.agenda.backToToday();
    } else if (key == LogicalKeyboardKey.keyG) {
      unawaited(_jump());
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Color _color(AgendaItem item) {
    String? color = item.spaceColor;
    for (final calendar in _calendars.calendars) {
      if (calendar.id == item.calendar) {
        color = calendar.color;
        break;
      }
    }
    final c = context.colors;
    return spaceColor(color, c.dark ? Brightness.dark : Brightness.light) ??
        c.threadStrong;
  }

  Widget _tile(DateTime day, AgendaStore store) {
    final c = context.colors;
    final selected = sameDay(day, store.selectedDay);
    final today = sameDay(day, store.today);
    final stamp = dayStamp(day);
    final items = _marks[stamp] ?? const <AgendaItem>[];
    final colors = <String, Color>{};
    for (final item in items) {
      colors.putIfAbsent(
        item.calendar ?? item.space ?? item.collection ?? 'default',
        () => _color(item),
      );
      if (colors.length == 3) break;
    }
    final hasNote = _notes.contains(stamp);
    final ink = selected ? c.bgPrimary : c.textPrimary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.hair),
      child: Semantics(
        key: ValueKey('today-date-${todayDateKey(day)}'),
        button: true,
        selected: selected,
        label:
            '${dayTitle(day, year: true)}${today ? ', today' : ''}${items.isNotEmpty ? ', ${items.length} items' : ''}${hasNote ? ', has a note' : ''}',
        child: Hover(
          onTap: () => _select(day),
          lift: 0,
          background: selected ? c.textPrimary : null,
          borderRadius: Radii.pill,
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                weekdays[day.weekday - 1].substring(0, 3),
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: ts(
                  context.type.caption,
                  selected ? ink : c.textSecondary,
                  weight: Weight.strong,
                ),
              ),
              const Gap(Space.hair),
              Container(
                width: DateStrip.day,
                height: DateStrip.day,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: today && !selected
                      ? Border.all(color: c.accentInk)
                      : null,
                ),
                child: Text(
                  '${day.day}',
                  style: tsDisplay(
                    context.type.h3,
                    today && !selected ? c.accentInk : ink,
                    weight: Weight.display,
                  ),
                ),
              ),
              const Gap(Space.xxs),
              SizedBox(
                height: DateStrip.dotRow,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final color in colors.values)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: Space.hair,
                          ),
                          child: Container(
                            width: DateStrip.dot,
                            height: DateStrip.dot,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      if (hasNote) ...[
                        const Gap(Space.xxs),
                        Icon20(
                          Ico.page,
                          key: ValueKey('today-note-mark-${todayDateKey(day)}'),
                          size: IconSize.xs,
                          color: selected ? ink : c.iconSecondary,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AgendaStore>();
    if (_weekStart == null ||
        _lastSelectedDay == null ||
        !sameDay(_lastSelectedDay!, store.selectedDay)) {
      _weekStart = store.weekStart;
      _lastSelectedDay = store.selectedDay;
    }
    final shownWeek = _weekStart!;
    if (_loadedWeek == null || !sameDay(_loadedWeek!, shownWeek)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadWeek());
      });
    }
    final labelDay =
        !store.selectedDay.isBefore(shownWeek) &&
            store.selectedDay.isBefore(_add(shownWeek, 7))
        ? store.selectedDay
        : _add(shownWeek, 3);
    final showBack = !store.isToday || !sameDay(shownWeek, store.weekStart);
    final days = [for (var i = 0; i < 7; i++) _add(shownWeek, i)];
    final c = context.colors;
    return Actions(
      actions: {
        _JumpMonthIntent: IntentAction<_JumpMonthIntent>((_, _) => _jump()),
        _BackToTodayIntent: IntentAction<_BackToTodayIntent>((_, _) {
          setState(() => _weekStart = null);
          store.backToToday();
          _focus.requestFocus();
          unawaited(_loadWeek());
        }),
        _StepWeekIntent: IntentAction<_StepWeekIntent>(
          (intent, _) => _stepWeek(intent.delta),
        ),
        _RetryStripMarkersIntent: IntentAction<_RetryStripMarkersIntent>(
          (_, _) => unawaited(_loadWeek(force: true)),
        ),
      },
      child: Focus(
        key: const ValueKey('today-strip-focus'),
        focusNode: _focus,
        onKeyEvent: _key,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Button.quiet(
                      label: '${months[labelDay.month - 1]} ${labelDay.year}',
                      key: const ValueKey('today-jump'),
                      intent: const _JumpMonthIntent(),
                      color: c.textSecondary,
                    ),
                  ),
                ),
                if (showBack)
                  Button.quiet(
                    label: 'Today',
                    key: const ValueKey('today-back'),
                    intent: const _BackToTodayIntent(),
                    color: c.accentInk,
                  ),
              ],
            ),
            const Gap(Space.xs),
            Row(
              children: [
                Button.icon(
                  Ico.chevronLeft,
                  key: const ValueKey('today-strip-previous'),
                  semanticLabel: 'Previous week',
                  size: context.touch ? ControlSize.lg : ControlSize.sm,
                  glyph: IconSize.sm,
                  intent: const _StepWeekIntent(-1),
                ),
                Expanded(
                  child: SizedBox(
                    key: const ValueKey('today-date-strip'),
                    height: DateStrip.height,
                    child: Row(
                      children: [
                        for (final day in days)
                          Expanded(child: _tile(day, store)),
                      ],
                    ),
                  ),
                ),
                Button.icon(
                  Ico.chevronRight,
                  key: const ValueKey('today-strip-next'),
                  semanticLabel: 'Next week',
                  size: context.touch ? ControlSize.lg : ControlSize.sm,
                  glyph: IconSize.sm,
                  intent: const _StepWeekIntent(1),
                ),
              ],
            ),
            if (_failed)
              Button.quiet(
                label: 'Could not load date markers · Retry',
                key: const ValueKey('today-strip-retry'),
                intent: const _RetryStripMarkersIntent(),
                color: c.textSecondary,
              ),
            const Gap(Space.md),
            Container(height: Stroke.hair, color: c.border),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _generation++;
    _app?.feed.removeListener(_changed);
    _debounce.cancel();
    _focus.dispose();
    super.dispose();
  }
}
