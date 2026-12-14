import 'package:flutter/widgets.dart';

import '../../core/models.dart';
import '../../core/vault.dart';
import '../../services/addon_services.dart';
import '../../ui/ui.dart';

Future<void> showCalendarCategories(BuildContext context) =>
    showPickerSheet<void>(
      context,
      (_) =>
          CalendarCategoriesPanel(vault: const AddonServices().vault(context)),
      desktopWidth: Widths.form,
      desktopHeight: Heights.dialog,
      shrink: false,
      sheetHeightFactor: .82,
    );

class CalendarCategoriesPanel extends StatefulWidget {
  const CalendarCategoriesPanel({
    super.key,
    required this.vault,
    this.onChanged,
    this.compact = false,
  });
  final Vault vault;
  final VoidCallback? onChanged;
  final bool compact;
  @override
  State<CalendarCategoriesPanel> createState() =>
      _CalendarCategoriesPanelState();
}

class _CalendarCategoriesPanelState extends State<CalendarCategoriesPanel> {
  CalendarSettings? _settings;
  List<PageRow> _databases = [];
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final settings = await widget.vault.listCalendars();
      final databases = <PageRow>[];
      // Enumerate the vault so an overlay with no items in this period is still
      // available to turn back on. Pages inside databases are not calendars.
      for (var offset = 0; ; offset += 500) {
        final pages = await widget.vault.listPages(offset: offset, limit: 500);
        final dated = await Future.wait([
          for (final page in pages.where((p) => p.isDatabase))
            () async {
              final schema = await widget.vault.run(
                (v) => v.getSchema(collection: page.id),
              );
              return schema.any(
                    (p) =>
                        p.kind == PropKind.date ||
                        p.kind == PropKind.createdTime ||
                        p.kind == PropKind.updatedTime,
                  )
                  ? page
                  : null;
            }(),
        ]);
        databases.addAll(dated.whereType<PageRow>());
        if (pages.length < 500) break;
      }
      databases.sort((a, b) => a.title.compareTo(b.title));
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _databases = databases;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not load calendars. Try again.');
      }
    }
  }

  Future<void> _write(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _load();
      widget.onChanged?.call();
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save the calendar. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  CalendarCategory _copy(CalendarCategory c, {bool? calendar, bool? today}) =>
      CalendarCategory(
        id: c.id,
        name: c.name,
        color: c.color,
        showInCalendar: calendar ?? c.showInCalendar,
        showInToday: today ?? c.showInToday,
      );

  Future<void> _edit([CalendarCategory? calendar]) async {
    final result = await showPickerSheet<CalendarCategory>(
      context,
      (_) => _CalendarEditor(calendar: calendar),
      desktopWidth: 350,
      desktopHeight: 360,
    );
    if (result == null || !mounted) return;
    await _write(() async {
      if (calendar == null) {
        await widget.vault.createCalendar(
          name: result.name,
          color: result.color,
          showInCalendar: result.showInCalendar,
          showInToday: result.showInToday,
        );
      } else {
        await widget.vault.updateCalendar(result);
      }
    });
  }

  Future<void> _menu(BuildContext anchor, CalendarCategory calendar) async {
    final action = await showPopover<String>(
      anchor,
      globalRectOf(anchor),
      (c) => MenuList(
        children: [
          MenuItem(
            label: 'Rename or change colour',
            icon: Ico.compose,
            intent: const PickIntent<String>('edit'),
          ),
          MenuItem(
            label: 'Delete calendar',
            icon: Ico.trash,
            danger: true,
            intent: const PickIntent<String>('delete'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'edit') {
      await _edit(calendar);
      return;
    }
    if (action == 'delete') {
      final confirmed = await showConfirm(
        context,
        title: 'Delete ${calendar.name}?',
        message: 'Tasks keep their dates.',
        confirmLabel: 'Delete calendar',
        danger: true,
      );
      if (confirmed && mounted) {
        await _write(() => widget.vault.deleteCalendar(calendar.id));
      }
    }
  }

  Widget _toggle(
    String label,
    bool value,
    Intent Function(bool) intent,
    VoidCallback action,
  ) => Semantics(
    label: label,
    toggled: value,
    child: Hover(
      onTap: _busy ? null : action,
      child: Padding(
        padding: const EdgeInsets.all(Space.xs),
        child: Toggle(
          value: value,
          intent: intent,
          semanticLabel: label,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final settings = _settings;
    return Actions(
      actions: {
        _SetCalendarVisibilityIntent:
            IntentAction<_SetCalendarVisibilityIntent>(
          (intent, _) => _write(
            () => widget.vault.updateCalendar(
              _copy(intent.calendar, calendar: intent.showInCalendar),
            ),
          ),
          enabled: (_) => !_busy,
        ),
        _SetCalendarTodayIntent: IntentAction<_SetCalendarTodayIntent>(
          (intent, _) => _write(
            () => widget.vault.updateCalendar(
              _copy(intent.calendar, today: intent.showInToday),
            ),
          ),
          enabled: (_) => !_busy,
        ),
        _SetDatabaseVisibilityIntent:
            IntentAction<_SetDatabaseVisibilityIntent>(
          (intent, _) => _write(
            () => widget.vault.setDatabaseCalendarVisibility(
              intent.dbId,
              showInCalendar: intent.showInCalendar,
            ),
          ),
          enabled: (_) => !_busy,
        ),
        _OpenCalendarMenuIntent: IntentAction<_OpenCalendarMenuIntent>(
          (intent, ctx) => _menu(ctx, intent.calendar),
          enabled: (_) => !_busy,
        ),
        _NewCalendarIntent: IntentAction<_NewCalendarIntent>(
          (_, _) => _edit(),
          enabled: (_) => !_busy,
        ),
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.sm, Space.md),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Calendars',
                    style: tsDisplay(context.type.h3, colors.textPrimary),
                  ),
                ),
                if (!widget.compact)
                  IconBtn(
                    Ico.close,
                    semanticLabel: 'Close calendars',
                    intent: const DismissIntent(),
                  ),
              ],
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Text(
              _error!,
              style: ts(context.type.uiSmall, colors.inlineCodeText),
            ),
          ),
        if (settings == null)
          Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Text(
              'Loading calendars…',
              style: ts(context.type.ui, colors.textSecondary),
            ),
          )
        else
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Spacer(),
                      Text(
                        'Calendar',
                        style: ts(context.type.micro, colors.textTertiary, weight: Weight.strong),
                      ),
                      const Gap(Space.sm),
                      Text(
                        'Today',
                        style: ts(context.type.micro, colors.textTertiary, weight: Weight.strong),
                      ),
                      const Gap(Space.xxl),
                    ],
                  ),
                  _heading(context, 'My calendars'),
                  for (final c in settings.calendars)
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: ControlSize.xl.height),
                      child: Row(
                        children: [
                          SpaceDot(c.color),
                          const Gap(Space.sm),
                          Expanded(
                            child: Text(
                              c.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ts(context.type.ui, colors.textPrimary),
                            ),
                          ),
                          _toggle(
                            'Show ${c.name} in calendar',
                            c.showInCalendar,
                            (next) => _SetCalendarVisibilityIntent(c, next),
                            () => _write(
                              () => widget.vault.updateCalendar(
                                _copy(c, calendar: !c.showInCalendar),
                              ),
                            ),
                          ),
                          _toggle(
                            'Show ${c.name} in Today',
                            c.showInToday,
                            (next) => _SetCalendarTodayIntent(c, next),
                            () => _write(
                              () => widget.vault.updateCalendar(
                                _copy(c, today: !c.showInToday),
                              ),
                            ),
                          ),
                          IconBtn(
                            Ico.more,
                            semanticLabel: '${c.name} calendar menu',
                            intent: _OpenCalendarMenuIntent(c),
                          ),
                        ],
                      ),
                    ),
                  _heading(context, 'From databases'),
                  if (_databases.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.md),
                      child: Text(
                        'No databases yet.',
                        style: ts(context.type.uiSmall, colors.textSecondary),
                      ),
                    ),
                  for (final db in _databases)
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: ControlSize.xl.height),
                      child: Row(
                        children: [
                          PageIcon(
                            icon: db.icon,
                            size: IconSize.sm.px,
                            color: colors.iconSecondary,
                          ),
                          const Gap(Space.sm),
                          Expanded(
                            child: Text(
                              displayTitle(db.title),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ts(context.type.ui, colors.textPrimary),
                            ),
                          ),
                          _toggle(
                            'Show ${displayTitle(db.title)} in calendar',
                            !settings.databases.any(
                              (d) => d.id == db.id && !d.showInCalendar,
                            ),
                            (next) => _SetDatabaseVisibilityIntent(db.id, next),
                            () => _write(
                              () => widget.vault.setDatabaseCalendarVisibility(
                                db.id,
                                showInCalendar: settings.databases.any(
                                  (d) => d.id == db.id && !d.showInCalendar,
                                ),
                              ),
                            ),
                          ),
                          // The room of the Today toggle and the menu button.
                          Gap(Sizes.switchWidth + 2 * Space.xs + ControlSize.sm.height),
                        ],
                      ),
                    ),
                  const Gap(Space.md),
                  TextBtn(
                    'New calendar',
                    intent: const _NewCalendarIntent(),
                    size: ControlSize.xl,
                  ),
                  const Gap(Space.lg),
                  Text(
                    'Calendar and Today visibility are independent. Hiding a database keeps every row and its dates.',
                    style: ts(context.type.uiSmall, colors.textSecondary),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
    );
  }

  Widget _heading(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(top: Space.xl, bottom: Space.sm),
    child: Text(
      title,
      style: ts(
        context.type.uiSmall,
        context.colors.textSecondary,
        weight: Weight.strong,
      ),
    ),
  );
}

class _CalendarEditor extends StatefulWidget {
  const _CalendarEditor({this.calendar});
  final CalendarCategory? calendar;
  @override
  State<_CalendarEditor> createState() => _CalendarEditorState();
}

class _CalendarEditorState extends State<_CalendarEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.calendar?.name ?? '',
  );
  final _focus = FocusNode();
  late String _color = widget.calendar?.color ?? 'apricot';
  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(
      CalendarCategory(
        id: widget.calendar?.id ?? '',
        name: name,
        color: _color,
        showInCalendar: widget.calendar?.showInCalendar ?? true,
        showInToday: widget.calendar?.showInToday ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      _SaveCalendarIntent: IntentAction<_SaveCalendarIntent>(
        (_, _) => _save(),
        enabled: (_) => _name.text.trim().isNotEmpty,
      ),
    },
    child: Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.calendar == null ? 'New calendar' : 'Edit calendar',
            style: tsDisplay(context.type.h3, context.colors.textPrimary),
          ),
          const Gap(Space.lg),
          FieldFrame(
            child: PlainField(
              controller: _name,
              focusNode: _focus,
              style: ts(context.type.body, context.colors.textPrimary),
              placeholder: 'Calendar name',
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
          ),
          const Gap(Space.lg),
          Wrap(
            spacing: Space.md,
            runSpacing: Space.sm,
            children: [
              for (final color in spaceColorNames)
                Semantics(
                  label: color,
                  selected: _color == color,
                  child: Hover(
                    onTap: () => setState(() => _color = color),
                    selected: _color == color,
                    child: SizedBox(
                      width: CalendarScreen.colorChoice,
                      height: CalendarScreen.colorChoice,
                      child: Center(
                        child: Container(
                          width: CalendarScreen.colorSwatch,
                          height: CalendarScreen.colorSwatch,
                          decoration: BoxDecoration(
                            color: spaceColor(
                              color,
                              context.colors.dark
                                  ? Brightness.dark
                                  : Brightness.light,
                            ),
                            shape: BoxShape.circle,
                            border: _color == color
                                ? Border.all(
                                    color: context.colors.textPrimary,
                                    width: Stroke.bold,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const Gap(Space.xl),
          SecondaryButton(
            label: 'Save calendar',
            intent: const _SaveCalendarIntent(),
          ),
        ],
      ),
    ),
  );
}

class _SetCalendarVisibilityIntent extends ValueIntent {
  const _SetCalendarVisibilityIntent(this.calendar, this.showInCalendar);
  final CalendarCategory calendar;
  final bool showInCalendar;
  @override
  List<Object?> get props => [calendar.id, showInCalendar];
}

class _SetCalendarTodayIntent extends ValueIntent {
  const _SetCalendarTodayIntent(this.calendar, this.showInToday);
  final CalendarCategory calendar;
  final bool showInToday;
  @override
  List<Object?> get props => [calendar.id, showInToday];
}

class _SetDatabaseVisibilityIntent extends ValueIntent {
  const _SetDatabaseVisibilityIntent(this.dbId, this.showInCalendar);
  final String dbId;
  final bool showInCalendar;
  @override
  List<Object?> get props => [dbId, showInCalendar];
}

class _OpenCalendarMenuIntent extends ValueIntent {
  const _OpenCalendarMenuIntent(this.calendar);
  final CalendarCategory calendar;
  @override
  List<Object?> get props => [calendar.id];
}

class _NewCalendarIntent extends Intent {
  const _NewCalendarIntent();
}

class _SaveCalendarIntent extends Intent {
  const _SaveCalendarIntent();
}
